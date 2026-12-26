//
//  StatusHostTests.mm
//  foo_simplaylist_mac
//
//  The status line host (Integration/StatusHost.h) with real queues, against made-up providers and panels: what the first
//  draw starts, what a provider's line and items become, one read an interval however many changes come, where the pill
//  goes, the popover, and the quit. The host is one a process, so each case runs in a process of its own.
//
// TEST_CFLAGS: -I@PROJECT@/Tests/FakeSdkHost
// TEST_DEPS: src/Core/SimPlaylistNotifications.mm src/Integration/HostServices.mm src/Integration/SdkPlaylistHost.mm src/Integration/StatusHost.mm ../../core/simplaylist/fb2k/OpenPanels.cpp
// TEST_DEPS: ../../core/simplaylist/fb2k/SDKGuard.cpp ../../core/simplaylist/fb2k/SdkPlaylists.cpp ../../core/simplaylist/fb2k/StatusProvidersSdk.cpp ../../core/simplaylist/fb2k/TitleFormatHelper.cpp ../../core/simplaylist/fb2k/TrackImport.cpp
// TEST_FRAMEWORKS: AppKit

#import "../src/Core/SimPlaylistNotifications.h"
#include "../src/Core/ShutdownGate.h"
#include "../src/Integration/SdkPlaylistHost.h"
#include "../src/Integration/PlayRouterService.h"
#import "../src/Integration/PlaylistCallbacks.h"
#import "../src/Integration/StatusHost.h"
#import "../src/UI/SimPlaylistController+Status.h"
#import "../src/UI/SimPlaylistStatusPill.h"
#include "../../../shared/jl_status_api.h"
#include "HostFakes.h"

#include <thread>

using namespace simplaylist;
using namespace host_fakes;

namespace {

std::vector<std::string> g_log;  // what the panels and the pills were told, in order
void expect(const std::vector<std::string> &want, const char *what) {
    CHECK(g_log == want, what);
    if (g_log != want) for (const std::string &line : g_log) printf("  %s\n", line.c_str());
    g_log.clear();
}

// --- Providers ---

struct Provider : jl_status_provider {
    std::string line;             // empty: nothing to show
    std::string detail = "Demo Album";
    uint32_t icon = 8, state = 1, done = 3, total = 12;
    int items = 1;
    enum { Fine, ThrowsCpp, ThrowsObjC, ThrowsAbort } mood = Fine;
    int lineReads = 0, itemReads = 0, registered = 0, unregistered = 0, late = 0;
    jl_status_callback *callback = nullptr;

    void act() {
        if (hostIsShuttingDown() || g_stopped) late++;
        CHECK([NSThread isMainThread], "a provider is asked on main");
        if (mood == ThrowsCpp) throw std::runtime_error("no line today");
        if (mood == ThrowsObjC) @throw [NSException exceptionWithName:@"X" reason:@"an Objective-C one" userInfo:nil];
        if (mood == ThrowsAbort) throw exception_aborted();
    }
    bool status_line(jl_status_line &out) override {
        lineReads++;
        act();
        out.text = line.c_str();
        out.icon = (jl_icon_id)icon;
        out.state = (jl_status_state)state;
        out.done = done;
        out.total = total;
        return !line.empty();
    }
    void status_items(pfc::list_t<jl_status_item> &out) override {
        itemReads++;
        act();
        out.remove_all();
        for (int i = 0; i < items; i++) {
            jl_status_item item;
            item.id = (uint64_t)i + 1;
            item.title = "Row\n one";
            item.detail = detail.c_str();
            item.state = (jl_status_state)state;
            item.done = done;
            item.total = total;
            item.started_ms = 1000;
            item.ended_ms = 61000;
            out.add_item(item);
        }
    }
    void register_status_callback(jl_status_callback *cb) override { registered++, callback = cb; }
    void unregister_status_callback(jl_status_callback *cb) override {
        if (cb == callback) unregistered++;
    }
    inline static bool g_stopped = false;
};
std::shared_ptr<Provider> addProvider(const std::string &line = "") {
    auto made = std::make_shared<Provider>();
    made->line = line;
    fake_host::services<jl_status_provider>.push_back(std::shared_ptr<jl_status_provider>(made));
    return made;
}

NSMutableArray<SimPlaylistController *> *g_panels = [NSMutableArray array];

}  // namespace

// --- The panels and their pills ---

#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wincomplete-implementation"
#pragma clang diagnostic ignored "-Wprotocol"
#pragma clang diagnostic ignored "-Wobjc-protocol-property-synthesis"
#pragma clang diagnostic ignored "-Wobjc-designated-initializers"
@implementation SimPlaylistController
@end
#pragma clang diagnostic pop

// The host sends it messages alone, so it needn't be a view.
@interface FakePill : NSObject
@property (nonatomic) BOOL open;
@property (nonatomic, weak) SimPlaylistController *panel;
@property (nonatomic, copy) NSString *name;
@end
@implementation FakePill
- (void)closePopover {
    if (!self.open) return;
    self.open = NO;
    g_log.push_back(std::string(self.name.UTF8String) + " popover closed");
    simplaylistStatusPillDidClose(self.panel);
}
- (void)hidePill {
    [self closePopover];
    g_log.push_back(std::string(self.name.UTF8String) + " hidden");
}
- (void)setPopoverItems:(const std::vector<simplaylist::status::Item> &)items {
    std::string line = std::string(self.name.UTF8String) + " items";
    for (const auto &item : items) {
        line += " [" + std::to_string(item.id) + "|" + item.title + "|" + item.detail + "|" + std::to_string((int)item.state) + "|" +
                std::to_string(item.done) + "/" + std::to_string(item.total) + "|" + std::to_string(item.startedMs) + "-" +
                std::to_string(item.endedMs) + "]";
    }
    g_log.push_back(line);
}
@end

@interface FakePanel : SimPlaylistController {
@public
    simplaylist::status::PanelFacts facts;
}
@property (nonatomic, strong) FakePill *pill;
@property (nonatomic, copy) NSString *name;
@property (nonatomic) simplaylist::PlaylistRef shows;
@end
@implementation FakePanel
- (simplaylist::status::PanelId)statusDrawOrder { return facts.drawOrder; }
- (simplaylist::status::PanelFacts)statusFactsWithActive:(const std::optional<simplaylist::PlaylistRef> &)active {
    simplaylist::status::PanelFacts now = facts;
    now.showsActive = active == self.shows;
    return now;
}
- (void)statusShowLine:(const simplaylist::status::Line &)line stale:(BOOL)stale {
    if (!self.pill) {
        self.pill = [[FakePill alloc] init];
        self.pill.panel = self;
        self.pill.name = self.name;
    }
    g_log.push_back(std::string(self.name.UTF8String) + " shows " + line.text + "|" + std::to_string(line.done) + "/" +
                    std::to_string(line.total) + "|" + std::to_string((int)line.icon) + "|" + std::to_string((int)line.state) +
                    (stale ? " stale" : ""));
}
- (void)statusHidePill {
    if (self.pill) [self.pill hidePill];
}
- (SimPlaylistStatusPill *)statusPillView { return (id)self.pill; }
@end

OpenPanels &simplaylist::openPanels() {
    static auto *const none = new OpenPanels([] { return std::optional<PlaylistRef>(); });
    return *none;
}
NSArray<SimPlaylistController *> *SimPlaylistCallbackManager_controllers() { return [g_panels copy]; }
SimPlaylistCallbackManager &SimPlaylistCallbackManager::instance() {
    static auto *manager = new SimPlaylistCallbackManager();
    return *manager;
}
bool SimPlaylistCallbackManager::changesPending() const { return false; }
namespace simplaylist {
bool browsingOn() { return false; }
PlaylistRole playlistRoleOfIndex(size_t) { return PlaylistRole::None; }
bool playFromBrowserAt(size_t, size_t) { return false; }
bool queueTracksAt(size_t, const std::vector<size_t> &) { return false; }
bool showTracksAt(size_t, const std::vector<size_t> &) { return false; }
}  // namespace simplaylist

namespace {

uint64_t g_lastDrawn = 0;

// Two playlists; the first is active.
void addPlaylists() {
    for (uint32_t i = 1; i <= 2; i++) {
        fake_host::Playlist list;
        list.guid = GUID{i, 7, 7, {1, 2, 3, 4, 5, 6, 7, 8}};
        fake_host::state().playlists.push_back(list);
    }
    fake_host::state().active = 0;
}
PlaylistRef refOf(size_t index) { return PlaylistRef::fromGuid(fake_host::state().playlists.at(index).guid); }

FakePanel *addPanel(NSString *name, size_t playlist, bool drawn = true) {
    FakePanel *panel = [FakePanel alloc];
    panel.name = name;
    panel.shows = refOf(playlist);
    panel->facts.visible = true;
    if (drawn) panel->facts.drawOrder = ++g_lastDrawn;
    [g_panels addObject:panel];
    return panel;
}
// The panel's first draw, with its hop (SimPlaylistController+Status.mm).
void firstDraw(FakePanel *panel) {
    if (simplaylistStatusWantsFirstDraw()) simplaylistStatusPanelDrew(panel);
}
void openPopover(FakePanel *panel) {
    panel.pill.open = YES;
    simplaylistStatusPillWillOpen(panel);
}
// Past the interval, so that the next change is read at once.
void quietInterval() { settle(0.35); }

const std::string kRow = "[1|Row one|Demo Album|1|3/12|1000-61000]";

// --- The cases ---

void noProviders() {
    addPlaylists();
    CHECK(simplaylistStatusWantsFirstDraw(), "the first draw asks for a hop");
    CHECK(!simplaylistStatusWantsFirstDraw(), "and no other while that one is out");
    simplaylistStatusPanelDrew(nil);
    CHECK(simplaylistStatusWantsFirstDraw(), "a hop with no registered panel drawn gives the turn on");
    FakePanel *waiting = addPanel(@"A", 0, false);
    simplaylistStatusPanelDrew(waiting);
    CHECK(simplaylistStatusWantsFirstDraw(), "as does one for a panel not drawn yet");
    waiting->facts.drawOrder = ++g_lastDrawn;
    simplaylistStatusPanelDrew(waiting);
    CHECK(!simplaylistStatusWantsFirstDraw(), "with no provider there is nothing more to ask");
    simplaylistStatusQueuePanelsChanged();
    simplaylistStatusPanelsChanged();
    simplaylistStatusPillWillOpen(waiting);
    simplaylistStatusPillDidClose(waiting);
    simplaylistStatusPillPanelGone(waiting);
    // Found once: a provider that comes later isn't asked.
    const auto late = addProvider("Late");
    simplaylistStatusPanelDrew(waiting);
    settle();
    CHECK_EQ(late->lineReads + late->registered, 0, "nothing looks again");
    expect({}, "and no panel hears of it");
    CHECK_EQ(saidLines(), 0, "nothing on the console");
    simplaylistStopStatusForQuit();
    CHECK(!simplaylistStatusWantsFirstDraw(), "nor after the quit");
}

void lines() {
    addPlaylists();
    const auto quiet = addProvider(), loud = addProvider("Placing\t 3/12 "), last = addProvider("Other");
    FakePanel *a = addPanel(@"A", 0);
    firstDraw(a);
    CHECK_EQ(said("[SimPlaylist] 3 status provider(s) registered"), 1, "the console says how many");
    CHECK(quiet->registered == 1 && loud->registered == 1 && last->registered == 1, "each has the callback");
    CHECK(quiet->callback == last->callback, "the same one");
    expect({"A shows Placing 3/12|3/12|8|1"}, "the first that has a line, tidied");
    CHECK_EQ(last->lineReads, 0, "none after it is asked");
    CHECK(simplaylistStatusWantsFirstDraw(), "each later panel's draw is heard now");
    CHECK_EQ(loud->itemReads, 0, "no popover, no items");

    // A flood from other threads: one hop, and with the interval still running one read at its end.
    const int before = loud->lineReads;
    loud->line = "Tagging";
    loud->icon = 99;
    loud->state = 77;
    std::vector<std::thread> threads;
    for (int t = 0; t < 4; t++) threads.emplace_back([&] { for (int i = 0; i < 200; i++) loud->callback->on_status_changed(); });
    for (std::thread &t : threads) t.join();
    CHECK_EQ(loud->lineReads, before, "nothing is read on their threads");
    CHECK(waitFor([&] { return loud->lineReads > before; }), "it is read");
    settle(0.4);
    CHECK_EQ(loud->lineReads, before + 1, "once for them all");
    expect({"A shows Tagging|3/12|0|1"}, "an icon and a state from a later version: no icon, and running");

    quietInterval();
    loud->callback->on_status_changed();
    settle();
    CHECK_EQ(loud->lineReads, before + 2, "after a quiet interval at once");
    expect({}, "the same line again draws nothing");

    // A throw counts as no line.
    quietInterval();
    loud->mood = Provider::ThrowsCpp;
    quiet->mood = Provider::ThrowsObjC;
    loud->callback->on_status_changed();
    settle();
    expect({"A shows Other|3/12|8|1"}, "the next one's");
    CHECK_EQ(said("[SimPlaylist] Status provider status_line failed: no line today"), 1, "the console says why");
    CHECK_EQ(said("[SimPlaylist] Status provider status_line failed: an Objective-C one"), 1, "of both kinds");
    quietInterval();
    loud->mood = Provider::ThrowsAbort;
    quiet->mood = Provider::Fine;
    last->line = "";
    loud->callback->on_status_changed();
    settle();
    expect({"A hidden"}, "with none left the pill goes");
    quietInterval();
    loud->mood = Provider::Fine;
    loud->line = " ";
    loud->icon = 0;
    loud->done = loud->total = 0;
    loud->callback->on_status_changed();
    settle();
    expect({}, "a line with nothing to show is none");
}

void panels() {
    addPlaylists();
    const auto provider = addProvider("Busy");
    FakePanel *a = addPanel(@"A", 1), *b = addPanel(@"B", 0, false);
    @autoreleasepool {  // as each of main's turns has
        firstDraw(a);
        expect({"A shows Busy|3/12|8|1"}, "the only panel drawn");
        b->facts.drawOrder = ++g_lastDrawn;
        const int before = provider->lineReads;
        firstDraw(b);
        expect({"A hidden", "B shows Busy|3/12|8|1"}, "the one that shows the active playlist, at once with the last line");
        CHECK(waitFor([&] { return provider->lineReads == before + 1; }), "and the line is read again");
        expect({}, "which changes nothing");
        firstDraw([FakePanel alloc]);
        expect({}, "a panel the registry doesn't have changes nothing");

        fake_host::state().active = 1;
        simplaylistStatusQueuePanelsChanged();
        expect({}, "a queued change waits a hop");
        settle();
        expect({"B hidden", "A shows Busy|3/12|8|1"}, "it follows the active playlist");
        a->facts.chromeNone = true;
        [NSNotificationCenter.defaultCenter postNotificationName:SimPlaylistViewRevealedNotification object:nil];
        settle();
        expect({"A hidden", "B shows Busy|3/12|8|1"}, "a view shown again asks for the rule too");

        // The pill's panel leaves its window: the pill hides now, the rule applies a hop later.
        b->facts.visible = false;
        a->facts.chromeNone = false;
        simplaylistStatusPillPanelGone(a);
        expect({}, "another panel's going changes nothing");
        simplaylistStatusPillPanelGone(b);
        expect({"B hidden"}, "it hides in the call");
        settle();
        expect({"A shows Busy|3/12|8|1"}, "and comes up on the panel that is left");
    }

    // A panel let go of, with its pill.
    __weak FakePanel *gone = a;
    @autoreleasepool {
        [g_panels removeObject:a];
        a = nil;
    }
    CHECK(!gone, "the host doesn't hold it");
    b->facts.visible = true;
    simplaylistStatusPanelsChanged();
    expect({"B shows Busy|3/12|8|1"}, "the next gets the pill");
    [g_panels removeObject:b];
    simplaylistStatusPanelsChanged();
    expect({"B hidden"}, "one that left the registry loses it");
}

void popover() {
    addPlaylists();
    const auto first = addProvider(), second = addProvider("Busy");
    FakePanel *a = addPanel(@"A", 0), *b = addPanel(@"B", 1);
    firstDraw(a);
    expect({"A shows Busy|3/12|8|1"}, "the line");
    simplaylistStatusPillWillOpen(b);
    expect({}, "a panel without the pill opens nothing");
    openPopover(a);
    expect({"A items " + kRow}, "its provider's items, tidied");

    // It stays on its panel and with its provider while it is open.
    fake_host::state().active = 1;
    simplaylistStatusPanelsChanged();
    expect({}, "it doesn't move");
    settle(0.4);
    expect({"A items " + kRow}, "each read reads the items");
    first->line = "First";
    first->callback->on_status_changed();
    quietInterval();  // the read above was less than an interval ago
    expect({"A shows Busy|3/12|8|1 stale", "A items " + kRow}, "another provider's line doesn't replace it, but it is old");
    CHECK_EQ(first->itemReads, 0, "nor do its items");
    quietInterval();
    first->line = "";
    second->line = "Busier";
    second->mood = Provider::Fine;
    second->items = 0;
    second->callback->on_status_changed();
    settle();
    expect({"A shows Busier|3/12|8|1", "A items"}, "its own does");
    quietInterval();
    second->mood = Provider::ThrowsCpp;
    second->callback->on_status_changed();
    settle();
    expect({"A shows Busier|3/12|8|1 stale", "A items"}, "a throw is an old line, and no items");
    CHECK_EQ(said("[SimPlaylist] Status provider status_items failed: no line today"), 1, "said once");
    second->mood = Provider::Fine;
    second->items = 1;

    // Closed by the user: the rule applies again, and the line is read again.
    [a.pill closePopover];
    expect({"A popover closed", "A hidden", "B shows Busier|3/12|8|1 stale"}, "it moves with the old line");
    settle(0.4);
    expect({"B shows Busier|3/12|8|1"}, "and is read again");

    // Closed because its panel can't have it.
    openPopover(b);
    expect({"B items " + kRow}, "open on the other panel");
    b->facts.visible = false;
    quietInterval();
    simplaylistStatusPanelsChanged();
    expect({"B popover closed", "B hidden", "A shows Busier|3/12|8|1"}, "the popover closes and the pill moves");

    openPopover(a);
    g_log.clear();
    a->facts.visible = false;
    simplaylistStatusPillPanelGone(a);
    expect({"A popover closed", "A hidden"}, "the panel went with it open");
    b->facts.visible = true;
    settle();
    expect({"B shows Busier|3/12|8|1"}, "the other has it a hop later");
}

void quits() {
    addPlaylists();
    const auto provider = addProvider("Busy");
    FakePanel *a = addPanel(@"A", 0);
    firstDraw(a);
    openPopover(a);
    g_log.clear();
    jl_status_callback *callback = provider->callback;
    provider->callback->on_status_changed();
    settle(0.02);  // its hop has run: a read waits for the interval's end
    provider->callback->on_status_changed();
    simplaylistStatusQueuePanelsChanged();
    const int before = provider->lineReads;
    simplaylistStopStatusForQuit();
    Provider::g_stopped = true;
    expect({"A popover closed"}, "the popover closes");
    CHECK_EQ(provider->unregistered, 1, "the callback is taken back");
    CHECK_EQ(provider.use_count(), 2, "the provider is let go of: the test's and the registry's are left");
    callback->on_status_changed();
    std::thread([&] { callback->on_status_changed(); }).join();
    simplaylistStatusQueuePanelsChanged();
    simplaylistStatusPanelsChanged();
    simplaylistStatusPillPanelGone(a);
    [NSNotificationCenter.defaultCenter postNotificationName:SimPlaylistViewRevealedNotification object:nil];
    CHECK(!simplaylistStatusWantsFirstDraw(), "no draw is heard");
    settle(0.6);
    CHECK_EQ(provider->lineReads, before, "nothing is read any more");
    CHECK_EQ(provider->late, 0, "nor asked");
    expect({}, "and no panel hears of it");
    simplaylistStopStatusForQuit();
    CHECK_EQ(provider->unregistered, 1, "a second stop finds nothing");
}

void gateCloses() {
    addPlaylists();
    const auto provider = addProvider("Busy");
    FakePanel *a = addPanel(@"A", 0);
    firstDraw(a);
    const int before = provider->lineReads;
    provider->callback->on_status_changed();
    hostShutdownGate().beginShutdown();
    provider->callback->on_status_changed();
    simplaylistStatusPanelsChanged();
    settle(0.4);
    CHECK_EQ(provider->lineReads, before, "the process's gate alone stops it too");
    CHECK(!simplaylistStatusWantsFirstDraw(), "and no draw is heard");
}

}  // namespace

int main(int argc, char **argv) {
    return runCases(argc, argv, {{"no-providers", noProviders}, {"lines", lines}, {"panels", panels}, {"popover", popover},
                                 {"quit", quits}, {"gate", gateCloses}});
}
