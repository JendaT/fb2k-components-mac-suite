//
//  JLSearchControllerOrderTests.mm
//  foo_simplaylist_mac
//
//  The order in which the jl_search element's controller (UI/JLSearchController.mm) calls its views, its session and the
//  host. Several of its rules are only an order: the field takes the focus before the results hide, Back focuses the field
//  before it covers and the row after, a new session has the text before the old one closes, and so on. The whole
//  controller runs here, with its real field, strip and result rows in a window that never shows; the session, the
//  settings, the Browser panel and the playlist manager are stand-ins that write down each call. The record is
//  core/simplaylist/tests/fixtures/search-order.txt: a "== " line for each case, "> " for what the user or the host did,
//  and the calls that followed.
//
//  Timers run on a clock of the test's own, so a busy machine changes nothing. Not covered: the event monitors' own
//  delivery, a row's drag and [Copy Browser Panel Line], which writes the pasteboard.
//
// TEST_CFLAGS: -I@PROJECT@/Tests/FakeSdk -I@PROJECT@/Tests/FakeSdk/foobar2000 -Wno-nullability-completeness
// TEST_DEPS: src/UI/JLSearchBar.mm src/UI/JLSearchStripView.mm src/UI/JLSearchResultsView.mm
// TEST_DEPS: src/UI/SimPlaylistDragItem.mm src/UI/SimPlaylistDropPayload.mm src/Core/SimPlaylistNotifications.mm
// TEST_DEPS: ../../shared/mac/MacBridge.mm
// TEST_CFLAGS: -DJL_OBJC_PREFIX=foo_jl_simplaylist
// TEST_FRAMEWORKS: AppKit UniformTypeIdentifiers

#import <AppKit/AppKit.h>

#import "../src/UI/JLSearchBar.h"
#import "../src/UI/JLSearchResultsView.h"
#import "../src/UI/JLSearchStripView.h"

#include "TestHarness.h"
#include "simplaylist/tests/FixtureFile.h"

namespace {

std::vector<std::string> g_trace;

void note(const std::string &line) { g_trace.push_back(line); }
void act(const std::string &line) { note("> " + line); }

struct Timer {
    int64_t at;
    dispatch_block_t block;
};
std::vector<Timer> g_timers;
int64_t g_now = 0;  // ms

void afterOnTestClock(dispatch_time_t, int64_t delayMs, dispatch_block_t block) {
    g_timers.push_back({g_now + delayMs, [block copy]});
}

}  // namespace

@interface TracedBar : JLSearchBar
@end
@implementation TracedBar
- (void)focusKeepingText {
    note("field: focus, text kept");
    [super focusKeepingText];
}
- (void)focusSelectingAll {
    note("field: focus, text selected");
    [super focusSelectingAll];
}
@end

@interface TracedResults : JLSearchResultsView
@end
@implementation TracedResults
- (void)setItems:(NSArray<JLSearchResultItem *> *)items {
    std::string line = "results: items";
    for (JLSearchResultItem *item in items) {
        line += item == items.firstObject ? " " : ", ";
        line += item.title.UTF8String ?: "";
        if (item.usable) line += "*";
    }
    note(line);
    [super setItems:items];
}
- (void)setSelectedIndex:(NSInteger)index {
    note("results: select " + std::to_string(index));
    [super setSelectedIndex:index];
}
- (void)setHidden:(BOOL)hidden {
    note(hidden ? "results: hide" : "results: show");
    [super setHidden:hidden];
}
@end

@interface TracedStrip : JLSearchStripView
@end
@implementation TracedStrip
- (void)setLines:(NSArray<JLSearchStripLine *> *)lines {
    std::string text = "strip:";
    for (JLSearchStripLine *line in lines) {
        text += std::string(" [") + (line.lit ? "*" : "") + line.text.UTF8String;
        if (line.actionTitle) text += std::string(" | ") + line.actionTitle.UTF8String;
        text += "]";
    }
    note(text);
    [super setLines:lines];
}
- (void)setSpinning:(BOOL)spinning {
    if (spinning != self.spinning) note(spinning ? "strip: spinner on" : "strip: spinner off");
    [super setSpinning:spinning];
}
- (void)setMenuItems:(NSArray<JLSearchStripMenuItem *> *)items {
    std::string on;
    for (JLSearchStripMenuItem *item in items) on += item.separator ? "" : item.on ? "x" : "-";
    note("strip: menu " + on);
    [super setMenuItems:items];
}
- (void)setLitStyle:(NSInteger)style {
    note("strip: lit style " + std::to_string(style));
    [super setLitStyle:style];
}
- (void)announceLitLine {
    note("strip: announce");
}
@end

// The controller itself, with the traced views in place of its own, its delays on the test's clock and its beeps written
// down. Its other headers come first, so that nothing but the controller reads the replacements.
#import "../src/UI/SimPlaylistController.h"
#import "../src/UI/SimPlaylistController+Binding.h"
#import "../src/UI/SimPlaylistMenuSearch.h"
#import "../src/Integration/PlaylistCallbacks.h"
#include "../src/Integration/DragNativePath.h"
#include "../src/Integration/SourceHost.h"
#define JLSearchBar TracedBar
#define JLSearchResultsView TracedResults
#define JLSearchStripView TracedStrip
#define NSBeep() note("beep")
#define dispatch_time(base, delta) ((delta) / (int64_t)NSEC_PER_MSEC)
#define dispatch_after(when, queue, block) afterOnTestClock(DISPATCH_TIME_NOW, (int64_t)(when), block)
#include "../src/UI/JLSearchController.mm"
#undef JLSearchBar
#undef JLSearchResultsView
#undef JLSearchStripView
#undef NSBeep
#undef dispatch_time
#undef dispatch_after

#pragma mark - The host

using SearchSession::ItemType;
using SearchSession::LayoutItem;
using SearchSession::RowState;
using SearchSession::Section;

namespace {

struct World {
    SearchMode mode = SearchMode::Preview;
    bool split = false;
    bool browsing = true;
    bool browserVisible = true;
    size_t browserItems = 5;
    size_t browserFocus = SIZE_MAX;
    // What a session answers.
    std::vector<std::string> sources = {"Library", "Radio Hub"};
    InstantHits hits = InstantHits::Under;
    bool ready = true;
    bool delivered = false;  // results have come for the text
    bool holdsShow = false;
    SearchRowVerbs::Action verbAction = SearchRowVerbs::Action::PlayList;
    int sessions = 0;
};
World g_world;

NSView *g_browserView = nil;

}  // namespace

void fakeSdkCall(const std::string &call) { note(call); }

bool jl::simplaylist::runGuarded(const char *, const std::function<void()> &body) noexcept {
    body();
    return true;
}
size_t fakeBrowserItemCount() { return g_world.browserItems; }
size_t fakeBrowserFocusItem() { return g_world.browserFocus; }
void fakeSetBrowserFocusItem(size_t item) { g_world.browserFocus = item; }

namespace jl::simplaylist::search {

struct HostSession::Impl {
    int number = 0;
    std::function<void()> changed;
    std::string text;
    SearchSession::Mark mark;
    bool holds = false;
    bool split = g_world.split;
    // The one Show, verb, settle or navigation that runs.
    std::function<void(ShowOutcome, std::string)> done;
    std::function<void(ShowOutcome, std::optional<size_t>, std::string)> navigated;
    std::function<bool()> mayWrite;
    bool settling = false;

    std::string name() const { return "session " + std::to_string(number) + ": "; }
};

namespace {
std::weak_ptr<HostSession::Impl> g_session;  // the last one opened
}

HostSession::HostSession(std::shared_ptr<Impl> impl) : m_impl(std::move(impl)) {}
HostSession::~HostSession() { note(m_impl->name() + "close"); }

std::shared_ptr<HostSession> openStandIn(std::function<void()> changed) {
    auto impl = std::make_shared<HostSession::Impl>();
    impl->number = ++g_world.sessions;
    impl->changed = std::move(changed);
    g_session = impl;
    note(impl->name() + "open");
    return std::make_shared<HostSession>(impl);
}

void HostSession::setText(const std::string &typed) {
    note(m_impl->name() + "text \"" + typed + "\"");
    if (LocalQuery::normalize(typed) == LocalQuery::normalize(m_impl->text)) return;
    m_impl->text = typed;
    m_impl->done = nullptr;
    m_impl->navigated = nullptr;
    m_impl->settling = false;
    if (!m_impl->mark.chosen) m_impl->mark.source = 0;
    g_world.delivered = false;
}
void HostSession::returnPressed(std::function<void(ShowOutcome, std::string)> done) {
    note(m_impl->name() + "return, source " + std::to_string(m_impl->mark.source));
    m_impl->done = std::move(done);
    m_impl->navigated = nullptr;
    m_impl->settling = false;
}
bool HostSession::showing() const { return m_impl->done || m_impl->navigated; }
void HostSession::settle(std::function<bool()> mayWrite, std::function<void(ShowOutcome, std::string)> done) {
    note(m_impl->name() + "settle, source " + std::to_string(m_impl->mark.source));
    m_impl->mayWrite = std::move(mayWrite);
    m_impl->done = std::move(done);
    m_impl->settling = true;
}
void HostSession::cancelSettle() {
    note(m_impl->name() + "cancel settle");
    if (m_impl->settling) m_impl->done = nullptr;
    m_impl->settling = false;
}
std::optional<size_t> HostSession::markedSource() const {
    return m_impl->text.empty() ? std::nullopt : std::optional<size_t>(m_impl->mark.source);
}
bool HostSession::localMarked() const { return !m_impl->text.empty() && m_impl->mark.source == 0; }
InstantHits HostSession::markedHits() const { return g_world.delivered ? g_world.hits : InstantHits::Pending; }
bool HostSession::markedReady() const { return g_world.ready; }
SearchRowVerbs::Plan HostSession::verbPlan(const LayoutItem &item, SearchRowVerbs::Verb) {
    SearchRowVerbs::Plan plan;
    if (!SearchSession::usable(item)) return plan;
    plan.action = !g_world.browsing                   ? SearchRowVerbs::Action::Prompt
                  : item.type == ItemType::ShowAll    ? SearchRowVerbs::Action::ShowAll
                                                      : g_world.verbAction;
    return plan;
}
void HostSession::rowVerb(const LayoutItem &item, SearchRowVerbs::Verb verb,
                          std::function<void(ShowOutcome, std::string)> done) {
    note(m_impl->name() + "row verb " + std::to_string((int)verb) + ", slot " + std::to_string(item.slot));
    m_impl->done = std::move(done);
    m_impl->navigated = nullptr;
    m_impl->settling = false;
}
void HostSession::navigate(HostNavigation navigation,
                           std::function<void(ShowOutcome, std::optional<size_t>, std::string)> done) {
    note(m_impl->name() + "navigate to " + navigation.label);
    m_impl->navigated = std::move(done);
    m_impl->mayWrite = std::move(navigation.wanted);
    m_impl->done = nullptr;
    m_impl->settling = false;
}
void HostSession::cancelNavigation() {
    note(m_impl->name() + "cancel navigation");
    m_impl->navigated = nullptr;
}
bool HostSession::browserHoldsShow() { return m_impl->holds && g_world.holdsShow; }
void HostSession::takeHold(HostSession &from) {
    note(m_impl->name() + "take the hold of session " + std::to_string(from.m_impl->number));
    m_impl->holds = from.m_impl->holds;
    from.m_impl->holds = false;
}
bool HostSession::moveMark(int delta) {
    const long to = (long)m_impl->mark.source + delta;
    const bool moved = to >= 0 && to < (long)g_world.sources.size();
    note(m_impl->name() + "move the mark by " + std::to_string(delta) + (moved ? "" : ", at the end"));
    if (moved) m_impl->mark = {(size_t)to, true, m_impl->text};
    return moved;
}
void HostSession::markSource(size_t source, bool chosen) {
    note(m_impl->name() + "mark " + std::to_string(source) + (chosen ? ", chosen" : ""));
    m_impl->mark = {source, chosen, m_impl->text};
}
SearchSession::Mark HostSession::mark() const { return m_impl->mark; }
void HostSession::putBackMark(SearchSession::Mark mark) {
    note(m_impl->name() + "put the mark back to " + std::to_string(mark.source));
    m_impl->mark = std::move(mark);
}
void HostSession::openSettings(size_t source) { note(m_impl->name() + "open settings " + std::to_string(source)); }
size_t HostSession::sourceCount() const { return g_world.sources.size(); }
std::string HostSession::sourceNote(size_t) const { return {}; }
bool HostSession::splitLocal() const { return m_impl->split; }
HostLine HostSession::line(size_t source, bool toShow) const {
    HostLine line;
    line.visible = true;
    line.marked = source == m_impl->mark.source;
    line.text = g_world.sources[source] + (g_world.delivered ? ": 12" : "") + (line.marked && toShow ? ", to show" : "");
    return line;
}
std::vector<LayoutItem> HostSession::layout() const {
    std::vector<LayoutItem> items;
    if (!g_world.delivered || m_impl->text.empty()) return items;
    for (size_t source = 0; source < g_world.sources.size(); source++) {
        LayoutItem header;
        header.type = ItemType::SourceHeader;
        header.source = source;
        header.text = g_world.sources[source];
        items.push_back(header);
        for (uint32_t slot = 0; slot < 2; slot++) {
            LayoutItem row;
            row.source = source;
            row.section = Section::Tracks;
            row.slot = slot;
            items.push_back(row);
        }
        LayoutItem all;
        all.type = ItemType::ShowAll;
        all.source = source;
        all.text = "Show all";
        items.push_back(all);
    }
    return items;
}
std::optional<SearchSession::RowData> HostSession::rowAt(const LayoutItem &item) const {
    if (item.type != ItemType::Row) return std::nullopt;
    SearchSession::RowData row;
    row.id = std::to_string(item.source) + "." + std::to_string(item.slot);
    row.title = "Track " + row.id;
    return row;
}
bool HostSession::hasSomethingToShow() const { return g_world.delivered; }
bool HostSession::stillUsable(const LayoutItem &) const { return g_world.delivered; }
size_t HostSession::heldRows(size_t, SearchSession::EntityKind) const { return 2; }
std::optional<HostDragTrack> HostSession::dragTrack(const LayoutItem &) const { return std::nullopt; }

}  // namespace jl::simplaylist::search

namespace simplaylist {

std::shared_ptr<search::HostSession> search::openSearchSession(std::function<void()> changed) {
    return jl::simplaylist::search::openStandIn(std::move(changed));
}

SearchMode loadSearchMode() { return g_world.mode; }
void storeSearchMode(SearchMode mode) {
    note("store search mode " + std::to_string((int)mode));
    g_world.mode = mode;
}
bool loadSearchSplitLocal() { return g_world.split; }
void storeSearchSplitLocal(bool split) {
    note(std::string("store split ") + (split ? "on" : "off"));
    g_world.split = split;
}
int64_t loadKindStyle(PlaylistKind) { return -1; }
DisplayStyle loadDisplayStyle() { return DisplayStyle(0); }
void storeDisplayStyleKeyWrite(const DisplayStyleKeyWrite &) { note("store display style"); }
PlaylistKind browserKind() { return PlaylistKind::Search; }
bool browsingOn() { return g_world.browsing; }
bool storeBrowsingMode(int64_t mode) {
    note("store Browsing " + std::to_string(mode));
    return true;
}
BrowserContent browserContent() { return {}; }
std::optional<size_t> findRole(PanelRole) { return 3; }
void installSearchPageShortcut() {}

}  // namespace simplaylist
std::optional<PlaylistRef> jl::simplaylist::playlistRefAt(t_size) { return PlaylistRef(); }

void SimPlaylistShowBehaviorPage(void) { note("open Preferences"); }
BOOL SimPlaylistVisibleBrowserPanelExists(void) { return g_world.browserVisible; }
BOOL SimPlaylistBrowserOnScreen(void) { return g_world.browserVisible; }
BOOL SimPlaylistViewIsInBrowserPanel(NSView *view) { return g_browserView && [view isDescendantOf:g_browserView]; }

#pragma mark - The window

@interface TracedBrowserView : NSView
@end
@implementation TracedBrowserView
- (BOOL)acceptsFirstResponder {
    return YES;
}
- (void)setAlphaValue:(CGFloat)alpha {
    note(alpha == 0 ? "browser: covered" : "browser: uncovered");
    [super setAlphaValue:alpha];
}
@end

// What the element makes for its embedded Browser: none of the panel's other methods is called here.
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wincomplete-implementation"
@implementation SimPlaylistController
@synthesize backToResults, switchSource, toField;
- (instancetype)initWithParameters:(NSDictionary *)params {
    return [super initWithNibName:nil bundle:nil];
}
- (void)loadView {
    self.view = [[TracedBrowserView alloc] initWithFrame:NSMakeRect(0, 0, 100, 100)];
    g_browserView = self.view;
}
- (SimPlaylistView *)playlistView {
    return (SimPlaylistView *)self.view;
}
@end

@implementation PlaylistCommands
+ (void)forgetPushedFocusIn:(const std::optional<simplaylist::PlaylistRef> &)ref {
    note("forget the pushed focus");
}
@end
#pragma clang diagnostic pop

// Reads as shown, for the conditions that ask, without ever being on screen.
@interface TracedWindow : NSWindow
@property (nonatomic, weak) JLSearchController *element;
@end
@implementation TracedWindow
- (BOOL)isVisible {
    return YES;
}
- (BOOL)makeFirstResponder:(NSResponder *)responder {
    const char *who = nullptr;
    if (_element && responder == _element.resultsView.rowsView) who = "the rows";
    if (g_browserView && responder == g_browserView) who = "the Browser";
    if (who) note(std::string("focus: ") + who);
    return [super makeFirstResponder:responder];
}
@end

namespace {

struct Element {
    TracedWindow *window = nil;
    JLSearchController *controller = nil;
    id pageObserver = nil;

    ~Element() {
        if (pageObserver) [NSNotificationCenter.defaultCenter removeObserver:pageObserver];
        window.element = nil;
        window.contentView = [[NSView alloc] init];
    }
    TracedBar *bar() const { return (TracedBar *)controller.searchBar; }
    TracedResults *results() const { return (TracedResults *)controller.resultsView; }
    TracedStrip *strip() const { return (TracedStrip *)controller.strip; }
};

// Every block on the main queue, and those they put there.
void settleMain() {
    for (int hop = 0; hop < 5; hop++) {
        __block BOOL done = NO;
        dispatch_async(dispatch_get_main_queue(), ^{ done = YES; });
        while (!done) {
            [NSRunLoop.currentRunLoop runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:1]];
        }
    }
}

void advance(int64_t ms) {
    act("+" + std::to_string(ms) + " ms");
    const int64_t until = g_now + ms;
    while (true) {
        size_t next = SIZE_MAX;
        for (size_t i = 0; i < g_timers.size(); i++) {
            if (g_timers[i].at <= until && (next == SIZE_MAX || g_timers[i].at < g_timers[next].at)) next = i;
        }
        if (next == SIZE_MAX) break;
        const Timer timer = g_timers[next];
        g_timers.erase(g_timers.begin() + (long)next);
        g_now = timer.at;
        timer.block();
        settleMain();
    }
    g_now = until;
}

std::shared_ptr<HostSession::Impl> session() { return simplaylist::search::g_session.lock(); }

void type(const Element &element, const char *text) {
    act(std::string("type \"") + text + "\"");
    TracedBar *bar = element.bar();
    bar.text = @(text);
    bar.onTextChanged(bar.text);
    settleMain();
}

void deliver(int times = 1) {
    act("results come" + (times > 1 ? " " + std::to_string(times) + " times in one turn" : std::string()));
    g_world.delivered = true;
    for (int i = 0; i < times; i++) session()->changed();
    settleMain();
}

const char *outcomeName(ShowOutcome outcome) {
    static const char *const names[] = {"Shown", "Held",   "NoMatches", "Failed", "Refused",
                                        "Nothing", "Played", "Queued",    "NoPanel"};
    return names[(int)outcome];
}

void finish(ShowOutcome outcome, const char *message = "") {
    const std::shared_ptr<HostSession::Impl> now = session();
    const auto done = std::exchange(now->done, nullptr);
    if (!done) {
        act("nothing runs");
        return;
    }
    if (std::exchange(now->settling, false) && outcome == ShowOutcome::Shown && !now->mayWrite()) {
        outcome = ShowOutcome::Nothing;
    }
    if (outcome == ShowOutcome::Shown) now->holds = g_world.holdsShow = true;
    act(std::string("ends: ") + outcomeName(outcome));
    done(outcome, message);
    settleMain();
}

void finishNavigation(ShowOutcome outcome, std::optional<size_t> place, const char *message = "") {
    const std::shared_ptr<HostSession::Impl> now = session();
    const auto done = std::exchange(now->navigated, nullptr);
    if (!done) {
        act("no navigation runs");
        return;
    }
    if (outcome == ShowOutcome::Shown) now->holds = g_world.holdsShow = true;
    act(std::string("navigation ends: ") + outcomeName(outcome) + (now->mayWrite() ? "" : ", not wanted any more"));
    done(outcome, place, message);
    settleMain();
}

void pressReturn(const Element &element) {
    act("Return in the field");
    element.bar().onReturn();
    settleMain();
}

void step(const Element &element, NSInteger delta) {
    act(delta > 0 ? "Down in the field" : "Up in the field");
    const BOOL taken = element.bar().onStep(delta, SourceKey());
    if (!taken) note("(the key is AppKit's)");
    settleMain();
}

void clickRow(const Element &element, NSInteger index) {
    act("select row " + std::to_string(index));
    [element.window makeFirstResponder:element.results().rowsView];
    element.results().selectedIndex = index;
    element.results().onSelect(index);
    settleMain();
}

void verb(const Element &element, JLSearchResultVerb kind, NSInteger index) {
    act("verb " + std::to_string((long)kind) + " on row " + std::to_string(index));
    element.results().onVerb(kind, index);
    settleMain();
}

void browsingChanges(bool on) {
    act(on ? "Browsing goes on" : "Browsing goes off");
    g_world.browsing = on;
    [NSNotificationCenter.defaultCenter postNotificationName:SimPlaylistBrowsingChangedNotification object:nil];
    settleMain();
}

void settingsChange() {
    [NSNotificationCenter.defaultCenter postNotificationName:SimPlaylistSettingsChangedNotification object:nil];
    settleMain();
}

void navigate(const Element &element, const char *label, bool fromBrowser, const char *provider = "") {
    act(std::string("go to ") + label + (fromBrowser ? ", from the Browser" : ", from another panel"));
    BrowserLinks::Navigation navigation;
    navigation.kind = BrowserLinks::LinkKind::Album;
    navigation.target = {"key", label};
    navigation.location = "file:///Music/one.flac";
    navigation.provider = provider;
    navigation.fromBrowserPanel = fromBrowser;
    [element.controller navigateTo:navigation];
    settleMain();
}

void run(const char *name, World world, void (^body)(const Element &element)) {
    @autoreleasepool {
        g_context = name;
        note(std::string("== ") + name);
        g_world = world;
        g_timers.clear();
        Element element;
        act("open");
        element.controller = [[JLSearchController alloc] initWithParameters:@{}];
        element.window = [[TracedWindow alloc] initWithContentRect:NSMakeRect(0, 0, 480, 360)
                                                         styleMask:NSWindowStyleMaskBorderless
                                                           backing:NSBackingStoreBuffered
                                                             defer:NO];
        element.window.releasedWhenClosed = NO;
        element.window.contentView = element.controller.view;
        element.window.element = element.controller;
        element.pageObserver = [NSNotificationCenter.defaultCenter addObserverForName:@(kJLSearchPageRequest)
                                                                               object:nil
                                                                                queue:nil
                                                                           usingBlock:^(NSNotification *) {
            note("ask the shell for the page");
        }];
        settleMain();
        act("focus the field");
        [element.controller focusField];
        settleMain();
        body(element);
        settleMain();
        act("done");
    }
    settleMain();
    CHECK(session() == nullptr, "the session closes with the element");
    g_browserView = nil;
}

World instantWorld() {
    World world;
    world.mode = SearchMode::Instant;
    return world;
}

}  // namespace

int main() {
    @autoreleasepool {
        [NSApplication sharedApplication];

        run("Preview: type, results, Return, Back", World(), ^(const Element &element) {
            type(element, "ab");
            deliver(3);
            pressReturn(element);
            finish(ShowOutcome::Shown);
            CHECK(element.window.firstResponder == g_browserView, "the Browser has the focus");
            act("Back");
            element.controller.browserController.backToResults();
            settleMain();
            CHECK(element.controller.resultsCover, "the results cover again");
            type(element, "abc");
            type(element, "");
        });

        run("Preview: a row's Show and Back to the row", World(), ^(const Element &element) {
            type(element, "ab");
            deliver();
            step(element, 1);
            step(element, 1);
            clickRow(element, 2);
            g_world.verbAction = SearchRowVerbs::Action::ShowTracks;
            verb(element, JLSearchResultVerbShow, 2);
            finish(ShowOutcome::Shown);
            act("Back");
            element.controller.browserController.backToResults();
            settleMain();
            CHECK(element.window.firstResponder == element.results().rowsView, "the row has the focus");
            act("Up on the first row");
            element.results().onMoveToField();
            settleMain();
        });

        run("Preview: the focus leaves the element", World(), ^(const Element &element) {
            type(element, "ab");
            deliver();
            act("the focus goes to the Browser");
            [element.window makeFirstResponder:g_browserView];
            settleMain();
            CHECK(!element.controller.resultsCover, "the results hide");
            act("focus the field");
            [element.controller focusField];
            settleMain();
        });

        run("Preview: the results go while a row has the focus", World(), ^(const Element &element) {
            type(element, "ab");
            deliver();
            clickRow(element, 1);
            act("the results go");
            g_world.delivered = false;
            session()->changed();
            settleMain();
            CHECK(element.bar().hasFocus, "the field has the focus");
        });

        run("Preview: verbs that play, queue and fail", World(), ^(const Element &element) {
            type(element, "ab");
            deliver();
            clickRow(element, 1);
            verb(element, JLSearchResultVerbReturn, 1);
            finish(ShowOutcome::Played);
            g_world.verbAction = SearchRowVerbs::Action::Queue;
            verb(element, JLSearchResultVerbQueue, 2);
            finish(ShowOutcome::Queued, "1 track skipped");
            verb(element, JLSearchResultVerbQueue, 0);
            verb(element, JLSearchResultVerbQueue, 1);
            finish(ShowOutcome::Refused);
            verb(element, JLSearchResultVerbReturn, 7);  // Show all of the second source
            finish(ShowOutcome::NoMatches, "No matches in Radio Hub");
        });

        run("Preview: an edit during a Show, and a space", World(), ^(const Element &element) {
            type(element, "ab");
            deliver();
            pressReturn(element);
            advance(150);
            type(element, "ab ");
            finish(ShowOutcome::Shown);
            CHECK(element.bar().hasFocus, "the field keeps the focus");
            pressReturn(element);
            type(element, "abc");
            finish(ShowOutcome::Shown);
            pressReturn(element);
            finish(ShowOutcome::Refused);
        });

        World off;
        off.browsing = false;
        run("Browsing off: the prompt and its replay", off, ^(const Element &element) {
            type(element, "ab");
            deliver();
            pressReturn(element);
            act("Not Now");
            element.strip().onAction(kNotNowTag);
            pressReturn(element);
            act("Turn On Browsing");
            element.strip().onAction(kTurnOnTag);
            browsingChanges(true);
            finish(ShowOutcome::Shown);
            browsingChanges(false);
            act("focus the field");
            [element.controller focusField];
            type(element, "abc");
            deliver();
            clickRow(element, 1);
            verb(element, JLSearchResultVerbReturn, 1);
            act("Turn On Browsing");
            element.strip().onAction(kTurnOnTag);
            browsingChanges(true);
            finish(ShowOutcome::Played);
        });

        run("The sources: keys, clicks and the Browser's arrows", World(), ^(const Element &element) {
            type(element, "ab");
            deliver();
            step(element, 1);
            step(element, -1);
            act("Right in the field");
            element.bar().onSourceKey(1);
            act("Right in the field");
            element.bar().onSourceKey(1);
            settleMain();
            act("click the first source's line");
            element.strip().onLineClick(0);
            settleMain();
            act("click the second source's header");
            element.results().onMarkSource(1);
            settleMain();
            pressReturn(element);
            finish(ShowOutcome::Shown);
            act("Left in the Browser");
            element.controller.browserController.switchSource(-1);
            settleMain();
            finish(ShowOutcome::Shown);
            act("Left in the Browser");
            element.controller.browserController.switchSource(-1);
            settleMain();
            act("Right in another Browser panel");
            [element.controller showSourceFromBrowser:1];
            settleMain();
            finish(ShowOutcome::Shown);
            act("Up in the Browser");
            element.controller.browserController.toField();
            settleMain();
        });

        run("Instant: a settle", instantWorld(), ^(const Element &element) {
            type(element, "a");
            deliver();
            type(element, "ab");
            advance(200);
            type(element, "abc");
            advance(300);
            deliver();
            finish(ShowOutcome::Shown);
            CHECK(element.bar().hasFocus, "the field keeps the focus");
            CHECK(!element.controller.resultsCover, "the results don't cover");
        });

        run("Instant: results before the pause, Down waits", instantWorld(), ^(const Element &element) {
            g_world.sources = {"Library"};
            type(element, "ab");
            deliver();
            step(element, 1);
            finish(ShowOutcome::Shown);
            CHECK(element.window.firstResponder == g_browserView, "the Browser has the focus");
        });

        run("Instant: Return takes a running settle over", instantWorld(), ^(const Element &element) {
            type(element, "ab");
            advance(300);
            deliver();
            pressReturn(element);
            finish(ShowOutcome::Shown);
        });

        run("Instant: over the ceiling", instantWorld(), ^(const Element &element) {
            g_world.hits = InstantHits::Over;
            type(element, "ab");
            deliver();
            CHECK(!element.controller.resultsCover, "not while typing");
            advance(300);
            CHECK(element.controller.resultsCover, "after the pause");
            type(element, "abc");
            g_world.hits = InstantHits::Under;
            deliver();
            advance(300);
            finish(ShowOutcome::Shown);
        });

        run("Instant: Tab, and Down past the last source", instantWorld(), ^(const Element &element) {
            type(element, "ab");
            advance(300);
            deliver();
            finish(ShowOutcome::Shown);
            step(element, 1);
            step(element, 1);
            act("focus the field");
            [element.controller focusField];
            settleMain();
            act("Tab in the field");
            element.bar().onTab();
            settleMain();
        });

        run("Instant: the user acts in the Browser", instantWorld(), ^(const Element &element) {
            type(element, "ab");
            advance(300);
            deliver();
            act("the focus goes to the Browser");
            [element.window makeFirstResponder:g_browserView];
            settleMain();
            finish(ShowOutcome::Shown);
            act("focus the field");
            [element.controller focusField];
            settleMain();
            type(element, "abc");
            act("a key in the Browser");
            [element.window makeFirstResponder:g_browserView];
            [element.controller inputSeen:[NSEvent keyEventWithType:NSEventTypeKeyDown
                                                           location:NSZeroPoint
                                                      modifierFlags:0
                                                          timestamp:0
                                                       windowNumber:element.window.windowNumber
                                                            context:nil
                                                         characters:@"x"
                                        charactersIgnoringModifiers:@"x"
                                                          isARepeat:NO
                                                            keyCode:7]];
            settleMain();
            advance(300);
        });

        run("Instant: an input method composes", instantWorld(), ^(const Element &element) {
            type(element, "ab");
            NSTextView *editor = (NSTextView *)element.bar().field.currentEditor;
            editor.selectedRange = NSMakeRange(editor.string.length, 0);
            act("marked text");
            [editor setMarkedText:@"c" selectedRange:NSMakeRange(1, 0) replacementRange:NSMakeRange(NSNotFound, 0)];
            settleMain();
            advance(300);
            act("the commit");
            [editor insertText:@"c" replacementRange:NSMakeRange(NSNotFound, 0)];
            settleMain();
            advance(300);
        });

        run("The mode and the split change", World(), ^(const Element &element) {
            type(element, "ab");
            deliver();
            clickRow(element, 1);
            g_world.verbAction = SearchRowVerbs::Action::ShowTracks;
            verb(element, JLSearchResultVerbShow, 1);
            finish(ShowOutcome::Shown);
            act("Back");
            element.controller.browserController.backToResults();
            settleMain();
            act("the menu: split");
            element.strip().onMenuItem((NSInteger)SearchStripCommand::SplitLocal);
            settingsChange();
            CHECK(element.bar().hasFocus, "the field has the focus");
            deliver();
            act("the menu: Instant");
            element.strip().onMenuItem((NSInteger)SearchStripCommand::Instant);
            settingsChange();
            advance(300);
            finish(ShowOutcome::Shown);
            act("the menu: Preview");
            element.strip().onMenuItem((NSInteger)SearchStripCommand::Preview);
            settingsChange();
            act("the menu: Preferences");
            element.strip().onMenuItem((NSInteger)SearchStripCommand::Preferences);
        });

        run("Navigation: from the Browser, from elsewhere, dropped", World(), ^(const Element &element) {
            type(element, "ab");
            deliver();
            navigate(element, "First Album", true);
            finishNavigation(ShowOutcome::Shown, 2);
            navigate(element, "Second Album", false);
            advance(150);
            finishNavigation(ShowOutcome::Shown, std::nullopt);
            navigate(element, "Third Album", false);
            navigate(element, "Fourth Album", false);
            act("a click somewhere");
            [element.controller inputSeen:[NSEvent mouseEventWithType:NSEventTypeLeftMouseDown
                                                             location:NSMakePoint(5, 5)
                                                        modifierFlags:0
                                                            timestamp:0
                                                         windowNumber:element.window.windowNumber
                                                              context:nil
                                                          eventNumber:0
                                                           clickCount:1
                                                             pressure:1]];
            settleMain();
            finishNavigation(ShowOutcome::Shown, 0);
            navigate(element, "Fifth Album", false);
            finishNavigation(ShowOutcome::NoPanel, std::nullopt);
            CHECK(!element.controller.pageUnanswered, "the element is seen, so its page answered");
            navigate(element, "A Radio", false, "11111111-2222-3333-4444-555555555555");
            finishNavigation(ShowOutcome::Failed, std::nullopt, "Radio Hub is offline");
            navigate(element, "Sixth Album", false);
            finishNavigation(ShowOutcome::Nothing, std::nullopt);
        });

        World none;
        none.browserItems = 0;
        run("An empty Browser: Tab and Escape", none, ^(const Element &element) {
            act("Escape in the empty field");
            element.bar().onEscapeWhenEmpty();
            settleMain();
            act("focus the field");
            [element.controller focusField];
            settleMain();
            act("Tab in the field");
            if (!element.bar().onTab()) note("(the key is AppKit's)");
            settleMain();
            pressReturn(element);
        });

        fixture::checkLines("search-order.txt", g_trace);
    }
    TEST_MAIN_END();
}
