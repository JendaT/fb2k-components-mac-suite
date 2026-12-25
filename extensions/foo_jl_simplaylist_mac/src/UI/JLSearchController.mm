//
//  JLSearchController.mm
//  foo_simplaylist_mac
//

#import "JLSearchController.h"

#import "JLSearchBar.h"
#import "JLSearchResultsView.h"
#import "JLSearchStripView.h"
#import "PreferencesMenu.h"
#import "SimPlaylistBehaviorPreferences.h"
#import "SimPlaylistController.h"
#import "SimPlaylistController+Binding.h"
#import "SimPlaylistMenuSearch.h"
#import "SimPlaylistView.h"
#import "../Core/SimPlaylistNotifications.h"
#import "../Integration/PlaylistCallbacks.h"
#if SIMPLAYLIST_PROBE
#include "../Core/ProbeMainTime.h"
#endif
#import "../../../../shared/UIStyles.h"
#include "../fb2k_sdk.h"
#include "simplaylist/BrowsingPrefs.h"
#include "../Core/ConfigHelper.h"
#include "simplaylist/KindStyle.h"
#include "simplaylist/LocalQuery.h"
#include "simplaylist/LocalScope.h"
#include "../Core/OpenPathTimers.h"
#include "simplaylist/PanelHostParams.h"
#import "../Core/PlaylistCommands.h"
#include "simplaylist/SearchElementPolicy.h"
#include "simplaylist/SearchHostParams.h"
#include "simplaylist/SearchRowVerbs.h"
#include "simplaylist/SearchSession.h"
#include "simplaylist/SourceWalk.h"
#include "../Core/CoreNames.h"
#include "../Integration/DragNativePath.h"
#include "../Integration/DragSourceBuilder.h"
#include "../Integration/PlayRouterService.h"
#include "../Integration/PlaylistKindsService.h"
#include "../Integration/SdkPlaylistHost.h"
#include "../Integration/SearchPageShortcut.h"
#include "../Integration/SimPlaylistSettingsLoader.h"
#include "../Integration/SourceHost.h"
#include "Bridge.h"
#include "../../../../shared/jl_search_page.h"

#include <memory>
#include <optional>
#include <string>
#include <vector>

using simplaylist::search::HostDragTrack;
using simplaylist::search::HostLine;
using simplaylist::search::HostSession;
using simplaylist::search::ShowOutcome;

namespace {

constexpr NSInteger kNoticeTag = -1;    // a notice with no button
constexpr NSInteger kCopyLineTag = -2;  // [Copy Browser Panel Line]
constexpr NSInteger kTurnOnTag = -3;    // the prompt's [Turn On Browsing]
constexpr NSInteger kNotNowTag = -4;    // its [Not Now]
constexpr int64_t kSpinnerDelayMs = 150;  // design 3.2: the spinner shows when a Show's resolve takes longer
// The strip's right-click menu's items (S43, K5), by tag.
constexpr NSInteger kPreviewItemTag = 1;
constexpr NSInteger kInstantItemTag = 2;
constexpr NSInteger kSplitLocalItemTag = 3;
constexpr NSInteger kPreferencesItemTag = 4;

NSString *const kNoBrowserPanelText = @"Results went to the Browser playlist. This layout has no Browser panel.";
NSString *const kShowRefusedText = @"The Browser playlist couldn't take the results";

// What a [Turn On Browsing] replays once Browsing is on (U2-2's Return, U3-1 P4's row verbs): the field's text when it
// asked, and for a result item its place, its row's id and the verb. Replayed only while the text is the same, and for an
// item, while the same place holds a usable item with that id.
struct PendingAction {
    std::string text;
    bool item = false;  // a verb on a result item; else Return in the field
    SearchSession::LayoutItem at;
    std::string rowId;  // the row's; "" for Show all
    SearchRowVerbs::Verb verb = SearchRowVerbs::Verb::Return;
};

// Where a Show was asked from (S43): where Back goes while the Browser holds it. The row's place and id for a result row's
// Show; none for Return and Show all.
struct ShowOrigin {
    uint64_t edits = 0;  // the text changes before it
    std::optional<size_t> source;  // whose whole result it is, Return's, Show all's or a settle's: Left and Right in the
                                   // Browser go from it (S46)
    std::optional<SearchSession::LayoutItem> row;
    std::string rowId;
};

SearchRowVerbs::Verb rowVerbOf(JLSearchResultVerb verb) {
    switch (verb) {
        case JLSearchResultVerbShow: return SearchRowVerbs::Verb::Show;
        case JLSearchResultVerbQueue: return SearchRowVerbs::Verb::Queue;
        case JLSearchResultVerbReturn: break;
    }
    return SearchRowVerbs::Verb::Return;
}

NSString *stringOf(const std::string &text) {
    return [NSString stringWithUTF8String:text.c_str()] ?: @"";
}

JLSearchResultItemType itemTypeOf(SearchSession::ItemType type) {
    switch (type) {
        case SearchSession::ItemType::SourceHeader: return JLSearchResultItemSourceHeader;
        case SearchSession::ItemType::SectionTitle: return JLSearchResultItemSectionTitle;
        case SearchSession::ItemType::Row: return JLSearchResultItemRow;
        case SearchSession::ItemType::ShowAll: return JLSearchResultItemShowAll;
    }
    return JLSearchResultItemRow;
}

JLSearchResultRowState rowStateOf(SearchSession::RowState state) {
    switch (state) {
        case SearchSession::RowState::Filled: return JLSearchResultRowFilled;
        case SearchSession::RowState::Stale: return JLSearchResultRowStale;
        case SearchSession::RowState::Placeholder: return JLSearchResultRowPlaceholder;
        case SearchSession::RowState::Blank: return JLSearchResultRowBlank;
    }
    return JLSearchResultRowBlank;
}

// The same item of a later layout: a row by source, section and slot; another item by type and source.
bool sameItem(const SearchSession::LayoutItem &a, const SearchSession::LayoutItem &b) {
    if (a.type != b.type || a.source != b.source) return false;
    return a.type != SearchSession::ItemType::Row || (a.section == b.section && a.slot == b.slot);
}

}  // namespace

// The element's root: flipped, no intrinsic size, hugging and compression resistance 1, no constraints. Its frame
// changes lay the children out again (KB 15 section 1, S19).
@interface JLSearchRootView : NSView
@property (nonatomic, copy, nullable) void (^onLayout)(void);
@property (nonatomic, copy, nullable) void (^onSearchKey)(void);  // Cmd+F with the focus in the element's field or rows
@property (nonatomic, weak, nullable) NSView *searchKeyScope;       // the field's bar, where that focus is
@property (nonatomic, weak, nullable) NSView *resultsKeyScope;      // the result rows, the other (U3-1 D15)
// A child kept out of the accessibility tree, with all it holds: the embedded Browser while the results cover it (U3-1
// M11; at alpha 0 it would stay in the tree). nil for none.
@property (nonatomic, weak, nullable) NSView *accessibilityHiddenView;
@property (nonatomic, copy, nullable) void (^onUnhide)(void);  // shown again after it or an ancestor was hidden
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

- (void)viewDidUnhide {
    [super viewDidUnhide];
    if (_onUnhide) _onUnhide();
}

- (BOOL)isFlipped {
    return YES;
}

- (NSSize)intrinsicContentSize {
    return NSMakeSize(NSViewNoIntrinsicMetric, NSViewNoIntrinsicMetric);
}

// Cmd+F while the focus is in the element's field, its editor included, or in its result rows: the field's text
// selected (design S37, U3-1 D15). The window offers a key equivalent to every view, so with the focus elsewhere, the
// embedded Browser included, it passes on: there the panel's find bar takes it (H4).
- (BOOL)performKeyEquivalent:(NSEvent *)event {
    if (self.onSearchKey && simplaylist::isSearchKeyEquivalent(event)) {
        id responder = self.window.firstResponder;
        for (NSView *scope in @[self.searchKeyScope ?: (id)[NSNull null], self.resultsKeyScope ?: (id)[NSNull null]]) {
            if (![scope isKindOfClass:[NSView class]]) continue;
            if ([responder isKindOfClass:[NSView class]] && [(NSView *)responder isDescendantOf:scope]) {
                self.onSearchKey();
                return YES;
            }
        }
    }
    return [super performKeyEquivalent:event];
}

- (NSArray *)accessibilityChildren {
    NSArray *children = [super accessibilityChildren];
    NSView *hidden = self.accessibilityHiddenView;
    if (!hidden) return children;
    NSMutableArray *kept = [NSMutableArray array];
    for (id child in children) {
        if ([child isKindOfClass:[NSView class]] && [(NSView *)child isDescendantOf:hidden]) continue;
        [kept addObject:child];
    }
    return kept;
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
    JLSearchResultsView *_results;
    SimPlaylistController *_browser;
    std::shared_ptr<HostSession> _session;  // opened at the first character typed
    BOOL _noticeOfNavigation;               // _notice is another source's word on a navigation (S50): the next one clears it
    JLSearchStripLine *_notice;             // what the last Return came to, or the prompt; cleared by the next change
    std::optional<PendingAction> _pending;  // what a [Turn On Browsing] replays; none when nothing waits
    uint64_t _showToken;                    // the Return whose outcome is awaited; any change moves it on
    uint64_t _edits;                        // text changes so far; a Show moves the focus only if none came after its Return
    uint64_t _editsAtReturn;
    BOOL _spinnerDue;
    // Back to the results (S43).
    ShowOrigin _askedFrom;         // the Show whose outcome is awaited
    ShowOrigin _shownFrom;         // the Show the session's hold is for
    BOOL _showKeepsFocus;          // the Show awaited came from a Browser panel's arrow, which keeps the focus (S46)
    BOOL _markFromBrowser;         // the mark was last moved by such an arrow, so the next goes on from it
    SourceWalk _walk;              // Down through the sources in the field (S49)
    DeleteRepeats _deleteRepeats;  // the held Backspace's repeats after a Back
    id _repeatMonitor;             // the key monitor that swallows them, while they may come
    // The search mode (S43, K2).
    SearchMode _mode;                       // search_mode as last read
    InstantConditions _instant;             // as last read (followInstant:); Preview's read nothing
    InstantHits _lastHits;                  // the last count that came, while the next one is awaited
    std::optional<size_t> _instantSource;   // the marked source, as last read
    InstantSettle _settle;
    BOOL _settleOwed;                       // a settle is asked for and waits for a composition to end
    BOOL _typing;                           // an edit came less than kInstantShowDelayMs ago, with no Down since
    uint64_t _settledEdits;                 // the text (_edits) and the source whose settle or Show came last
    std::optional<size_t> _settledSource;   // none before one
    uint64_t _browserInput;                 // mouse-downs and key-downs in a panel showing the Browser so far, and navigations
    id _inputMonitor;                       // the event monitor that counts them: in Instant, and while a navigation runs
    // Go to the album or artist (S43, K6).
    BOOL _navigating;                       // a navigation's outcome is awaited
    BOOL _navigatingFromBrowser;            // it came from a panel showing the Browser
    BOOL _pageUnanswered;                   // pageUnanswered's, until the element is next seen
#if SIMPLAYLIST_PROBE
    NSUInteger _probeRepeatsSwallowed;
    NSUInteger _probeCovers;
    uint64_t _probeSettleRanNs;
    uint64_t _probeSettleLandedNs;
#endif
    // U3-1 P3: the results and their cover.
    std::vector<SearchSession::LayoutItem> _layout;          // what the results view shows, item for item
    std::optional<SearchSession::LayoutItem> _focusedItem;  // the selected row's, while it is
    std::string _dismissedText;  // normalized: the text whose results a Return dismissed (SearchElementPolicy.h)
    std::string _returnText;     // normalized: the text of the Return whose outcome is awaited
    BOOL _covered;               // the results show, as last applied
    BOOL _refreshQueued;         // a refresh is due this main-queue pass
    BOOL _coverQueued;           // the cover is read again this pass
}

- (instancetype)initWithParameters:(NSDictionary *)params {
    self = [super initWithNibName:nil bundle:nil];
    if (self) {
        _params = simplaylist::parseSearchHostParams(jl::hostParameters(params));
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
        // And what the Browser holds: a radio's style is its own (S50).
        [[NSNotificationCenter defaultCenter] addObserver:self
                                                 selector:@selector(browserKindChanged:)
                                                     name:SimPlaylistBrowserKindChangedNotification
                                                   object:nil];
    }
    return self;
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    if (_repeatMonitor) [NSEvent removeMonitor:_repeatMonitor];
    if (_inputMonitor) [NSEvent removeMonitor:_inputMonitor];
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

- (JLSearchResultsView *)resultsView {
    [self view];
    return _results;
}

- (BOOL)resultsCover {
    return _covered;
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
    // A later sibling than the Browser, so it is above it where they overlap (U3-1 D8).
    _results = [[JLSearchResultsView alloc] initWithFrame:NSZeroRect];
    _results.hidden = YES;
    if (_browser) [_results refuseDragTypes:_browser.playlistView.registeredDraggedTypes];
    [root addSubview:_results];

    __weak JLSearchController *weakSelf = self;
    _browser.backToResults = ^{
        [weakSelf backFromBrowser];
    };
    _browser.switchSource = ^BOOL(NSInteger delta) {
        return [weakSelf showSourceFrom:delta keepingFocus:NO];
    };
    _browser.toField = ^{
        JLSearchController *strongSelf = weakSelf;
        if (strongSelf) [strongSelf->_bar focusKeepingText];
    };
    _bar.onTextChanged = ^(NSString *text) {
        [weakSelf textChanged:text];
    };
    _bar.onReturn = ^{
        [weakSelf returnPressed];
    };
    _bar.onEscapeWhenEmpty = ^{
        [weakSelf focusBrowserAtFirstItem:NO];
    };
    _bar.onStep = ^BOOL(NSInteger delta, SourceKey key) {
        return [weakSelf stepBy:delta key:key];
    };
    _bar.onTab = ^BOOL {
        return [weakSelf tabFromField];
    };
    _bar.onSourceKey = ^BOOL(NSInteger delta) {
        return [weakSelf moveMarkBy:delta];
    };
    _bar.onPreferences = ^{
        SimPlaylistShowBehaviorPage();
    };
    _bar.onFocusChanged = ^{
        [weakSelf focusMoved];
    };
    _bar.onComposingChanged = ^{
        [weakSelf followInstant:NO];
    };
    _strip.onAction = ^(NSInteger tag) {
        [weakSelf stripAction:tag];
    };
    _strip.onLineClick = ^(NSInteger tag) {
        [weakSelf sourceLineClicked:tag];
    };
    _results.onFocusChanged = ^{
        [weakSelf focusMoved];
    };
    _results.onMoveToField = ^{
        [weakSelf resultsToField];
    };
    _results.onSelect = ^(NSInteger index) {
        [weakSelf resultSelected:index];
    };
    _results.onMarkSource = ^(NSInteger source) {
        [weakSelf sourceHeaderClicked:source];
    };
    _results.onVerb = ^(JLSearchResultVerb verb, NSInteger index) {
        [weakSelf resultVerb:rowVerbOf(verb) index:index];
    };
    _results.dragWriter = ^id<NSPasteboardWriting>(NSInteger index) {
        return [weakSelf dragWriterAt:index];
    };
    // H6: hidden when the layout pins jl_style, which the embedded Browser takes over any stored style.
    _strip.styleIconsShown = !_params.panel.style.has_value();
    _strip.onStyleClick = ^(NSInteger style) {
        [weakSelf styleIconClicked:style];
    };
    _strip.onMenuItem = ^(NSInteger tag) {
        [weakSelf stripMenuChosen:tag];
    };
    root.onLayout = ^{
        [weakSelf placeSubviews];
    };
    root.onSearchKey = ^{
        [weakSelf focusField];
    };
    root.onUnhide = ^{
        JLSearchController *strongSelf = weakSelf;
        if (strongSelf) strongSelf->_pageUnanswered = NO;
    };
    root.searchKeyScope = _bar;
    root.resultsKeyScope = _results;
    self.view = root;
    // Cmd+Shift+F in this window finds the element here (SimPlaylistMenuSearch.h, design S37).
    simplaylist::registerSearchFieldOwner(self);
    simplaylist::installSearchPageShortcut();
    [self refreshStyleIcons];
    [self readSearchSettings];
    [self applyResultsLook];
    [self refresh];
}

// The results' background as the element's panels have theirs (core/simplaylist/PanelHostParams.h's panelBackground): filled where a
// panel fills, the panels' glass where a panel has its own, nothing under the shell.
- (void)applyResultsLook {
    if (!self.isViewLoaded) return;
    const bool glass =
        simplaylist_config::getConfigBool(simplaylist_config::kGlassBackground, simplaylist_config::kDefaultGlassBackground);
    const simplaylist::PanelBackground background =
        simplaylist::panelBackground(glass, _params.panel, fb2k_ui::shouldReduceTransparency());
    _results.fill = background.fill;
    _results.ownBlur = background.ownBlur;
}

// The lit icon: the style the Browser's panels show it in, the search view's or, while it holds one, a radio's (S50), Main's
// while that is "Same as Playlists" (core/simplaylist/KindStyle.h's kindShownStyle). Reads the two keys; writes nothing.
- (void)refreshStyleIcons {
    if (!self.isViewLoaded || !_strip.styleIconsShown) return;
    _strip.litStyle = simplaylist::kindShownStyle(simplaylist::loadKindStyle(simplaylist::browserKind()),
                                                  (long)simplaylist::loadDisplayStyle());
}

- (void)browserKindChanged:(NSNotification *)notification {
    [self refreshStyleIcons];
}

- (void)settingsChanged:(NSNotification *)notification {
    [self refreshStyleIcons];
    [self readSearchSettings];
    [self applyResultsLook];
}

// search_mode and search_split_local as stored (S43; U3-1 P6): the menu's check marks, the mode followed from here on, and
// a session opened with the other split reopened.
- (void)readSearchSettings {
    if (!self.isViewLoaded) return;
    const SearchMode mode = simplaylist::loadSearchMode();
    const bool split = simplaylist::loadSearchSplitLocal();
    const BOOL instant = mode == SearchMode::Instant;
    _strip.menuItems = @[
        [JLSearchStripMenuItem itemWithTitle:@(simplaylist::kSearchModeItems[0]) toolTip:nil tag:kPreviewItemTag on:!instant],
        [JLSearchStripMenuItem itemWithTitle:@(simplaylist::kSearchModeItems[1])
                                     toolTip:@(simplaylist::kSearchModeHint)
                                         tag:kInstantItemTag
                                          on:instant],
        [JLSearchStripMenuItem separatorItem],
        [JLSearchStripMenuItem itemWithTitle:@(simplaylist::kSplitLocalTitle)
                                     toolTip:@(simplaylist::kSplitLocalToolTip)
                                         tag:kSplitLocalItemTag
                                          on:split],
        [JLSearchStripMenuItem separatorItem],
        [JLSearchStripMenuItem itemWithTitle:simplaylist::kPreferencesMenuTitle toolTip:nil tag:kPreferencesItemTag on:NO],
    ];
    const BOOL modeChanged = mode != _mode;
    _mode = mode;
    if (instant) {
        [self watchBrowserInput];
    } else {
        [self stopWatchingInput];
    }
    if (_session && _session->splitLocal() != split) {
        [self reopenSession];
    } else if (modeChanged) {
        [self refresh];
    }
}

// The menu's items, stored as Preferences stores them (SimPlaylistSettingsLoader.h), so every jl_search element folds it.
- (void)stripMenuChosen:(NSInteger)tag {
    if (tag == kPreviewItemTag) simplaylist::storeSearchMode(SearchMode::Preview);
    if (tag == kInstantItemTag) simplaylist::storeSearchMode(SearchMode::Instant);
    if (tag == kSplitLocalItemTag) simplaylist::storeSearchSplitLocal(!simplaylist::loadSearchSplitLocal());
    if (tag == kPreferencesItemTag) SimPlaylistShowBehaviorPage();
}

// A new session, the split as stored now, given the field's text before the old one closes: the host's sessions never
// reach none in between, so Local's corpus stays (SourceHost.h). The old session's Show, notice and replay go with it, and
// so do its focused row and the selection: the new session's generations start again, so a kept focus could match another
// row. Focus in the rows goes to the field, its text kept, as Up on the first row takes it. The Browser's hold stays, so
// Back still works, to the field (S43). A settle is cancelled with the old session, and the text gets another: the new
// session's sources are others, whatever their numbers.
- (void)reopenSession {
    _walk.end();
    [self cancelSettle];
    _instant = InstantConditions();
    _instantSource.reset();
    _settledSource.reset();
    __weak JLSearchController *weakSelf = self;
    std::shared_ptr<HostSession> next = HostSession::open([weakSelf] { [weakSelf scheduleRefresh]; });
    const std::string typed = _bar.text.UTF8String ?: "";
    if (!typed.empty()) next->setText(typed);
    if (_session) next->takeHold(*_session);
    _shownFrom.row.reset();
    _shownFrom.source.reset();  // the new session's sources are others (S46)
    _session = std::move(next);
    [self setNotice:nil action:nil tag:kNoticeTag];
    _pending.reset();
    _showToken++;
    _spinnerDue = NO;
    [self forgetNavigation];  // it went with the old session
    _focusedItem.reset();
    _results.selectedIndex = -1;
    if (_results.hasFocus) [_bar focusKeepingText];
    [self refresh];
}

// A click stores the style in search_display_style, or radio_display_style while the Browser holds a radio, unless it is the
// one lit (searchStripKeyWrite), and posts SettingsChanged, so every panel showing that kind folds it and the icons light from the stored value.
- (void)styleIconClicked:(NSInteger)style {
    const simplaylist::PlaylistKind kind = simplaylist::browserKind();
    const std::optional<simplaylist::DisplayStyleKeyWrite> write = simplaylist::searchStripKeyWrite(
        kind, (long)style, simplaylist::loadKindStyle(kind), (long)simplaylist::loadDisplayStyle());
    if (write) {
        simplaylist::storeDisplayStyleKeyWrite(*write);
        [[NSNotificationCenter defaultCenter] postNotificationName:SimPlaylistSettingsChangedNotification object:nil];
    }
    [self refreshStyleIcons];
}

- (NSView *)searchFieldOwnerView {
    return self.isViewLoaded ? self.view : nil;
}

// The field at its height, the strip at its content's, the Browser the rest; each clipped to what is there. The results
// take the Browser's frame, or with jl_browser=none the same rest.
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
    const NSRect rest = NSMakeRect(0, y, width, MAX(0, bounds.size.height - y));
    if (_browser) _browser.view.frame = rest;
    _results.frame = rest;
}

- (HostSession &)session {
    if (!_session) {
        __weak JLSearchController *weakSelf = self;
        _session = HostSession::open([weakSelf] { [weakSelf scheduleRefresh]; });
    }
    return *_session;
}

// The session's changes, coalesced: one refresh a main-queue pass, however many came (P2's second hop brings three).
- (void)scheduleRefresh {
    if (_refreshQueued) return;
    _refreshQueued = YES;
    __weak JLSearchController *weakSelf = self;
    dispatch_async(dispatch_get_main_queue(), ^{
        JLSearchController *strongSelf = weakSelf;
        if (!strongSelf) return;
        strongSelf->_refreshQueued = NO;
        [strongSelf refresh];
    });
}

// Focus may have moved: the field's editing began or ended, the rows took or gave up first responder. The window's first
// responder is read a hop later, once the move is complete, so a move from the field to the rows doesn't uncover for a
// frame (U3-1 M3).
- (void)focusMoved {
    if (_coverQueued) return;
    _coverQueued = YES;
    __weak JLSearchController *weakSelf = self;
    dispatch_async(dispatch_get_main_queue(), ^{
#if SIMPLAYLIST_PROBE
        simplaylist::probe_time::Span probeSpan(simplaylist::probe_time::kCover);  // U3-2 P1
#endif
        JLSearchController *strongSelf = weakSelf;
        if (!strongSelf) return;
        strongSelf->_coverQueued = NO;
        if (!strongSelf->_bar.hasFocus) strongSelf->_walk.end();
        const BOOL instant = strongSelf->_mode == SearchMode::Instant;
        if (instant) {
            // The focus in a panel showing the Browser is the user's doing while there is a settle or one is owed (S43): the
            // element's own moves there come when none is. A running one's write is dropped, as by a key there.
            id responder = strongSelf.view.window.firstResponder;
            if ((strongSelf->_settle.phase() != InstantSettle::Phase::None || strongSelf->_settleOwed) &&
                [responder isKindOfClass:[NSView class]] && SimPlaylistViewIsInBrowserPanel(responder)) {
                if (strongSelf->_browserInput == strongSelf->_settle.input()) strongSelf->_browserInput++;
                [strongSelf leaveBrowserToUser];
            }
            [strongSelf followInstant:NO];
        }
        [strongSelf applyCover];
        if (instant) [strongSelf refreshStrip];
    });
}

- (std::string)normalizedText {
    return LocalQuery::normalize(_bar.text.UTF8String ?: "");
}

// The cover rule (SearchElementPolicy.h's resultsShown) as things are now: the results shown over the Browser, its root at
// alpha 0 and out of the accessibility tree (never hidden: the status pill and S21 read it as visible, D8); or the results
// hidden and the Browser at 1. With jl_browser=none they show under the strip and cover nothing. Not shown while the
// Browser fills as the user types (S43's instantUncovered, by the conditions as followInstant: last read them).
- (void)applyCover {
    if (!self.isViewLoaded) return;
    const bool focus = _bar.hasFocus || _results.hasFocus;
    const bool shown = !instantUncovered(_instant, _lastHits, _covered, !_typing) &&
                       resultsShown(focus, [self normalizedText], _dismissedText,
                                    _session && _session->hasSomethingToShow());
    if (!shown && _results.hasFocus) [_bar focusKeepingText];
#if SIMPLAYLIST_PROBE
    if (shown && !_covered) _probeCovers++;
#endif
    _covered = shown;
    _results.hidden = !shown;
    if (_browser) _browser.view.alphaValue = shown ? 0 : 1;
    ((JLSearchRootView *)self.view).accessibilityHiddenView = shown && _browser ? _browser.view : nil;
}

// The results from the session's layout: each item's row copied for drawing; the focused row kept while it is still usable,
// else focus goes to the field, text kept (D21).
- (void)refreshResults {
    _layout = _session && _bar.text.length > 0 ? _session->layout() : std::vector<SearchSession::LayoutItem>();
    NSMutableArray<JLSearchResultItem *> *items = [NSMutableArray arrayWithCapacity:_layout.size()];
    NSInteger focusedAt = -1;
    for (size_t i = 0; i < _layout.size(); i++) {
        const SearchSession::LayoutItem &layout = _layout[i];
        JLSearchResultItem *item = [[JLSearchResultItem alloc] init];
        item.type = itemTypeOf(layout.type);
        item.state = rowStateOf(layout.state);
        item.source = (NSInteger)layout.source;
        item.section = stringOf(SearchSession::sectionTitle(layout.section));
        item.usable = SearchSession::usable(layout);
        if (layout.type == SearchSession::ItemType::Row) {
            if (const std::optional<SearchSession::RowData> row = _session->rowAt(layout)) {
                item.title = stringOf(row->title);
                item.subtitle = stringOf(row->subtitle);
                item.detail = stringOf(row->detail);
                item.duration = row->duration;
                item.badge = stringOf(row->badge);
                item.badgeNote = stringOf(row->badgeNote);
            }
        } else {
            item.title = stringOf(layout.text);
        }
        if (_focusedItem && sameItem(*_focusedItem, layout)) focusedAt = (NSInteger)i;
        [items addObject:item];
    }
    _results.items = items;
    if (!_focusedItem) return;
    if (focusedAt >= 0 && _session && _session->stillUsable(*_focusedItem)) {
        _results.selectedIndex = focusedAt;
        return;
    }
    _focusedItem.reset();
    _results.selectedIndex = -1;
    if (_results.hasFocus) [_bar focusKeepingText];
}

#pragma mark - The search mode (S43, K2)

- (InstantConditions)instantConditions {
    InstantConditions now;
    now.mode = _mode;
    if (_mode != SearchMode::Instant) return now;  // Preview asks nothing more
    now.browsingOn = simplaylist::browsingOn();
    now.elementVisible = self.view.window.isVisible && !self.view.isHiddenOrHasHiddenAncestor;
    now.browserVisible = SimPlaylistVisibleBrowserPanelExists();
    now.rowsFocused = _results.hasFocus;
    now.localMarked = _session && _session->localMarked();
    if (now.localMarked) now.hits = _session->markedHits();
    return now;
}

// S43's conditions read again: at each key, delivery, focus change and marked source, and when the mode, the split or
// Browsing changes. While Instant doesn't apply there is no settle. An edit asks for one; so does Instant starting to
// apply, or another source marked, for a text and source whose own hasn't come yet. It is scheduled once no text is being
// composed, and a due one runs as soon as the marked source's count is in.
- (void)followInstant:(BOOL)edited {
    const BOOL applied = instantApplies(_instant) && _instantSource.has_value();
    _instant = [self instantConditions];
    if (!instantPossible(_instant)) {
        _lastHits = InstantHits::Pending;
    } else if (_instant.hits != InstantHits::Pending) {
        _lastHits = _instant.hits;
    }
    if (!instantApplies(_instant)) {
        _instantSource.reset();
        [self cancelSettle];
        return;
    }
    const std::optional<size_t> source = _session->markedSource();
    const BOOL moved = !applied || source != _instantSource;
    _instantSource = source;
    const BOOL composing = _bar.composing;
    if (edited || moved) {
        [self cancelSettle];
        _settleOwed = !(_settledSource == source && _settledEdits == _edits);
    } else if (composing && _settle.pending()) {
        [self cancelSettle];
        _settleOwed = YES;
    }
    if (composing) return;
    if (_settleOwed) {
        _settleOwed = NO;
        if ([_bar hasComposedCharacters:kInstantMinChars]) [self scheduleSettle];
    }
    if (_settle.phase() == InstantSettle::Phase::Due && _instant.hits == InstantHits::Under) [self runSettle];
}

- (void)scheduleSettle {
    const uint64_t token = _settle.schedule(_browserInput);
    __weak JLSearchController *weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, kInstantShowDelayMs * (int64_t)NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
#if SIMPLAYLIST_PROBE
        simplaylist::probe_time::Span probeSpan(simplaylist::probe_time::kHost);  // U3-2 P1
#endif
        JLSearchController *strongSelf = weakSelf;
        if (strongSelf && strongSelf->_settle.timer(token)) [strongSelf refresh];
    });
}

// The Browser filled with the marked source's tracks, the focus where it is. Its write is dropped once the user acted in a
// panel showing the Browser, so a click never meets a list that changed under it: the write comes on main, between events.
- (void)runSettle {
    const uint64_t token = _settle.run();
    const uint64_t input = _settle.input();
#if SIMPLAYLIST_PROBE
    _probeSettleRanNs = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
#endif
    __weak JLSearchController *weakSelf = self;
    _session->settle(
        [weakSelf, input] {
            JLSearchController *strongSelf = weakSelf;
            return strongSelf && strongSelf->_browserInput == input;
        },
        [weakSelf, token](ShowOutcome outcome, std::string) { [weakSelf settleEnded:outcome token:token]; });
#if SIMPLAYLIST_PROBE
    if (self.probeSettleRuns) self.probeSettleRuns();
#endif
}

// An edit in Instant: results over the ceiling come kInstantShowDelayMs after the last one (instantUncovered).
- (void)noteTyping {
    _typing = YES;
    const uint64_t edit = _edits;
    __weak JLSearchController *weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, kInstantShowDelayMs * (int64_t)NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
#if SIMPLAYLIST_PROBE
        simplaylist::probe_time::Span probeSpan(simplaylist::probe_time::kCover);  // U3-2 P1
#endif
        JLSearchController *strongSelf = weakSelf;
        if (!strongSelf || strongSelf->_edits != edit) return;
        strongSelf->_typing = NO;
        [strongSelf applyCover];
    });
}

// A settle's outcome: no notice, as the source's line says what it found. Down waited for it: the Browser takes the focus
// at its first row, or with its list when nothing was written; not once the user took the focus elsewhere.
- (void)settleEnded:(ShowOutcome)outcome token:(uint64_t)token {
    const std::optional<bool> toBrowser = _settle.landed(token);
    if (!toBrowser) return;
#if SIMPLAYLIST_PROBE
    _probeSettleLandedNs = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
#endif
    [self noteSettled];
    if (outcome == ShowOutcome::Shown || outcome == ShowOutcome::Held) {
        _shownFrom = ShowOrigin{_edits, _session ? _session->markedSource() : std::nullopt, std::nullopt, std::string()};
    }
    if (*toBrowser && _bar.hasFocus) {
        [self focusBrowserAtFirstItem:outcome == ShowOutcome::Shown || ![self browserHasFocusItem]];
    }
    [self refresh];
}

// The text's settle or Show for the marked source came, or the user took the Browser over: only an edit or another source
// asks for the next one.
- (void)noteSettled {
    _settledEdits = _edits;
    _settledSource = _session ? _session->markedSource() : std::nullopt;
}

// The settle, pending or running, is over with nothing written. A Return that took a running one over keeps it.
- (void)cancelSettle {
    _settle.cancel();
    _settleOwed = NO;
    if (_session) _session->cancelSettle();
}

// The user acted in a panel showing the Browser: a settle pending, or owed after a composition, is cancelled. A running
// one's write is dropped when it comes (runSettle).
- (void)leaveBrowserToUser {
    if (!_settle.pending() && !_settleOwed) return;
    [self cancelSettle];
    [self noteSettled];
}

// The mouse-downs and key-downs of the app, counted when they go to a panel showing the Browser: in Instant always, and in
// either mode while a navigation runs, which some of them drop.
- (void)watchBrowserInput {
    if (_inputMonitor) return;
    __weak JLSearchController *weakSelf = self;
    _inputMonitor = [NSEvent addLocalMonitorForEventsMatchingMask:NSEventMaskLeftMouseDown | NSEventMaskRightMouseDown |
                                                                  NSEventMaskOtherMouseDown | NSEventMaskKeyDown
                                                          handler:^NSEvent *_Nullable(NSEvent *event) {
        [weakSelf inputSeen:event];
        return event;
    }];
}

// Not from inside the monitor's own block.
- (void)stopWatchingInput {
    if (!_inputMonitor || _mode == SearchMode::Instant || _navigating) return;
    [NSEvent removeMonitor:_inputMonitor];
    _inputMonitor = nil;
}

- (void)inputSeen:(NSEvent *)event {
    if (_navigating && !_navigatingFromBrowser) [self dropNavigation];
    [self countBrowserInput:event];
}

- (void)countBrowserInput:(NSEvent *)event {
    NSWindow *window = event.window;
    NSView *target = nil;
    if (event.type == NSEventTypeKeyDown) {
        id responder = window.firstResponder;
        if ([responder isKindOfClass:[NSView class]]) target = responder;
    } else {
        NSView *root = window.contentView;
        target = [root hitTest:[root.superview convertPoint:event.locationInWindow fromView:nil]];
    }
    if (!SimPlaylistViewIsInBrowserPanel(target)) return;
    _browserInput++;
    [self leaveBrowserToUser];
}

// Down or Up in the field (S49, core/simplaylist/SourceWalk.h): the mark to the source after or before, or Down on to the tracks. In
// Instant the source stepped to settles after the pause, as with Right and Left. NO: the key is AppKit's.
- (BOOL)stepBy:(NSInteger)delta key:(SourceKey)key {
    switch (_walk.key((int)delta, key, [self visibleSources], _session.get())) {
        case SourceMove::AppKit: return NO;
        case SourceMove::Nothing: return YES;
        case SourceMove::Stepped: [self markStepped]; return YES;
        case SourceMove::Tracks: [self downToTracks]; return YES;
    }
    return NO;
}

// Tab in the field: straight to the marked source's tracks, the walk over and its mark kept.
- (BOOL)tabFromField {
    _walk.end();
    return [self tracksFromField:YES];
}

// Down past the last source. Where the results show, the first row of the source marked before the walk, or the first there
// is; the row marks its source as any row does (S46). With none usable yet the field keeps the focus and the walk goes on. Otherwise the Browser as it is, and the mark from before
// the walk is back with nothing written for it. In Instant, a source whose settle hasn't come was only passed over: the
// mark goes back first, and the Browser is that one's.
- (void)downToTracks {
    if (!_walk.walking()) {
        [self tracksFromField:NO];
        return;
    }
    _typing = NO;
    [self followInstant:NO];
    [self applyCover];
    const BOOL applies = instantApplies(_instant);
    if (_covered) {
        const SourceWalk walk = _walk;
        SearchSession::Mark last = _session->mark();
        _walk.putBack(*_session);
        if ([self focusFirstRow]) return;
        _session->putBackMark(std::move(last));
        _walk = walk;
        if (!applies) return;
    }
    if (!_browser) return;  // nowhere to go: the mark stays
    const BOOL settled = _settle.phase() == InstantSettle::Phase::None && !_settleOwed && _settledEdits == _edits &&
                         (!applies || _settledSource == _session->markedSource());
    const BOOL shown = _mode != SearchMode::Instant || settled;
    if (shown) [self tracksFromField:NO];
    _walk.putBack(*_session);
    if (shown && _mode == SearchMode::Instant) [self noteSettled];
    [self markMoved];
    if (!shown) [self tracksFromField:NO];
}

- (BOOL)focusFirstRow {
    if (![_results selectFirstUsableOfSource:(NSInteger)_session->markedSource().value_or(0)]) return NO;
    return [self.view.window makeFirstResponder:_results.rowsView];
}

// From the field to the tracks: into the first usable row while the results show; with none yet, the field keeps focus.
// While the Browser fills as the user types, the Browser at its first row, once a settle pending or running has landed: a
// pending one runs now (S43). Otherwise, and while the marked source isn't ready, so no settle can land, the embedded Browser as
// before U3 (S34). Whether the focus moved, or moves once a settle has landed. Tab doesn't go to a Browser with no tracks,
// where no key would lead back (S49).
- (BOOL)tracksFromField:(BOOL)tab {
    _typing = NO;  // results that wait for a pause come now
    [self followInstant:NO];
    [self applyCover];
    if (_covered) {
        if ([self focusFirstRow]) return YES;
        if (!instantApplies(_instant)) return NO;
    }
    const BOOL fills = instantApplies(_instant) && _session->markedReady();
    if (fills && _settle.down()) {
        [self followInstant:NO];
        return YES;
    }
    if (tab && ![self browserHasTracks]) return NO;
    return [self focusBrowserAtFirstItem:fills && ![self browserHasFocusItem]];
}

#pragma mark - Go to the album or artist (S43, K6)

- (BOOL)pageUnanswered {
    NSView *view = [self searchFieldOwnerView];
    if (_pageUnanswered && simplaylist::searchFieldOwnerShowsIn(view, view.window)) _pageUnanswered = NO;
    return _pageUnanswered;
}

// A link or a Go to item in any panel, as the registry picked this element for it. A container Show by Local's key, in the
// session every other Show goes through; the field's text, its results and their dismissal stay. It is input in the
// Browser, so a settle pending is cancelled and a running one's write dropped, and so is its own write by any input there
// after it. From a panel that doesn't show the Browser any press or key in the app drops it, as it would otherwise change
// the page and take the focus from what the user went on to.
- (void)navigateTo:(const BrowserLinks::Navigation &)navigation {
    _browserInput++;
    [self cancelSettle];
    if (_noticeOfNavigation) [self setNotice:nil action:nil tag:kNoticeTag];
    [self noteSettled];
    const uint64_t input = _browserInput;
    const bool fromBrowser = navigation.fromBrowserPanel;
    const uint64_t token = ++_showToken;
    _spinnerDue = NO;
    _navigating = YES;
    _navigatingFromBrowser = fromBrowser;
    [self watchBrowserInput];

    simplaylist::search::HostNavigation ask;
    ask.kind = navigation.kind == BrowserLinks::LinkKind::Album ? SearchSession::EntityKind::Album
                                                                : SearchSession::EntityKind::Artist;
    ask.key = navigation.target.key;
    ask.tag = navigation.tag;
    ask.label = navigation.target.label;
    ask.location = navigation.location;
    ask.subsong = navigation.subsong;
    ask.provider = navigation.provider;
    ask.relation = navigation.relation;
    __weak JLSearchController *weakSelf = self;
    const auto noInput = [weakSelf, input] {
        JLSearchController *strongSelf = weakSelf;
        return strongSelf && strongSelf->_browserInput == input;
    };
    if (navigation.provider.empty()) {
        ask.wanted = noInput;
        ask.browserVisible = [fromBrowser] { return fromBrowser || SimPlaylistVisibleBrowserPanelExists(); };
    } else {
        // Another source may take seconds (S50): by then something else may have been shown in the Browser, by any panel or
        // component, and the clicked panel may be gone or show another playlist.
        ask.wanted = [noInput, before = simplaylist::browserContent()] {
            return noInput() && simplaylist::browserContent() == before;
        };
        ask.browserVisible = [fromBrowser] {
            return fromBrowser ? SimPlaylistBrowserOnScreen() : SimPlaylistVisibleBrowserPanelExists();
        };
    }
    ask.askForPage = [weakSelf] { [weakSelf askForPage]; };
    [self session].navigate(std::move(ask), [weakSelf, token](ShowOutcome outcome, std::optional<size_t> place,
                                                                std::string message) {
        [weakSelf navigationEnded:outcome place:place message:message token:token];
    });
    [self armSpinner:token];
    [self refreshStrip];
#if SIMPLAYLIST_PROBE
    if (self.probeNavigationRuns) self.probeNavigationRuns();
#endif
}

// Ask the shell to show this element's page.
- (void)askForPage {
    NSWindow *window = [self searchFieldOwnerView].window;
    if (window) [[NSNotificationCenter defaultCenter] postNotificationName:@(kJLSearchPageRequest) object:window];
}

// Dropped in silence: the user went on to something else.
- (void)dropNavigation {
    if (_session) _session->cancelNavigation();
    _showToken++;
    _spinnerDue = NO;
    [self forgetNavigation];
    [self refreshStrip];
}

// Over, or its session's Show is another's now. The monitor goes a turn later, as this may run in its block.
- (void)forgetNavigation {
    if (!_navigating) return;
    _navigating = NO;
    __weak JLSearchController *weakSelf = self;
    dispatch_async(dispatch_get_main_queue(), ^{
        [weakSelf stopWatchingInput];
    });
}

// A navigation's outcome. The Browser's focus and selection go to the track it came from, or the first; the focus on
// screen to the embedded Browser, but a clicked panel that shows the Browser keeps it. Back goes to the field. Nothing
// found, no panel to show it in and a failure beep; one the user's own input dropped is silent. message, another source's
// (S50), is the strip's notice; after a failure the page that has it is asked for when it isn't on screen.
- (void)navigationEnded:(ShowOutcome)outcome
                  place:(std::optional<size_t>)place
                message:(const std::string &)message
                  token:(uint64_t)token {
    if (token != _showToken) return;
    const BOOL fromBrowser = _navigatingFromBrowser;
    _showToken++;
    _spinnerDue = NO;
    [self forgetNavigation];
    if (outcome == ShowOutcome::Shown || outcome == ShowOutcome::Held) {
        _shownFrom = ShowOrigin{_edits, std::nullopt, std::nullopt, std::string()};
        [self selectInBrowser:place.value_or(0)];
        NSWindow *window = self.view.window;
        if (!fromBrowser && _browser && window) [window makeFirstResponder:_browser.playlistView];
    } else if (outcome != ShowOutcome::Nothing) {
        if (outcome == ShowOutcome::NoPanel) _pageUnanswered = YES;
        NSBeep();
    }
    if (!message.empty()) {
        [self setNotice:stringOf(message) action:nil tag:kNoticeTag];
        _noticeOfNavigation = YES;
        NSView *view = [self searchFieldOwnerView];
        if (outcome == ShowOutcome::Failed && !simplaylist::searchFieldOwnerShowsIn(view, view.window)) [self askForPage];
    }
    [self refresh];
}

// The Browser playlist's focus and its whole selection, at one track; its panels scroll to it.
- (void)selectInBrowser:(size_t)place {
    const std::optional<size_t> browser = simplaylist::findRole(simplaylist::PanelRole::Browser);
    if (!browser) return;
    auto manager = playlist_manager::get();
    if (place >= manager->playlist_get_item_count(*browser)) return;
    // From outside for every panel, the clicked one too, whose press may have pushed the same index in the list before.
    if (const std::optional<simplaylist::PlaylistRef> ref = simplaylist::SdkPlaylistHost().refAt(*browser)) {
        [PlaylistCommands forgetPushedFocusIn:ref];
    }
    manager->playlist_set_selection(*browser, pfc::bit_array_true(), pfc::bit_array_one(place));
    manager->playlist_set_focus_item(*browser, place);
}

#pragma mark - The results

// Up on the first row, or Esc in the rows: the field, its text kept.
- (void)resultsToField {
    _focusedItem.reset();
    _results.selectedIndex = -1;
    [_bar focusKeepingText];
}

// A row selected by a key or a click: the mark follows its source.
- (void)resultSelected:(NSInteger)index {
    if (index < 0 || (size_t)index >= _layout.size()) return;
    _focusedItem = _layout[(size_t)index];
    [self markSource:(NSInteger)_layout[(size_t)index].source chosen:NO];
}

// A click on a source's line (S46): that source's results where another's are, or the field with that source marked, so
// Return shows it. In Instant its settle fills the Browser (S43).
- (void)sourceLineClicked:(NSInteger)source {
    const BOOL shows = [self canShowOtherSource];
    [self markSource:source chosen:YES];
    if (_mode == SearchMode::Instant) [self applyCover];
    // A settle comes only from kInstantMinChars characters on.
    const BOOL settles = instantApplies(_instant) && [_bar hasComposedCharacters:kInstantMinChars];
    if (shows && !settles) {
        [self returnPressed];
    } else {
        [self resultsToField];
    }
}

// A click on a source's header in the results: marked, and the field has the focus, so Return shows it (S46). In Instant
// the focus stays, as below.
- (void)sourceHeaderClicked:(NSInteger)source {
    [self markSource:source chosen:YES];
    if (_mode != SearchMode::Instant) [self resultsToField];
}

// Right and Left in the field at the text's end (S46): the mark to the next source or the one before; NO at the ends.
- (BOOL)moveMarkBy:(NSInteger)delta {
    _walk.end();
    if (!_session || !_session->moveMark((int)delta)) return NO;
    [self markStepped];
    return YES;
}

// The mark moved by a key in the field.
- (void)markStepped {
    [self markMoved];
    if (_mode == SearchMode::Instant) [self applyCover];
    [_strip announceLitLine];
}

// How many sources have a line for the text; 0 with none.
- (size_t)visibleSources {
    size_t visible = 0;
    for (size_t source = 0; _session && source < _session->sourceCount(); source++) {
        visible += _session->line(source).visible ? 1 : 0;
    }
    return visible;
}

// Whether the Browser shows what a source's Return, Show all or settle put there for the text as it is, uncovered, and
// there is another source to show instead (S46).
- (BOOL)canShowOtherSource {
    if (_covered || !_shownFrom.source || _shownFrom.edits != _edits || ![self canGoBackFromBrowser]) return NO;
    return [self visibleSources] > 1;
}

// Left and Right in a panel showing the Browser (S46): the source before or after, shown as Return shows it. At the ends the
// key is taken and nothing is done.
- (BOOL)showSourceFrom:(NSInteger)delta keepingFocus:(BOOL)keep {
    if (![self canShowOtherSource]) return NO;
    // From the source shown, wherever the field's mark went since; or on from the last arrow's, which may have had nothing
    // to show.
    if (!_markFromBrowser) _session->markSource(*_shownFrom.source);
    if (_session->moveMark((int)delta)) {
        [self returnPressed];
        _showKeepsFocus = keep;
    } else {
        [self refreshStrip];
    }
    _markFromBrowser = YES;
    return YES;
}

// From a Browser panel of its own in the window.
- (BOOL)showSourceFromBrowser:(NSInteger)delta {
    return [self showSourceFrom:delta keepingFocus:YES];
}

// A source marked, by a click or as one of its rows is selected. The results stay as they are: hidden
// here, they would leave the second press of a double-click to the Browser under them, which plays a track. A header's
// source fills the Browser at its settle, which uncovers it; a row's not while the focus is in the rows (instantApplies).
- (void)markSource:(NSInteger)source chosen:(BOOL)chosen {
    if (source < 0 || !_session) return;
    _walk.end();
    _session->markSource((size_t)source, chosen);
    [self markMoved];
}

- (void)markMoved {
    _markFromBrowser = NO;
    if (_mode == SearchMode::Instant) [self followInstant:NO];
    [self refreshStrip];
}

- (void)setNotice:(NSString *)text action:(NSString *)action tag:(NSInteger)tag {
    _noticeOfNavigation = NO;
    _notice = text.length > 0 ? [JLSearchStripLine lineWithText:text action:action tag:tag] : nil;
}

- (void)showBrowsingPrompt {
    // Design 3.2 (U2-2): core/simplaylist/BrowsingPrefs.h's words. The first button stores the mode as Preferences' checkbox does.
    _notice = [JLSearchStripLine promptWithText:@(simplaylist::kSearchBrowsingPrompt)
                                         action:@(simplaylist::kTurnOnBrowsingTitle)
                                            tag:kTurnOnTag
                                   secondAction:@(simplaylist::kNotNowTitle)
                                      secondTag:kNotNowTag];
}

- (void)textChanged:(NSString *)text {
    _walk.end();
    [self setNotice:nil action:nil tag:kNoticeTag];
    _pending.reset();
    _edits++;
    const std::string typed = text.UTF8String ?: "";
    _dismissedText = dismissedAfterEdit(_dismissedText, LocalQuery::normalize(typed));
    [self cancelSettle];
    if (_session || !typed.empty()) [self session].setText(typed);
    // The host cancels a Show only when the query changes (a trailing space doesn't); a Show it keeps still reports.
    if (!(_session && _session->showing())) {
        _showToken++;
        _spinnerDue = NO;
        [self forgetNavigation];
    }
    if (_mode == SearchMode::Instant) [self noteTyping];
    [self followInstant:YES];
    [self refresh];
}

#if SIMPLAYLIST_PROBE
namespace {
uint64_t g_probeRefreshCount = 0;  // main's
uint64_t g_probeRefreshNs = 0;
}  // namespace
#endif

// Everything the session says, at once: the settle's next step, the strip's lines, the results, the cover, the frames.
- (void)refresh {
    if (!self.isViewLoaded) return;
#if SIMPLAYLIST_PROBE
    const uint64_t probeStart = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
#endif
    const bool downWaits = _settle.toBrowser();
    [self followInstant:NO];
    [self refreshResults];
    [self applyCover];
    [self refreshStrip];
    // Down waited for a search that failed, so no settle comes: the Browser with its list. Over the ceiling the results
    // cover now, and the field keeps the focus.
    if (downWaits && _settle.phase() == InstantSettle::Phase::None && !_covered && _bar.hasFocus) {
        [self focusBrowserAtFirstItem:![self browserHasFocusItem]];
    }
#if SIMPLAYLIST_PROBE
    g_probeRefreshCount++;
    g_probeRefreshNs += clock_gettime_nsec_np(CLOCK_UPTIME_RAW) - probeStart;
    if (self.probeRefresh) self.probeRefresh();
#endif
}

- (void)refreshStrip {
    if (!self.isViewLoaded) return;
    NSMutableArray<JLSearchStripLine *> *lines = [NSMutableArray array];
    if (_bar.text.length == 0) {
        const bool fills = _mode == SearchMode::Instant && simplaylist::browsingOn() &&
                           (_browser || SimPlaylistVisibleBrowserPanelExists());
        [lines addObject:[JLSearchStripLine lineWithText:@(SearchSession::emptyFieldText(fills)) action:nil tag:kNoticeTag]];
    } else if (_session) {
        for (size_t source = 0; source < _session->sourceCount(); source++) {
            const HostLine line = _session->line(source, instantOverCeiling(_instant));
            if (!line.visible) continue;
            JLSearchStripLine *shown = [JLSearchStripLine lineWithText:stringOf(line.text)
                                                                action:line.action.empty() ? nil : stringOf(line.action)
                                                                   tag:(NSInteger)source];
            shown.toolTip = stringOf(_session->sourceNote(source));
            shown.lit = line.marked;
            [lines addObject:shown];
        }
        if (lines.count == 1) lines[0].lit = NO;  // one source: nothing to tell apart
    }
    if (_notice) [lines addObject:_notice];
    _strip.lines = lines;
    _strip.spinning = _spinnerDue && _session && _session->showing();
    [self placeSubviews];
}

- (void)returnPressed {
    _walk.end();
    NSString *trimmed = [_bar.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (trimmed.length == 0) return;  // an empty Return writes nothing
    if (!simplaylist::browsingOn()) {
        // Nothing is resolved or written while Browsing is off: the prompt asks first (design 3.2, 4.2).
        PendingAction pending;
        pending.text = _bar.text.UTF8String ?: "";
        _pending = std::move(pending);
        [self showBrowsingPrompt];
        [self refreshStrip];
        return;
    }
    [self setNotice:nil action:nil tag:kNoticeTag];
    // This Show is the settle's: a pending one has no more to do, and the session hands a running one over (S43).
    _settle.cancel();
    _settleOwed = NO;
    _returnText = [self normalizedText];
    _editsAtReturn = _edits;
    _askedFrom = ShowOrigin{_edits, [self session].markedSource(), std::nullopt, std::string()};
    _showKeepsFocus = NO;
    const uint64_t token = ++_showToken;
    _spinnerDue = NO;
    [self forgetNavigation];
    __weak JLSearchController *weakSelf = self;
    [self session].returnPressed([weakSelf, token](ShowOutcome outcome, std::string message) {
        [weakSelf showEnded:outcome message:message token:token];
    });
    [self armSpinner:token];
    [self refreshStrip];
}

// The strip's spinner, if the outcome token waits for hasn't come within kSpinnerDelayMs.
- (void)armSpinner:(uint64_t)token {
    __weak JLSearchController *weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, kSpinnerDelayMs * (int64_t)NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
        JLSearchController *strongSelf = weakSelf;
        if (!strongSelf || strongSelf->_showToken != token) return;
        strongSelf->_spinnerDue = YES;
        [strongSelf refreshStrip];
    });
}

// A verb on a usable result item (design 3.3, U3-1 P4): core/simplaylist/SearchRowVerbs.h's plan through the session. Nothing to do
// beeps; Browsing off shows its prompt, the verb kept for [Turn On Browsing]; Show all is Return in the field for its
// source; the rest the session does.
- (void)resultVerb:(SearchRowVerbs::Verb)verb index:(NSInteger)index {
    if (!_session || index < 0 || (size_t)index >= _layout.size()) return;
    const SearchSession::LayoutItem item = _layout[(size_t)index];
    const SearchRowVerbs::Plan plan = _session->verbPlan(item, verb);
    switch (plan.action) {
        case SearchRowVerbs::Action::None:
            NSBeep();
            return;
        case SearchRowVerbs::Action::Prompt: {
            PendingAction pending;
            pending.text = _bar.text.UTF8String ?: "";
            pending.item = true;
            pending.at = item;
            pending.rowId = [self rowIdOf:item];
            pending.verb = verb;
            _pending = std::move(pending);
            [self showBrowsingPrompt];
            [self refreshStrip];
            return;
        }
        case SearchRowVerbs::Action::ShowAll:
            [self markSource:(NSInteger)item.source chosen:NO];
            if (_mode == SearchMode::Instant) [self applyCover];
            [self returnPressed];
            return;
        default:
            break;
    }
    [self setNotice:nil action:nil tag:kNoticeTag];
    const BOOL shows = SearchRowVerbs::shows(plan.action);
    if (shows) [self cancelSettle];  // the row's Show is what the user asked for: no settle replaces it
    _returnText = [self normalizedText];
    _editsAtReturn = _edits;
    _askedFrom = ShowOrigin{_edits, std::nullopt, item, [self rowIdOf:item]};
    const uint64_t token = ++_showToken;
    _spinnerDue = NO;
    [self forgetNavigation];
    __weak JLSearchController *weakSelf = self;
    _session->rowVerb(item, verb, [weakSelf, token, shows](ShowOutcome outcome, std::string message) {
        [weakSelf verbEnded:outcome message:message token:token shows:shows];
    });
    [self armSpinner:token];
    [self refreshStrip];
}

// A result row's drag (U3-1 P5, D26): one pasteboard item, as a one-track panel drag. The track's file as a panel's drag
// offers it (DragNativePath.h, as DragSourceBuilder.mm does): a URL for a file on a local volume that is there, a promise
// for every mac-volume track (its handle's stats from the session) and for one off the local volumes, nothing for a missing
// file; beside it the JL entity list of the one track or playable mix, its provider's GUID as src (SimPlaylistDragItem.h's
// trackDragItem). nil for a container, a stale row or Show all: no drag.
- (nullable id<NSPasteboardWriting>)dragWriterAt:(NSInteger)index {
    if (!_session || index < 0 || (size_t)index >= _layout.size()) return nil;
    const std::optional<HostDragTrack> track = _session->dragTrack(_layout[(size_t)index]);
    NSString *location = track ? [NSString stringWithUTF8String:track->location.c_str()] : nil;
    if (!location) return nil;
    NSArray *entities = simplaylist::dragTrackEntities(stringOf(track->providerGuid), stringOf(track->kind), @[location],
                                                       {track->subsong}, @[stringOf(track->id)]);
    const std::string hostPath = track->location;
    const simplaylist::HostFileStats stats = track->stats;
    __block id<NSPasteboardWriting> fileWriter = nil;
    simplaylist::runGuarded("Search result drag", ^{
        pfc::string8 nativePath;
        filesystem::ptr reuse;
        if (!simplaylist::dragNativePath(hostPath.c_str(), nativePath, reuse)) return;
        const simplaylist::DragOffer offer =
            simplaylist::dragOfferForTrack(hostPath.c_str(), nativePath.c_str(), simplaylist::mountedVolumes());
        if (offer == simplaylist::DragOffer::leaveOut) return;
        NSString *posix = [NSString stringWithUTF8String:nativePath.c_str()];
        // Without isDirectory:, NSURL stats the path to find out.
        NSURL *url = posix ? [NSURL fileURLWithPath:posix isDirectory:NO] : nil;
        if (!url) return;
        fileWriter = offer == simplaylist::DragOffer::url ? (id<NSPasteboardWriting>)url
                                                          : simplaylist::dragPromise(location, url, stats, nil);
    });
    return simplaylist::trackDragItem(location, fileWriter, entities);
}

// A verb's outcome. A Show's is Return's (showEnded:): the results uncover and the Browser takes focus at its first item,
// or S34's notice when no panel shows the Browser (D23). Play and Queue leave the focus and the cover as they are; a
// failure, or what was skipped, goes to the notice.
- (void)verbEnded:(ShowOutcome)outcome message:(const std::string &)message token:(uint64_t)token shows:(BOOL)shows {
    if (token != _showToken) return;
    if (shows) {
        [self showEnded:outcome message:message token:token];
        return;
    }
    _showToken++;
    _spinnerDue = NO;
    NSString *text = stringOf(message);
    if (outcome == ShowOutcome::Refused) {
        if (simplaylist::browsingOn()) {
            [self setNotice:(text.length > 0 ? text : kShowRefusedText) action:nil tag:kNoticeTag];
        } else {
            [self showBrowsingPrompt];
        }
    } else if (outcome != ShowOutcome::Nothing) {
        [self setNotice:text action:nil tag:kNoticeTag];  // Played and Queued: empty, or what the source skipped
    }
    [self refresh];
}

- (void)showEnded:(ShowOutcome)outcome message:(const std::string &)message token:(uint64_t)token {
    if (token != _showToken) return;
    _showToken++;
    _spinnerDue = NO;
    NSString *text = stringOf(message);
    // Every outcome dismisses the Return's results, so the Browser shows what the Show put there, and is uncovered
    // before it takes focus (U3-1 D6); Browsing's prompt, when a refusal turns out to be Browsing off, isn't an outcome.
    if (!(outcome == ShowOutcome::Refused && !simplaylist::browsingOn())) {
        _dismissedText = _returnText;
        _focusedItem.reset();
        _results.selectedIndex = -1;
        [self applyCover];
        if (_edits == _editsAtReturn) [self noteSettled];
    }
    if (outcome == ShowOutcome::Shown || outcome == ShowOutcome::Held) {
        _shownFrom = _askedFrom;
        if (_browser) {
            // A key typed after the Return (a trailing space keeps the Show) stays in the field: in the Browser, Space
            // would play and Q queue. A Show the Browser held already leaves its focus where it is (S43).
            if (_edits == _editsAtReturn) {
                const BOOL first = outcome == ShowOutcome::Shown || ![self browserHasFocusItem];
                if (_showKeepsFocus) {
                    if (first) [self putBrowserFocusItemFirst];
                } else {
                    [self focusBrowserAtFirstItem:first];
                }
            }
            [self setNotice:text action:nil tag:kNoticeTag];  // empty: the strip's own lines again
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
    [self refresh];
}

- (void)stripAction:(NSInteger)tag {
    if (tag == kTurnOnTag) {
        // The Preferences card's own write (design 4.2): the key alone, then the router's hop applies it, which makes the
        // embedded Browser's playlist (D211); browsingModeApplied: replays what asked then, Return's Show or a row's verb.
        if (!_pending) {
            PendingAction pending;
            pending.text = _bar.text.UTF8String ?: "";
            _pending = std::move(pending);
        }
        simplaylist::storeBrowsingMode(1);
        return;
    }
    if (tag == kNotNowTag) {
        [self setNotice:nil action:nil tag:kNoticeTag];
        _pending.reset();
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

// Browsing's switch as the router applied it: what a [Turn On Browsing] was for, if the field still holds its text: the
// Return, or the row verb on the item at the same place with the same row id (U3-1 P4). A hop later, so every observer of
// the same event has run first: the embedded Browser's makes its playlist (D211).
- (void)browsingModeApplied:(NSNotification *)notification {
    [self refreshStyleIcons];  // off, the Browser holds no radio
    if (_mode == SearchMode::Instant) [self refresh];
    if (!_pending || !simplaylist::browsingOn()) return;
    auto pending = std::make_shared<PendingAction>(std::move(*_pending));
    _pending.reset();
    __weak JLSearchController *weakSelf = self;
    dispatch_async(dispatch_get_main_queue(), ^{
        JLSearchController *strongSelf = weakSelf;
        if (!strongSelf || !simplaylist::browsingOn() || pending->text != (strongSelf->_bar.text.UTF8String ?: "")) return;
        if (!pending->item) {
            [strongSelf returnPressed];
            return;
        }
        [strongSelf replayVerb:*pending];
    });
}

- (void)replayVerb:(const PendingAction &)pending {
    if (!_session) return;
    [self refreshResults];
    const NSInteger index = [self usableIndexOf:pending.at rowId:pending.rowId];
    if (index >= 0) [self resultVerb:pending.verb index:index];
}

// The id of an item's row; "" for one with none.
- (std::string)rowIdOf:(const SearchSession::LayoutItem &)item {
    const std::optional<SearchSession::RowData> row = _session ? _session->rowAt(item) : std::nullopt;
    return row ? row->id : std::string();
}

// Where the results show an earlier layout's item now: at its place, usable and with the same row id; -1 otherwise.
- (NSInteger)usableIndexOf:(const SearchSession::LayoutItem &)at rowId:(const std::string &)rowId {
    for (size_t i = 0; i < _layout.size(); i++) {
        if (!sameItem(_layout[i], at) || !SearchSession::usable(_layout[i])) continue;
        return [self rowIdOf:_layout[i]] == rowId ? (NSInteger)i : -1;
    }
    return -1;
}

#pragma mark - Back to the results (S43)

- (BOOL)canGoBackFromBrowser {
    return _session && _session->browserHoldsShow();
}

// Backspace in a panel showing the Browser, while it holds this element's Show: the results cover again, the Browser as it
// is, and the focus goes where the Show came from (SearchElementPolicy.h's backTarget). The field takes the focus before
// the cover is read, as the cover needs it there or in the rows, and before a row takes it. An edit since the Show leaves
// the current text's results to cover, not the Show's.
- (void)backFromBrowser {
    if (![self canGoBackFromBrowser]) return;
    [self swallowDeleteRepeats];
    _dismissedText.clear();
    [_bar focusKeepingText];
    [self refreshResults];
    [self applyCover];
    const NSInteger row = _covered && _shownFrom.row ? [self usableIndexOf:*_shownFrom.row rowId:_shownFrom.rowId] : -1;
    if (backTarget(true, _shownFrom.row.has_value(), _edits != _shownFrom.edits, row >= 0) == BackTarget::Row) {
        _results.selectedIndex = row;
        [self resultSelected:row];
        [self.view.window makeFirstResponder:_results.rowsView];
    }
    [self refreshStrip];
}

// The Backspace that went back may still be down, and its repeats would delete in the field: a key monitor swallows them,
// wherever the focus is, until the first key event that isn't one (DeleteRepeats). It goes a hop after that, not from
// inside its own block.
- (void)swallowDeleteRepeats {
    _deleteRepeats.back();
    if (_repeatMonitor) return;
    __weak JLSearchController *weakSelf = self;
    _repeatMonitor = [NSEvent addLocalMonitorForEventsMatchingMask:NSEventMaskKeyDown | NSEventMaskKeyUp
                                                           handler:^NSEvent *_Nullable(NSEvent *event) {
        JLSearchController *strongSelf = weakSelf;
        if (!strongSelf || !strongSelf->_deleteRepeats.swallowing()) return event;
        if (strongSelf->_deleteRepeats.swallows(event.type == NSEventTypeKeyDown,
                                                simplaylist::isDeleteKeyEvent(event, true), event.isARepeat)) {
#if SIMPLAYLIST_PROBE
            strongSelf->_probeRepeatsSwallowed++;
#endif
            return nil;
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            [weakSelf stopSwallowingDeleteRepeats];
        });
        return event;
    }];
}

// Nothing when another Back came in between.
- (void)stopSwallowingDeleteRepeats {
    if (!_repeatMonitor || _deleteRepeats.swallowing()) return;
    [NSEvent removeMonitor:_repeatMonitor];
    _repeatMonitor = nil;
}

- (BOOL)browserHasFocusItem {
    const std::optional<size_t> browser = simplaylist::findRole(simplaylist::PanelRole::Browser);
    return browser && playlist_manager::get()->playlist_get_focus_item(*browser) != SIZE_MAX;
}

- (BOOL)browserHasTracks {
    const std::optional<size_t> browser = simplaylist::findRole(simplaylist::PanelRole::Browser);
    return browser && playlist_manager::get()->playlist_get_item_count(*browser) > 0;
}

// The embedded Browser takes focus; after a Show, at its first item. Whether it did.
- (BOOL)focusBrowserAtFirstItem:(BOOL)first {
    if (!_browser) return NO;
    if (first) [self putBrowserFocusItemFirst];
    return [self.view.window makeFirstResponder:_browser.playlistView];
}

- (void)putBrowserFocusItemFirst {
    const std::optional<size_t> browser = simplaylist::findRole(simplaylist::PanelRole::Browser);
    if (!browser) return;
    auto manager = playlist_manager::get();
    if (manager->playlist_get_item_count(*browser) > 0) manager->playlist_set_focus_item(*browser, 0);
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

+ (uint64_t)probeRefreshCount {
    return g_probeRefreshCount;
}

+ (uint64_t)probeRefreshTotalNs {
    return g_probeRefreshNs;
}

- (NSString *)probeRowIdAt:(NSInteger)index {
    if (!_session || index < 0 || (size_t)index >= _layout.size()) return @"";
    const std::optional<SearchSession::RowData> row = _session->rowAt(_layout[(size_t)index]);
    return row ? stringOf(row->id) : @"";
}

- (NSInteger)probeHeldRowsAt:(NSInteger)index {
    if (!_session || index < 0 || (size_t)index >= _layout.size()) return 0;
    const SearchSession::LayoutItem &item = _layout[(size_t)index];
    if (item.type != SearchSession::ItemType::Row) return 0;
    return (NSInteger)_session->heldRows(item.source, item.ref.kind);
}

- (NSString *)probeRowLocationAt:(NSInteger)index subsong:(uint32_t *)subsong {
    *subsong = 0;
    if (!_session || index < 0 || (size_t)index >= _layout.size()) return @"";
    const std::optional<SearchSession::RowData> row = _session->rowAt(_layout[(size_t)index]);
    if (!row) return @"";
    *subsong = row->subsong;
    return stringOf(row->location);
}

- (BOOL)probeDragStatsKnownAt:(NSInteger)index {
    if (!_session || index < 0 || (size_t)index >= _layout.size()) return NO;
    const std::optional<HostDragTrack> track = _session->dragTrack(_layout[(size_t)index]);
    return track && track->stats.known();
}

- (NSUInteger)probeDeleteRepeatsSwallowed {
    return _probeRepeatsSwallowed;
}

- (NSInteger)probeSettlePhase {
    return (NSInteger)_settle.phase();
}

- (BOOL)probeSettleOwed {
    return _settleOwed;
}

- (NSUInteger)probeCovers {
    return _probeCovers;
}

- (uint64_t)probeBrowserInputs {
    return _browserInput;
}

- (uint64_t)probeSettleRanNs {
    return _probeSettleRanNs;
}

- (uint64_t)probeSettleLandedNs {
    return _probeSettleLandedNs;
}

- (BOOL)probeNavigating {
    return _navigating;
}

- (JLSearchProbeRows)probeRows {
    JLSearchProbeRows out;
    NSView *rows = _results.rowsView;
    out.shown = _covered;
    out.clipOrigin = rows.enclosingScrollView.contentView.bounds.origin;
    out.stripHeight = _strip.frame.size.height;
    out.lines.reserve(_layout.size());
    for (size_t i = 0; i < _layout.size(); i++) {
        JLSearchProbeRows::Line line;
        line.item = _layout[i];
        if (_session) {
            if (const std::optional<SearchSession::RowData> row = _session->rowAt(_layout[i])) line.rowId = row->id;
        }
        line.frame = [rows convertRect:[_results frameOfItemAtIndex:(NSInteger)i] toView:nil];
        out.lines.push_back(std::move(line));
    }
    return out;
}
#endif

@end
