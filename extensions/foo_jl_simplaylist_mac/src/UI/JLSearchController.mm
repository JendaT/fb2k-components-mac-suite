//
//  JLSearchController.mm
//  foo_simplaylist_mac
//

#import "JLSearchController.h"

#import "JLSearchBar.h"
#import "JLSearchStripView.h"
#import "SimPlaylistController.h"
#import "SimPlaylistController+Binding.h"
#import "SimPlaylistMenuSearch.h"
#import "SimPlaylistView.h"
#import "../Core/SimPlaylistNotifications.h"
#import "../Integration/PlaylistCallbacks.h"
#include "../fb2k_sdk.h"
#include "../Core/BrowsingPrefs.h"
#include "../Core/KindStyle.h"
#include "../Core/OpenPathTimers.h"
#include "../Core/SearchHostParams.h"
#include "../Core/SearchSession.h"
#include "../Integration/PlayRouterService.h"
#include "../Integration/SearchPageShortcut.h"
#include "../Integration/SimPlaylistSettingsLoader.h"
#include "../Integration/SourceHost.h"

#include <memory>
#include <string>

using simplaylist::search::HostLine;
using simplaylist::search::HostSession;
using simplaylist::search::ShowOutcome;

namespace {

constexpr NSInteger kNoticeTag = -1;    // a notice with no button
constexpr NSInteger kCopyLineTag = -2;  // [Copy Browser Panel Line]
constexpr NSInteger kTurnOnTag = -3;    // the prompt's [Turn On Browsing]
constexpr NSInteger kNotNowTag = -4;    // its [Not Now]
constexpr int64_t kSpinnerDelayMs = 150;  // design 3.2: the spinner shows when a Show's resolve takes longer

NSString *const kNoBrowserPanelText = @"Results went to the Browser playlist. This layout has no Browser panel.";
NSString *const kShowRefusedText = @"The Browser playlist couldn't take the results";

NSString *stringOf(const std::string &text) {
    return [NSString stringWithUTF8String:text.c_str()] ?: @"";
}

}  // namespace

// The element's root: flipped, no intrinsic size, hugging and compression resistance 1, no constraints. Its frame
// changes lay the children out again (KB 15 section 1, S19).
@interface JLSearchRootView : NSView
@property (nonatomic, copy, nullable) void (^onLayout)(void);
@property (nonatomic, copy, nullable) void (^onSearchKey)(void);  // Cmd+F with the focus in the element's field
@property (nonatomic, weak, nullable) NSView *searchKeyScope;       // the field's bar, where that focus is
@end

@implementation JLSearchRootView

- (instancetype)initWithFrame:(NSRect)frameRect {
    self = [super initWithFrame:frameRect];
    if (self) {
        for (NSLayoutConstraintOrientation axis : {NSLayoutConstraintOrientationHorizontal,
                                                   NSLayoutConstraintOrientationVertical}) {
            [self setContentHuggingPriority:1 forOrientation:axis];
            [self setContentCompressionResistancePriority:1 forOrientation:axis];
        }
    }
    return self;
}

- (BOOL)isFlipped {
    return YES;
}

- (NSSize)intrinsicContentSize {
    return NSMakeSize(NSViewNoIntrinsicMetric, NSViewNoIntrinsicMetric);
}

// Cmd+F while the focus is in the element's field, its editor included: the text selected again (design S37). The
// window offers a key equivalent to every view, so with the focus elsewhere, the embedded Browser included, it passes on:
// there the panel's find bar takes it (H4).
- (BOOL)performKeyEquivalent:(NSEvent *)event {
    NSView *scope = self.searchKeyScope;
    if (self.onSearchKey && scope && simplaylist::isSearchKeyEquivalent(event)) {
        id responder = self.window.firstResponder;
        if ([responder isKindOfClass:[NSView class]] && [(NSView *)responder isDescendantOf:scope]) {
            self.onSearchKey();
            return YES;
        }
    }
    return [super performKeyEquivalent:event];
}

- (void)resizeSubviewsWithOldSize:(NSSize)oldSize {
    if (self.onLayout) {
        self.onLayout();
    } else {
        [super resizeSubviewsWithOldSize:oldSize];
    }
}

@end

@interface JLSearchController () <SimPlaylistSearchFieldOwner>
@end

@implementation JLSearchController {
    simplaylist::SearchHostParams _params;
    JLSearchBar *_bar;
    JLSearchStripView *_strip;
    SimPlaylistController *_browser;
    std::shared_ptr<HostSession> _session;  // opened at the first character typed
    JLSearchStripLine *_notice;             // what the last Return came to, or the prompt; cleared by the next change
    NSString *_pendingReturn;               // the text a [Turn On Browsing] waits to show, nil for none
    uint64_t _showToken;                    // the Return whose outcome is awaited; any change moves it on
    uint64_t _edits;                        // text changes so far; a Show moves the focus only if none came after its Return
    uint64_t _editsAtReturn;
    BOOL _spinnerDue;
}

- (instancetype)initWithParameters:(NSDictionary *)params {
    self = [super initWithNibName:nil bundle:nil];
    if (self) {
        _params = simplaylist::parseSearchHostParams(params);
        // The play router's event (K4): a [Turn On Browsing] shows its text once Browsing is on.
        [[NSNotificationCenter defaultCenter] addObserver:self
                                                 selector:@selector(browsingModeApplied:)
                                                     name:SimPlaylistBrowsingChangedNotification
                                                   object:nil];
        // The style icons follow every write (display-profiles design A.5, H6): Preferences, the Display Style menu, these
        // icons, and Main's style while the search view is "Same as Playlists".
        [[NSNotificationCenter defaultCenter] addObserver:self
                                                 selector:@selector(settingsChanged:)
                                                     name:SimPlaylistSettingsChangedNotification
                                                   object:nil];
    }
    return self;
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (JLSearchBar *)searchBar {
    [self view];
    return _bar;
}

- (JLSearchStripView *)strip {
    [self view];
    return _strip;
}

- (SimPlaylistController *)browserController {
    [self view];
    return _browser;
}

- (void)loadView {
    JLSearchRootView *root = [[JLSearchRootView alloc] initWithFrame:NSMakeRect(0, 0, 480, 360)];
    root.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;

    _bar = [[JLSearchBar alloc] initWithFrame:NSZeroRect];
    [root addSubview:_bar];
    _strip = [[JLSearchStripView alloc] initWithFrame:NSZeroRect];
    _strip.showsBorder = simplaylist::showsStripBorder(_params);
    [root addSubview:_strip];

    if (_params.browser == simplaylist::SearchBrowser::Embedded) {
        NSMutableDictionary *embedded = [NSMutableDictionary dictionary];
        for (const auto &[key, value] : simplaylist::embeddedPanelParameters(_params)) {
            embedded[stringOf(key)] = stringOf(value);
        }
        // Its own instantiate mark: the probe counts the embedded Browser as a panel.
        SPL_MARK(instantiate);
        _browser = [[SimPlaylistController alloc] initWithParameters:embedded];
        [self addChildViewController:_browser];
        [root addSubview:_browser.view];
    }

    __weak JLSearchController *weakSelf = self;
    _bar.onTextChanged = ^(NSString *text) {
        [weakSelf textChanged:text];
    };
    _bar.onReturn = ^{
        [weakSelf returnPressed];
    };
    _bar.onEscapeWhenEmpty = ^{
        [weakSelf focusBrowserAtFirstItem:NO];
    };
    _bar.onDown = ^{
        [weakSelf focusBrowserAtFirstItem:NO];
    };
    _strip.onAction = ^(NSInteger tag) {
        [weakSelf stripAction:tag];
    };
    // H6: hidden when the layout pins jl_style, which the embedded Browser takes over any stored style.
    _strip.styleIconsShown = !_params.panel.style.has_value();
    _strip.onStyleClick = ^(NSInteger style) {
        [weakSelf styleIconClicked:style];
    };
    root.onLayout = ^{
        [weakSelf placeSubviews];
    };
    root.onSearchKey = ^{
        [weakSelf focusField];
    };
    root.searchKeyScope = _bar;
    self.view = root;
    // Cmd+Shift+F in this window finds the element here (SimPlaylistMenuSearch.h, design S37).
    simplaylist::registerSearchFieldOwner(self);
    simplaylist::installSearchPageShortcut();
    [self refreshStyleIcons];
    [self refreshStrip];
}

// The lit icon: the search view's style as its panels show it, Main's while it is "Same as Playlists" (Core/KindStyle.h's
// kindShownStyle). Reads the two keys; writes nothing.
- (void)refreshStyleIcons {
    if (!self.isViewLoaded || !_strip.styleIconsShown) return;
    _strip.litStyle = simplaylist::kindShownStyle(simplaylist::loadKindStyle(simplaylist::PlaylistKind::Search),
                                                  (long)simplaylist::loadDisplayStyle());
}

- (void)settingsChanged:(NSNotification *)notification {
    [self refreshStyleIcons];
}

// A click stores the style in search_display_style, unless it is the one lit (searchStripKeyWrite), and posts
// SettingsChanged, so every panel showing the search view folds it and the icons light from the stored value.
- (void)styleIconClicked:(NSInteger)style {
    const std::optional<simplaylist::DisplayStyleKeyWrite> write = simplaylist::searchStripKeyWrite(
        (long)style, simplaylist::loadKindStyle(simplaylist::PlaylistKind::Search), (long)simplaylist::loadDisplayStyle());
    if (write) {
        simplaylist::storeDisplayStyleKeyWrite(*write);
        [[NSNotificationCenter defaultCenter] postNotificationName:SimPlaylistSettingsChangedNotification object:nil];
    }
    [self refreshStyleIcons];
}

- (NSView *)searchFieldOwnerView {
    return self.isViewLoaded ? self.view : nil;
}

// The field at its height, the strip at its content's, the Browser the rest; each clipped to what is there.
- (void)placeSubviews {
    NSView *root = self.view;
    const NSRect bounds = root.bounds;
    const CGFloat width = bounds.size.width;
    CGFloat y = 0;
    const CGFloat barHeight = MIN([JLSearchBar preferredHeight], bounds.size.height);
    _bar.frame = NSMakeRect(0, y, width, barHeight);
    y += barHeight;
    const CGFloat stripHeight = MIN([_strip preferredHeightForWidth:width], MAX(0, bounds.size.height - y));
    _strip.frame = NSMakeRect(0, y, width, stripHeight);
    y += stripHeight;
    if (_browser) _browser.view.frame = NSMakeRect(0, y, width, MAX(0, bounds.size.height - y));
}

- (HostSession &)session {
    if (!_session) {
        __weak JLSearchController *weakSelf = self;
        _session = HostSession::open([weakSelf] { [weakSelf refreshStrip]; });
    }
    return *_session;
}

- (void)setNotice:(NSString *)text action:(NSString *)action tag:(NSInteger)tag {
    _notice = text.length > 0 ? [JLSearchStripLine lineWithText:text action:action tag:tag] : nil;
}

- (void)showBrowsingPrompt {
    // Design 3.2 (U2-2): Core/BrowsingPrefs.h's words. The first button stores the mode as Preferences' checkbox does.
    _notice = [JLSearchStripLine promptWithText:@(simplaylist::kSearchBrowsingPrompt)
                                         action:@(simplaylist::kTurnOnBrowsingTitle)
                                            tag:kTurnOnTag
                                   secondAction:@(simplaylist::kNotNowTitle)
                                      secondTag:kNotNowTag];
}

- (void)textChanged:(NSString *)text {
    [self setNotice:nil action:nil tag:kNoticeTag];
    _pendingReturn = nil;
    _edits++;
    const std::string typed = text.UTF8String ?: "";
    if (_session || !typed.empty()) [self session].setText(typed);
    // The host cancels a Show only when the query changes (a trailing space doesn't); a Show it keeps still reports.
    if (!(_session && _session->showing())) {
        _showToken++;
        _spinnerDue = NO;
    }
    [self refreshStrip];
}

- (void)refreshStrip {
    if (!self.isViewLoaded) return;
    NSMutableArray<JLSearchStripLine *> *lines = [NSMutableArray array];
    if (_bar.text.length == 0) {
        [lines addObject:[JLSearchStripLine lineWithText:@(SearchSession::emptyFieldText()) action:nil tag:kNoticeTag]];
    } else if (_session) {
        for (size_t source = 0; source < _session->sourceCount(); source++) {
            const HostLine line = _session->line(source);
            if (!line.visible) continue;
            [lines addObject:[JLSearchStripLine lineWithText:stringOf(line.text)
                                                      action:line.action.empty() ? nil : stringOf(line.action)
                                                         tag:(NSInteger)source]];
        }
    }
    if (_notice) [lines addObject:_notice];
    _strip.lines = lines;
    _strip.spinning = _spinnerDue && _session && _session->showing();
    [self placeSubviews];
}

- (void)returnPressed {
    NSString *trimmed = [_bar.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (trimmed.length == 0) return;  // an empty Return writes nothing
    if (!simplaylist::browsingOn()) {
        // Nothing is resolved or written while Browsing is off: the prompt asks first (design 3.2, 4.2).
        [self showBrowsingPrompt];
        [self refreshStrip];
        return;
    }
    [self setNotice:nil action:nil tag:kNoticeTag];
    _editsAtReturn = _edits;
    const uint64_t token = ++_showToken;
    _spinnerDue = NO;
    __weak JLSearchController *weakSelf = self;
    [self session].returnPressed([weakSelf, token](ShowOutcome outcome, std::string message) {
        [weakSelf showEnded:outcome message:message token:token];
    });
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, kSpinnerDelayMs * (int64_t)NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
        JLSearchController *strongSelf = weakSelf;
        if (!strongSelf || strongSelf->_showToken != token) return;
        strongSelf->_spinnerDue = YES;
        [strongSelf refreshStrip];
    });
    [self refreshStrip];
}

- (void)showEnded:(ShowOutcome)outcome message:(const std::string &)message token:(uint64_t)token {
    if (token != _showToken) return;
    _showToken++;
    _spinnerDue = NO;
    NSString *text = stringOf(message);
    if (outcome == ShowOutcome::Shown) {
        if (_browser) {
            // A key typed after the Return (a trailing space keeps the Show) stays in the field: in the Browser, Space
            // would play and Q queue.
            if (_edits == _editsAtReturn) [self focusBrowserAtFirstItem:YES];
            [self setNotice:text action:nil tag:kNoticeTag];  // the cap's "Showing the first 50,000 of N", if any
        } else if (!SimPlaylistVisibleBrowserPanelExists()) {
            [self setNotice:kNoBrowserPanelText action:@(simplaylist::kCopyBrowserLineTitle) tag:kCopyLineTag];
        } else {
            [self setNotice:text action:nil tag:kNoticeTag];
        }
    } else if (outcome == ShowOutcome::Refused) {
        // Browsing turned off during the resolve, or the router refused: the Browser playlist is locked or missing.
        if (simplaylist::browsingOn()) {
            [self setNotice:kShowRefusedText action:nil tag:kNoticeTag];
        } else {
            [self showBrowsingPrompt];
        }
    } else if (outcome != ShowOutcome::Nothing) {
        [self setNotice:text action:nil tag:kNoticeTag];
    }
    [self refreshStrip];
}

- (void)stripAction:(NSInteger)tag {
    if (tag == kTurnOnTag) {
        // The Preferences card's own write (design 4.2): the key alone, then the router's hop applies it, which makes the
        // embedded Browser's playlist (D211); browsingModeApplied: shows this text then.
        _pendingReturn = [_bar.text copy];
        simplaylist::storeBrowsingMode(1);
        return;
    }
    if (tag == kNotNowTag) {
        [self setNotice:nil action:nil tag:kNoticeTag];
        _pendingReturn = nil;
        [self refreshStrip];
        return;
    }
    if (tag == kCopyLineTag) {
        NSPasteboard *pasteboard = NSPasteboard.generalPasteboard;
        [pasteboard clearContents];
        [pasteboard setString:stringOf(simplaylist::roleLayoutLine(simplaylist::PanelRole::Browser))
                      forType:NSPasteboardTypeString];
        return;
    }
    if (tag >= 0 && _session) _session->openSettings((size_t)tag);
}

// Browsing's switch as the router applied it: the Return a [Turn On Browsing] was for, if the field still holds its text.
// A hop later, so every observer of the same event has run first: the embedded Browser's makes its playlist (D211).
- (void)browsingModeApplied:(NSNotification *)notification {
    if (!_pendingReturn || !simplaylist::browsingOn()) return;
    NSString *pending = _pendingReturn;
    _pendingReturn = nil;
    __weak JLSearchController *weakSelf = self;
    dispatch_async(dispatch_get_main_queue(), ^{
        JLSearchController *strongSelf = weakSelf;
        if (!strongSelf || !simplaylist::browsingOn() || ![pending isEqualToString:strongSelf->_bar.text]) return;
        [strongSelf returnPressed];
    });
}

// The embedded Browser takes focus; after a Show, at its first item.
- (void)focusBrowserAtFirstItem:(BOOL)first {
    if (!_browser) return;
    if (first) {
        if (const std::optional<size_t> browser = simplaylist::findRole(simplaylist::PanelRole::Browser)) {
            auto manager = playlist_manager::get();
            if (manager->playlist_get_item_count(*browser) > 0) manager->playlist_set_focus_item(*browser, 0);
        }
    }
    NSWindow *window = self.view.window;
    if (window) [window makeFirstResponder:_browser.playlistView];
}

- (void)focusField {
    [self.searchBar focusSelectingAll];
}

#if SIMPLAYLIST_PROBE
- (NSString *)probeHostParams {
    return stringOf(simplaylist::describe(_params));
}

- (BOOL)probeShowing {
    return _session && _session->showing();
}
#endif

@end
