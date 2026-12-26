//
//  JLSearchController.mm
//  foo_simplaylist_mac
//

#import "JLSearchController.h"

#import "JLSearchBar.h"
#import "JLSearchResultsView.h"
#import "JLSearchStripView.h"
#import "SimPlaylistBehaviorPreferences.h"
#import "SimPlaylistMenuSearch.h"
#import "../Core/SimPlaylistNotifications.h"
#import "../Integration/PlaylistCallbacks.h"
#if SIMPLAYLIST_PROBE
#include "../Core/ProbeMainTime.h"
#endif
#import "../../../../shared/UIStyles.h"
#include "../fb2k_sdk.h"
#include "../Core/ConfigHelper.h"
#include "../Core/OpenPathTimers.h"
#include "simplaylist/PanelHostParams.h"
#include "simplaylist/SearchElementLayout.h"
#include "simplaylist/SearchElementModel.h"
#include "simplaylist/SearchHostParams.h"
#include "simplaylist/fb2k/BrowserPlaylist.h"
#include "../Core/CoreNames.h"
#include "../Integration/DragNativePath.h"
#include "../Integration/DragSourceBuilder.h"
#include "../Integration/HostServices.h"
#include "../Integration/PlayRouterService.h"
#include "../Integration/PlaylistKindsService.h"
#include "../Integration/SdkPlaylistHost.h"
#include "../Integration/SearchPageShortcut.h"
#include "../Integration/SourceHost.h"
#include "Bridge.h"
#include "../../../../shared/jl_search_page.h"

#include <memory>
#include <optional>
#include <string>
#include <utility>
#include <vector>

using simplaylist::search::HostDragTrack;
using simplaylist::search::HostSession;

namespace {

NSString *stringOf(const std::string &text) {
    return [NSString stringWithUTF8String:text.c_str()] ?: @"";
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
- (void)inputSeen:(NSEvent *)event;
- (BOOL)swallowsKey:(NSEvent *)event;
#if SIMPLAYLIST_PROBE
- (void)probeNote:(SearchElementView::Moment)moment;
- (void)probeRefreshing:(const std::function<void()> &)body;
#endif
@end

namespace {

// The element's views, which the model calls.
class ElementView final : public SearchElementView {
public:
    explicit ElementView(JLSearchController *owner) : m_owner(owner) {}
    ~ElementView() override {
        watchInput(false);
        watchKeys(false);
    }

    JLSearchRootView *root = nil;
    JLSearchBar *bar = nil;
    JLSearchStripView *strip = nil;
    JLSearchResultsView *results = nil;
    SimPlaylistPanelViewController *browser = nil;  // nil for jl_browser=none

    // The results take the Browser's frame, or with jl_browser=none the same rest.
    void place() {
        const NSSize size = root.bounds.size;
        const SearchElementLayout at = layoutSearchElement(jl::size(size), [strip preferredHeightForWidth:size.width]);
        bar.frame = jl::cg(at.field);
        strip.frame = jl::cg(at.strip);
        if (browser) browser.view.frame = jl::cg(at.rest);
        results.frame = jl::cg(at.rest);
    }

    std::string fieldText() override { return bar.text.UTF8String ?: ""; }
    bool composing() override { return bar.composing; }
    bool fieldFocused() override { return bar.hasFocus; }
    void focusField() override { [bar focusKeepingText]; }

    bool rowsFocused() override { return results.hasFocus; }
    bool focusRows() override { return [root.window makeFirstResponder:results.rowsView]; }
    void setItems(std::vector<SearchResultItem> items) override {
        NSMutableArray<JLSearchResultItem *> *shown = [NSMutableArray arrayWithCapacity:items.size()];
        for (const SearchResultItem &item : items) [shown addObject:[JLSearchResultItem itemWith:item]];
        results.items = shown;
    }
    void selectRow(int64_t index) override { results.selectedIndex = (NSInteger)index; }
    bool selectFirstRow(int64_t source) override { return [results selectFirstUsableOfSource:(NSInteger)source]; }
    // The Browser's root at alpha 0 and out of the accessibility tree, never hidden: the status pill and S21 read it as
    // visible (D8).
    void showResults(bool shown) override {
        results.hidden = !shown;
        if (browser) browser.view.alphaValue = shown ? 0 : 1;
        root.accessibilityHiddenView = shown && browser ? browser.view : nil;
    }

    void setStrip(std::vector<SearchStripLine> lines, bool spinning) override {
        NSMutableArray<JLSearchStripLine *> *shown = [NSMutableArray arrayWithCapacity:lines.size()];
        for (const SearchStripLine &line : lines) {
            NSString *action = line.action.empty() ? nil : stringOf(line.action);
            JLSearchStripLine *each =
                line.prompt ? [JLSearchStripLine promptWithText:stringOf(line.text)
                                                         action:action
                                                            tag:(NSInteger)line.tag
                                                   secondAction:line.secondAction.empty() ? nil : stringOf(line.secondAction)
                                                      secondTag:(NSInteger)line.secondTag]
                            : [JLSearchStripLine lineWithText:stringOf(line.text) action:action tag:(NSInteger)line.tag];
            each.lit = line.lit;
            each.toolTip = line.toolTip.empty() ? nil : stringOf(line.toolTip);
            [shown addObject:each];
        }
        strip.lines = shown;
        strip.spinning = spinning;
        place();
    }
    void setStripMenu(std::vector<SearchStripMenuItem> items) override {
        NSMutableArray<JLSearchStripMenuItem *> *shown = [NSMutableArray arrayWithCapacity:items.size()];
        for (const SearchStripMenuItem &item : items) {
            [shown addObject:item.command == SearchStripCommand::None
                                 ? [JLSearchStripMenuItem separatorItem]
                                 : [JLSearchStripMenuItem itemWithTitle:stringOf(item.title)
                                                                toolTip:item.toolTip.empty() ? nil : stringOf(item.toolTip)
                                                                    tag:static_cast<NSInteger>(item.command)
                                                                     on:item.checked]];
        }
        strip.menuItems = shown;
    }
    void setLitStyle(int64_t style) override { strip.litStyle = (NSInteger)style; }
    void announceLitLine() override { [strip announceLitLine]; }

    bool focusBrowser() override { return [root.window makeFirstResponder:browser.listView]; }

    bool onScreen() override { return root.window.isVisible && !root.isHiddenOrHasHiddenAncestor; }
    bool seen() override { return simplaylist::searchFieldOwnerShowsIn(root, root.window); }
    bool browserPanelVisible() override { return SimPlaylistVisibleBrowserPanelExists(); }
    bool browserOnScreen() override { return SimPlaylistBrowserOnScreen(); }
    bool focusInBrowserPanel() override {
        id responder = root.window.firstResponder;
        return [responder isKindOfClass:[NSView class]] && SimPlaylistViewIsInBrowserPanel(responder);
    }

    void beep() override { NSBeep(); }
    void askForPage() override {
        NSWindow *window = root.window;
        if (window) [[NSNotificationCenter defaultCenter] postNotificationName:@(kJLSearchPageRequest) object:window];
    }
    void openPreferences() override { SimPlaylistShowBehaviorPage(); }
    void copyText(const std::string &line) override {
        NSPasteboard *pasteboard = NSPasteboard.generalPasteboard;
        [pasteboard clearContents];
        [pasteboard setString:stringOf(line) forType:NSPasteboardTypeString];
    }

    void watchInput(bool on) override {
        __weak JLSearchController *owner = m_owner;
        watch(on, m_inputMonitor,
              NSEventMaskLeftMouseDown | NSEventMaskRightMouseDown | NSEventMaskOtherMouseDown | NSEventMaskKeyDown,
              ^NSEvent *(NSEvent *event) {
            [owner inputSeen:event];
            return event;
        });
    }
    void watchKeys(bool on) override {
        __weak JLSearchController *owner = m_owner;
        watch(on, m_keyMonitor, NSEventMaskKeyDown | NSEventMaskKeyUp, ^NSEvent *(NSEvent *event) {
            return [owner swallowsKey:event] ? nil : event;
        });
    }

    // Holds the controller, and with it the model, until body is through.
    void turn(Turn turn, const std::function<void()> &body) override {
        __attribute__((objc_precise_lifetime)) JLSearchController *held = m_owner;
        if (!held) return;
#if SIMPLAYLIST_PROBE
        std::optional<simplaylist::probe_time::Span> span;  // U3-2 P1
        if (turn == Turn::Cover) span.emplace(simplaylist::probe_time::kCover);
        if (turn == Turn::Settle) span.emplace(simplaylist::probe_time::kHost);
#else
        (void)turn;
#endif
        body();
    }
#if SIMPLAYLIST_PROBE
    void moment(Moment which) override { [m_owner probeNote:which]; }
    void refreshing(const std::function<void()> &body) override { [m_owner probeRefreshing:body]; }
#endif

private:
    static void watch(bool on, id __strong &monitor, NSEventMask events, NSEvent *(^seen)(NSEvent *)) {
        if (on == (monitor != nil)) return;
        if (on) {
            monitor = [NSEvent addLocalMonitorForEventsMatchingMask:events handler:seen];
        } else {
            [NSEvent removeMonitor:monitor];
            monitor = nil;
        }
    }

    __weak JLSearchController *m_owner;
    id m_inputMonitor = nil, m_keyMonitor = nil;
};

class ElementHost final : public SearchElementHost {
public:
    std::shared_ptr<HostSession> open(std::function<void()> changed) override {
        return simplaylist::search::openSearchSession(std::move(changed));
    }
    void settingsChanged() override {
        [[NSNotificationCenter defaultCenter] postNotificationName:SimPlaylistSettingsChangedNotification object:nil];
    }
    bool browsingOn() override { return simplaylist::browsingOn(); }
    void turnOnBrowsing() override { simplaylist::storeBrowsingMode(1); }
    PlaylistKind browserKind() override { return simplaylist::browserKind(); }
    std::function<bool()> browserUnchanged() override {
        return [before = simplaylist::browserContent()] { return simplaylist::browserContent() == before; };
    }

    bool browserHasFocusItem() override { return m_browser.hasFocusItem(); }
    bool browserHasTracks() override { return m_browser.hasTracks(); }
    void focusFirstInBrowser() override { m_browser.focusFirst(); }
    void selectInBrowser(size_t place) override { m_browser.select(place); }

private:
    BrowserPlaylist m_browser{[] { return simplaylist::findRole(PanelRole::Browser); }};
};

#if SIMPLAYLIST_PROBE
uint64_t g_probeRefreshCount = 0;  // main's
uint64_t g_probeRefreshNs = 0;
#endif

}  // namespace

@implementation JLSearchController {
    simplaylist::SearchHostParams _params;
    // The model goes first: it calls the other two.
    std::unique_ptr<ElementView> _view;
    ElementHost _host;
    std::unique_ptr<SearchElementModel> _model;
#if SIMPLAYLIST_PROBE
    NSUInteger _probeRepeatsSwallowed;
    NSUInteger _probeCovers;
    uint64_t _probeSettleRanNs;
    uint64_t _probeSettleLandedNs;
#endif
}

- (instancetype)initWithParameters:(NSDictionary *)params {
    self = [super initWithNibName:nil bundle:nil];
    if (self) {
        _params = simplaylist::parseSearchHostParams(jl::hostParameters(params));
        _view = std::make_unique<ElementView>(self);
        _model = std::make_unique<SearchElementModel>(_params, *_view, _host, simplaylist::hostExecutor(),
                                                      simplaylist::hostSettings());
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
        // Back in the Browser (S52), from any panel.
        [[NSNotificationCenter defaultCenter] addObserver:self
                                                 selector:@selector(browserWentBack:)
                                                     name:SimPlaylistBrowserWentBackNotification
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
    _model.reset();
}

- (JLSearchBar *)searchBar {
    [self view];
    return _view->bar;
}

- (JLSearchStripView *)strip {
    [self view];
    return _view->strip;
}

- (SimPlaylistPanelViewController *)browserController {
    [self view];
    return _view->browser;
}

- (JLSearchResultsView *)resultsView {
    [self view];
    return _view->results;
}

- (BOOL)resultsCover {
    return _model->covered();
}

// Sent to a weak self, these hold the controller while body runs, and do nothing without it.
- (void)tell:(void (^)(SearchElementModel &model))body {
    body(*_model);
}
- (BOOL)ask:(bool (^)(SearchElementModel &model))question {
    return question(*_model);
}

- (void)loadView {
    JLSearchRootView *root = [[JLSearchRootView alloc] initWithFrame:NSMakeRect(0, 0, 480, 360)];
    root.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;

    JLSearchBar *bar = [[JLSearchBar alloc] initWithFrame:NSZeroRect];
    [root addSubview:bar];
    JLSearchStripView *strip = [[JLSearchStripView alloc] initWithFrame:NSZeroRect];
    strip.showsBorder = simplaylist::showsStripBorder(_params);
    [root addSubview:strip];

    SimPlaylistPanelViewController *browser = nil;
    if (_params.browser == simplaylist::SearchBrowser::Embedded) {
        NSMutableDictionary *embedded = [NSMutableDictionary dictionary];
        for (const auto &[key, value] : simplaylist::embeddedPanelParameters(_params)) {
            embedded[stringOf(key)] = stringOf(value);
        }
        // Its own instantiate mark: the probe counts the embedded Browser as a panel.
        SPL_MARK(instantiate);
        browser = SimPlaylistMakePanel(embedded);
        [self addChildViewController:browser];
        [root addSubview:browser.view];
    }
    // A later sibling than the Browser, so it is above it where they overlap (U3-1 D8).
    JLSearchResultsView *results = [[JLSearchResultsView alloc] initWithFrame:NSZeroRect];
    results.hidden = YES;
    if (browser) [results refuseDragTypes:browser.listView.registeredDraggedTypes];
    [root addSubview:results];

    _view->root = root;
    _view->bar = bar;
    _view->strip = strip;
    _view->results = results;
    _view->browser = browser;

    __weak JLSearchController *weakSelf = self;
    browser.backToResults = ^{
        [weakSelf backFromBrowser];
    };
    browser.switchSource = ^BOOL(NSInteger delta) {
        return [weakSelf ask:^bool(SearchElementModel &model) { return model.showOtherSource((int)delta, false); }];
    };
    browser.toField = ^{
        [weakSelf.searchBar focusKeepingText];
    };
    bar.onTextChanged = ^(NSString *) {
        [weakSelf tell:^(SearchElementModel &model) { model.textChanged(); }];
    };
    bar.onReturn = ^{
        [weakSelf tell:^(SearchElementModel &model) { model.returnPressed(); }];
    };
    bar.onEscapeWhenEmpty = ^{
        [weakSelf tell:^(SearchElementModel &model) { model.escapeWhenEmpty(); }];
    };
    bar.onStep = ^BOOL(NSInteger delta, SourceKey key) {
        return [weakSelf ask:^bool(SearchElementModel &model) { return model.step((int)delta, key); }];
    };
    bar.onTab = ^BOOL {
        return [weakSelf ask:^bool(SearchElementModel &model) { return model.tab(); }];
    };
    bar.onSourceKey = ^BOOL(NSInteger delta) {
        return [weakSelf ask:^bool(SearchElementModel &model) { return model.moveMark((int)delta); }];
    };
    bar.onPreferences = ^{
        SimPlaylistShowBehaviorPage();
    };
    bar.onFocusChanged = ^{
        [weakSelf tell:^(SearchElementModel &model) { model.focusMoved(); }];
    };
    bar.onComposingChanged = ^{
        [weakSelf tell:^(SearchElementModel &model) { model.composingChanged(); }];
    };
    strip.onAction = ^(NSInteger tag) {
        [weakSelf tell:^(SearchElementModel &model) { model.stripButton(tag); }];
    };
    strip.onLineClick = ^(NSInteger tag) {
        [weakSelf tell:^(SearchElementModel &model) { model.sourceClicked(tag); }];
    };
    results.onFocusChanged = bar.onFocusChanged;
    results.onMoveToField = ^{
        [weakSelf tell:^(SearchElementModel &model) { model.leaveRows(); }];
    };
    results.onSelect = ^(NSInteger index) {
        [weakSelf tell:^(SearchElementModel &model) { model.rowSelected(index); }];
    };
    results.onMarkSource = ^(NSInteger source) {
        [weakSelf tell:^(SearchElementModel &model) { model.sourceHeaderClicked(source); }];
    };
    results.onVerb = ^(JLSearchResultVerb verb, NSInteger index) {
        [weakSelf tell:^(SearchElementModel &model) { model.verb(static_cast<SearchRowVerbs::Verb>(verb), index); }];
    };
    results.dragWriter = ^id<NSPasteboardWriting>(NSInteger index) {
        return [weakSelf dragWriterAt:index];
    };
    // H6: hidden when the layout pins jl_style, which the embedded Browser takes over any stored style.
    strip.styleIconsShown = !_params.panel.style.has_value();
    strip.onStyleClick = ^(NSInteger style) {
        [weakSelf tell:^(SearchElementModel &model) { model.styleClicked(style); }];
    };
    strip.onMenuItem = ^(NSInteger tag) {
        [weakSelf tell:^(SearchElementModel &model) { model.menuChosen(static_cast<SearchStripCommand>(tag)); }];
    };
    root.onLayout = ^{
        [weakSelf placeSubviews];
    };
    root.onSearchKey = ^{
        [weakSelf focusField];
    };
    root.onUnhide = ^{
        [weakSelf tell:^(SearchElementModel &model) { model.shownAgain(); }];
    };
    root.searchKeyScope = bar;
    root.resultsKeyScope = results;
    self.view = root;
    // Cmd+Shift+F in this window finds the element here (SimPlaylistMenuSearch.h, design S37).
    simplaylist::registerSearchFieldOwner(self);
    simplaylist::installSearchPageShortcut();
    [self applyResultsLook];
    _model->loaded();
}

- (void)placeSubviews {
    _view->place();
}

// The results' background as the element's panels have theirs (core/simplaylist/PanelHostParams.h's panelBackground): filled where a
// panel fills, the panels' glass where a panel has its own, nothing under the shell.
- (void)applyResultsLook {
    if (!self.isViewLoaded) return;
    const bool glass =
        simplaylist_config::getConfigBool(simplaylist_config::kGlassBackground, simplaylist_config::kDefaultGlassBackground);
    const simplaylist::PanelBackground background =
        simplaylist::panelBackground(glass, _params.panel, fb2k_ui::shouldReduceTransparency());
    _view->results.fill = background.fill;
    _view->results.ownBlur = background.ownBlur;
}

- (void)browserKindChanged:(NSNotification *)notification {
    _model->browserKindChanged();
}

- (void)browserWentBack:(NSNotification *)notification {
    _model->browserWentBack();
}

- (void)settingsChanged:(NSNotification *)notification {
    _model->settingsChanged();
    [self applyResultsLook];
}

- (void)browsingModeApplied:(NSNotification *)notification {
    _model->browsingApplied();
}

#pragma mark - The app's events

- (void)inputSeen:(NSEvent *)event {
    _model->inputSeen([event] {
        NSWindow *window = event.window;
        NSView *target = nil;
        if (event.type == NSEventTypeKeyDown) {
            id responder = window.firstResponder;
            if ([responder isKindOfClass:[NSView class]]) target = responder;
        } else {
            NSView *root = window.contentView;
            target = [root hitTest:[root.superview convertPoint:event.locationInWindow fromView:nil]];
        }
        return SimPlaylistViewIsInBrowserPanel(target);
    });
}

- (BOOL)swallowsKey:(NSEvent *)event {
    const BOOL swallows = _model->swallowsKey(event.type == NSEventTypeKeyDown, simplaylist::isDeleteKeyEvent(event, true),
                                              event.isARepeat);
#if SIMPLAYLIST_PROBE
    if (swallows) _probeRepeatsSwallowed++;
#endif
    return swallows;
}

#pragma mark - SimPlaylistSearchFieldOwner

- (NSView *)searchFieldOwnerView {
    return self.isViewLoaded ? self.view : nil;
}

- (void)focusField {
    [self.searchBar focusSelectingAll];
}

- (BOOL)canGoBackFromBrowser {
    return _model->canGoBack();
}

- (void)backFromBrowser {
    _model->goBack();
}

// From a Browser panel of its own in the window.
- (BOOL)showSourceFromBrowser:(NSInteger)delta {
    return _model->showOtherSource((int)delta, true);
}

- (void)navigateTo:(const BrowserLinks::Navigation &)navigation {
    _model->navigate(navigation);
}

- (BOOL)pageUnanswered {
    return _model->pageUnanswered();
}

#pragma mark - A row's drag

// A result row's drag (U3-1 P5, D26): one pasteboard item, as a one-track panel drag. The track's file as a panel's drag
// offers it (DragNativePath.h, as DragSourceBuilder.mm does): a URL for a file on a local volume that is there, a promise
// for every mac-volume track (its handle's stats from the session) and for one off the local volumes, nothing for a missing
// file; beside it the JL entity list of the one track or playable mix, its provider's GUID as src (SimPlaylistDragItem.h's
// trackDragItem). nil for a container, a stale row or Show all: no drag.
- (nullable id<NSPasteboardWriting>)dragWriterAt:(NSInteger)index {
    const std::optional<HostDragTrack> track = _model->dragTrack(index);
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

#if SIMPLAYLIST_PROBE
- (void)probeNote:(SearchElementView::Moment)moment {
    using Moment = SearchElementView::Moment;
    switch (moment) {
        case Moment::Covers: _probeCovers++; break;
        case Moment::SettleStarts: _probeSettleRanNs = clock_gettime_nsec_np(CLOCK_UPTIME_RAW); break;
        case Moment::SettleRuns:
            if (self.probeSettleRuns) self.probeSettleRuns();
            break;
        case Moment::SettleLands: _probeSettleLandedNs = clock_gettime_nsec_np(CLOCK_UPTIME_RAW); break;
        case Moment::NavigationRuns:
            if (self.probeNavigationRuns) self.probeNavigationRuns();
            break;
    }
}

- (void)probeRefreshing:(const std::function<void()> &)body {
    const uint64_t start = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
    body();
    g_probeRefreshCount++;
    g_probeRefreshNs += clock_gettime_nsec_np(CLOCK_UPTIME_RAW) - start;
    if (self.probeRefresh) self.probeRefresh();
}

- (NSString *)probeHostParams {
    return stringOf(simplaylist::describe(_params));
}

- (BOOL)probeShowing {
    return _model->session() && _model->session()->showing();
}

+ (uint64_t)probeRefreshCount {
    return g_probeRefreshCount;
}

+ (uint64_t)probeRefreshTotalNs {
    return g_probeRefreshNs;
}

// The row at a results index; none for another item or no such index.
- (std::optional<SearchSession::RowData>)probeRowAt:(NSInteger)index {
    const std::vector<SearchSession::LayoutItem> &items = _model->items();
    if (!_model->session() || index < 0 || (size_t)index >= items.size()) return std::nullopt;
    return _model->session()->rowAt(items[(size_t)index]);
}

- (NSString *)probeRowIdAt:(NSInteger)index {
    const std::optional<SearchSession::RowData> row = [self probeRowAt:index];
    return row ? stringOf(row->id) : @"";
}

- (NSInteger)probeHeldRowsAt:(NSInteger)index {
    const std::vector<SearchSession::LayoutItem> &items = _model->items();
    if (!_model->session() || index < 0 || (size_t)index >= items.size()) return 0;
    const SearchSession::LayoutItem &item = items[(size_t)index];
    if (item.type != SearchSession::ItemType::Row) return 0;
    return (NSInteger)_model->session()->heldRows(item.source, item.ref.kind);
}

- (NSString *)probeRowLocationAt:(NSInteger)index subsong:(uint32_t *)subsong {
    const std::optional<SearchSession::RowData> row = [self probeRowAt:index];
    *subsong = row ? row->subsong : 0;
    return row ? stringOf(row->location) : @"";
}

- (BOOL)probeDragStatsKnownAt:(NSInteger)index {
    const std::optional<HostDragTrack> track = _model->dragTrack(index);
    return track && track->stats.known();
}

- (NSUInteger)probeDeleteRepeatsSwallowed {
    return _probeRepeatsSwallowed;
}

- (NSInteger)probeSettlePhase {
    return (NSInteger)_model->settle().phase();
}

- (BOOL)probeSettleOwed {
    return _model->settleOwed();
}

- (NSUInteger)probeCovers {
    return _probeCovers;
}

- (uint64_t)probeBrowserInputs {
    return _model->browserInputs();
}

- (uint64_t)probeSettleRanNs {
    return _probeSettleRanNs;
}

- (uint64_t)probeSettleLandedNs {
    return _probeSettleLandedNs;
}

- (BOOL)probeNavigating {
    return _model->navigating();
}

- (JLSearchProbeRows)probeRows {
    JLSearchProbeRows out;
    JLSearchResultsView *results = _view->results;
    NSView *rows = results.rowsView;
    const std::vector<SearchSession::LayoutItem> &items = _model->items();
    out.shown = _model->covered();
    out.clipOrigin = rows.enclosingScrollView.contentView.bounds.origin;
    out.stripHeight = _view->strip.frame.size.height;
    out.lines.reserve(items.size());
    for (size_t i = 0; i < items.size(); i++) {
        JLSearchProbeRows::Line line;
        line.item = items[i];
        if (const std::optional<SearchSession::RowData> row = [self probeRowAt:(NSInteger)i]) line.rowId = row->id;
        line.frame = [rows convertRect:[results frameOfItemAtIndex:(NSInteger)i] toView:nil];
        out.lines.push_back(std::move(line));
    }
    return out;
}
#endif

@end
