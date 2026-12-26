//
//  HostQuitTests.mm
//  foo_simplaylist_mac
//
//  What reaches foobar2000 from a worker, with real queues and the process's own gate: the playlist host with its header
//  sorts, group detection, the layout cache with its sweep, the background builder and imports, against a foobar2000 of the
//  test's own (Tests/FakeSdkHost). First what each does while the player runs, then a quit in the order of
//  SimPlaylistCallbackManager::shutdownCallbacks with each of them in the middle of a host call: the wait is over at once,
//  nobody calls the host after it, no answer reaches a panel, and what was unsaved is on the disk. The gate closes once in a
//  process, so each case runs in a process of its own: this binary again, with the case's name. One at a time, as the test
//  runner counts this suite as one program.
//
// TEST_CFLAGS: -I@PROJECT@/Tests/FakeSdkHost
// TEST_DEPS: src/Integration/BackgroundLayoutBuilder.mm src/Integration/GroupDetectionService.mm src/Integration/HostServices.mm src/Integration/LayoutCache.mm src/Integration/SdkPlaylistHost.mm ../../core/simplaylist/fb2k/OpenPanels.cpp
// TEST_DEPS: ../../core/simplaylist/fb2k/BackgroundBuildHost.cpp ../../core/simplaylist/fb2k/LayoutDetection.cpp ../../core/simplaylist/fb2k/ProfileLayouts.cpp ../../core/simplaylist/fb2k/SDKGuard.cpp ../../core/simplaylist/fb2k/SdkPlaylists.cpp ../../core/simplaylist/fb2k/TitleFormatHelper.cpp ../../core/simplaylist/fb2k/TrackImport.cpp
// TEST_FRAMEWORKS: AppKit

#import "../src/Core/AlbumArtCache.h"
#import "../src/Core/ImportURLString.h"
#import "../src/Integration/PlaylistCallbacks.h"
#import "../src/UI/SimPlaylistController.h"
#include "../src/Core/BackgroundBuildClock.h"
#include "../src/Core/ShutdownGate.h"
#include "../src/Integration/BackgroundLayoutBuilder.h"
#include "../src/Integration/GroupDetectionService.h"
#include "../src/Integration/LayoutCache.h"
#include "../src/Integration/PlayRouterService.h"
#include "../src/Integration/SdkPlaylistHost.h"
#include "Services.h"
#include "fb2k/SdkServices.h"
#include "simplaylist/PlaylistDelta.h"
#include "simplaylist/SchemaRunner.h"
#include "simplaylist/tests/FixtureFile.h"
#import "TestHarness.h"

#include <chrono>
#include <condition_variable>
#include <mutex>

using namespace simplaylist;

// --- foobar2000, and what of the component isn't here ---

namespace {

std::mutex g_mutex;
std::vector<std::string> g_console;
std::function<void(const std::string &)> g_onCall;  // set while no worker is out
std::atomic<int> g_parallel{0}, g_multi{0}, g_sorted{0};
std::atomic<bool> g_quitDone{false};
std::atomic<int> g_late{0};      // host calls after the quit's wait
std::atomic<int> g_offMain{0};   // playlist_manager's and the config's, off main

int g_flushes = 0;               // main
std::function<void()> g_onFlush;
bool g_changesPending = false;
int g_artSweeps = 0;
GroupSpec g_panelSpec;
std::string g_root;

void say(const std::string &line) {
    std::lock_guard<std::mutex> lock(g_mutex);
    g_console.push_back(line);
}
size_t said(const std::string &part) {
    std::lock_guard<std::mutex> lock(g_mutex);
    return (size_t)std::count_if(g_console.begin(), g_console.end(), [&](const std::string &l) { return l.find(part) != std::string::npos; });
}

}  // namespace

void fake_host::called(const char *what) {
    const std::string call = what;
    if (g_quitDone) g_late++;
    if (call == "queryMultiParallel") g_parallel++;
    if (call == "queryMulti") g_multi++;
    if (call == "sort_by_format track") g_sorted++;
    const bool anyThread = call.rfind("query", 0) == 0 || call.rfind("sort_by_format", 0) == 0 || call == "format_title";
    if (!anyThread && !pthread_main_np()) g_offMain++;
    if (g_onCall) g_onCall(call);
}
void fake_host::console(const std::string &line) { say(line); }

namespace {
struct Console final : jl::Log {
    void line(std::string_view text) override { say(std::string(text)); }
};
}  // namespace
JL_BEGIN
namespace fb2kx {
std::shared_ptr<Log> makeConsoleLog(const char *) { return std::make_shared<Console>(); }
std::shared_ptr<SettingsStore> makeSettingsStore() { return nullptr; }
void setForeignCatch(ForeignCatch) {}
bool guarded(const char *where, const std::function<void()> &f) noexcept {
    try {
        f();
        return true;
    } catch (const std::exception &e) {
        say(std::string(where) + ": " + e.what());
    } catch (...) {
        say(where);
    }
    return false;
}
}  // namespace fb2kx
JL_END

SimPlaylistCallbackManager &SimPlaylistCallbackManager::instance() {
    static auto *manager = new SimPlaylistCallbackManager();
    return *manager;
}
void SimPlaylistCallbackManager::flushPendingNow() {
    g_flushes++;
    if (g_onFlush) g_onFlush();
}
bool SimPlaylistCallbackManager::changesPending() const { return g_changesPending; }
bool SimPlaylistCallbackManager::isWatched(const PlaylistRef &) const { return false; }

#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wincomplete-implementation"
#pragma clang diagnostic ignored "-Wprotocol"
#pragma clang diagnostic ignored "-Wobjc-protocol-property-synthesis"
#pragma clang diagnostic ignored "-Wobjc-designated-initializers"
@implementation SimPlaylistController
- (simplaylist::GroupSpec)backgroundBuildSpec { return g_panelSpec; }
- (BOOL)isIdleForBackgroundBuild { return YES; }
@end
@implementation AlbumArtCache
+ (instancetype)sharedCache { return nil; }
- (BOOL)isWaitingForArtInView { return NO; }
+ (void)sweepArtStore { g_artSweeps++; }
@end
#pragma clang diagnostic pop

OpenPanels &simplaylist::openPanels() {
    static auto *const none = new OpenPanels([] { return std::optional<PlaylistRef>(); });
    return *none;
}
NSArray<SimPlaylistController *> *SimPlaylistCallbackManager_controllers() {
    static NSArray *panels = @[[SimPlaylistController alloc]];
    return panels;
}

namespace {
bool g_browsing = false;
std::vector<std::string> g_routed;
}  // namespace
namespace simplaylist {
bool browsingOn() { return g_browsing; }
PlaylistRole playlistRoleOfIndex(size_t playlist) { return playlist == 1 ? PlaylistRole::Browser : PlaylistRole::None; }
bool playFromBrowserAt(size_t browser, size_t item) {
    g_routed.push_back("play " + std::to_string(browser) + ":" + std::to_string(item));
    return true;
}
bool queueTracksAt(size_t playlist, const std::vector<size_t> &positions) {
    g_routed.push_back("queue " + std::to_string(playlist) + " x" + std::to_string(positions.size()));
    return true;
}
bool showTracksAt(size_t playlist, const std::vector<size_t> &positions) {
    g_routed.push_back("show " + std::to_string(playlist) + " x" + std::to_string(positions.size()));
    return true;
}
}  // namespace simplaylist

namespace {

// --- The player's playlists ---

const char kHeader[] = "%album%";
const char kSort[] = "%title%";
constexpr auto kLong = std::chrono::seconds(20);

GroupSpec albums() {
    GroupSpec spec;
    spec.headerPattern = kHeader;
    return spec;
}

// Albums of ten; titles that sort backwards.
size_t addPlaylist(const std::string &name, size_t tracks) {
    auto &all = fake_host::state().playlists;
    fake_host::Playlist list;
    list.guid = GUID{(uint32_t)all.size() + 1, 7, 7, {1, 2, 3, 4, 5, 6, 7, 8}};
    list.name = name;
    for (size_t i = 0; i < tracks; i++) {
        char title[16];
        std::snprintf(title, sizeof title, "%06zu", tracks - i);
        fake_host::Track track{"file:///music/" + name + "/" + std::to_string(i) + ".flac", 0, 60, {}};
        track.texts = {{kHeader, name + " " + std::to_string(i / 10)}, {kSort, title}};
        list.items.push_back(std::make_shared<metadb_handle>(track));
    }
    list.selected.assign(tracks, false);
    all.push_back(std::move(list));
    return all.size() - 1;
}
PlaylistRef refOf(size_t playlist) { return PlaylistRef::fromGuid(fake_host::state().playlists.at(playlist).guid); }
std::vector<std::string> &hostLog() { return fake_host::state().log; }
size_t tracksInPlaylists() {
    size_t count = 0;
    for (const auto &list : fake_host::state().playlists) count += list.items.size();
    return count;
}

bool waitFor(const std::function<bool()> &done, std::chrono::duration<double> limit = kLong) {
    const auto end = std::chrono::steady_clock::now() + limit;
    while (!done()) {
        if (std::chrono::steady_clock::now() > end) return false;
        @autoreleasepool {
            [[NSRunLoop currentRunLoop] runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.002]];
        }
    }
    return true;
}
void settle(double seconds = 0.2) {
    waitFor([] { return false; }, std::chrono::duration<double>(seconds));
}

// shutdownCallbacks, as far as these modules go. The panels' part is the caller's.
void quit(const std::function<void()> &panels) {
    auto &gate = hostShutdownGate();
    gate.beginShutdown();
    stopHeaderSortsForQuit();
    stopBackgroundBuilderForQuit();
    if (panels) panels();
    flushLayoutCacheForQuit();
    CHECK_EQ(gate.waitForDrain(std::chrono::seconds(15)), 0, "every worker is out");
    g_quitDone = true;
}
// A worker in a host call, until the gate closes.
void untilTheGateCloses() {
    const auto end = std::chrono::steady_clock::now() + kLong;
    while (!hostIsShuttingDown() && std::chrono::steady_clock::now() < end) std::this_thread::sleep_for(std::chrono::milliseconds(1));
}
void nothingAfterTheQuit() {
    settle(0.4);
    CHECK_EQ(g_late, 0, "no host call once the wait is over");
    CHECK_EQ(g_offMain, 0, "no playlist call off main");
    CHECK_EQ(fake_host::tracksAlive, tracksInPlaylists(), "nobody holds a track any more");
}

// --- The playlist host ---

void hostReads() {
    addPlaylist("A", 5);
    addPlaylist("B", 0);
    auto &state = fake_host::state();
    state.active = 0;
    SdkPlaylistHost host;
    const PlaylistRef a = refOf(0), b = refOf(1);
    const PlaylistRef gone = PlaylistRef::fromGuid(GUID{99, 0, 0, {}});

    CHECK(host.activePlaylist() == a, "the active one");
    CHECK(host.exists(b) && !host.exists(gone), "which exist");
    CHECK_EQ(host.indexOf(gone), SIZE_MAX, "a gone one has no number");
    CHECK(!host.refAt(2) && !host.refAt(SIZE_MAX), "no playlist at that number");
    CHECK_EQ(host.itemCount(a), 5, "tracks");
    CHECK_EQ(host.itemCount(gone), 0, "none in a gone one");
    CHECK(!host.focusItem(a), "no focus");
    state.playlists[0].focus = 3;
    CHECK(host.focusItem(a) == std::optional<size_t>(3), "the focus");

    const TrackListPtr list = host.snapshot(a);
    CHECK(list && list->count() == 5 && !host.snapshot(gone), "a list");
    CHECK(host.snapshotAt(SIZE_MAX)->count() == 0, "a number past the end is an empty list");
    CHECK(list->locationHash(1) == hashTrackLocation("file:///music/A/1.flac", 0), "a track's hash");
    CHECK(list->locationHash(1) == hashTrackLocation("file:///music/A/1.flac", 0), "and kept");
    CHECK(list->identity(1) == (uint64_t)(uintptr_t)state.playlists[0].items[1].get(), "a track's identity");
    CHECK(handlesOf(*list)[4] == state.playlists[0].items[4], "the handles behind it");
    struct Other : TrackList {
        size_t count() const override { return 0; }
        uint64_t locationHash(size_t) const override { return 0; }
        uint64_t identity(size_t) const override { return 0; }
    };
    bool refused = false;
    try {
        handlesOf(Other());
    } catch (const std::bad_cast &) {
        refused = true;
    }
    CHECK(refused, "a list from elsewhere");

    CHECK_EQ(host.lockMask(a), 0, "no lock");
    state.playlists[0].lock = playlist_lock::filter_remove;
    CHECK_EQ(host.lockMask(a), 2, "its filters");
    CHECK_EQ(host.lockMask(gone), 0, "a gone one has none");

    const TrackListPtr some = host.tracksAt(a, {4, 0});
    CHECK(some && some->count() == 2 && some->identity(0) == list->identity(4), "tracks at places, in the order given");
    CHECK(!host.tracksAt(a, {1, 5}), "a place past the end");
    CHECK(!host.playingItem(a), "nothing plays");
    state.playingPlaylist = 0;
    state.playingItem = 2;
    CHECK(host.playingItem(a) == std::optional<size_t>(2) && !host.playingItem(b), "the playing place, in its playlist alone");

    const TrackListPtr made = host.tracksFromLocations({"file:///x", "file:///y"}, {0, 7});
    CHECK(made && made->locationHash(1) == hashTrackLocation("file:///y", 7), "tracks from locations");
    CHECK(!host.tracksFromLocations({"file:///x"}, {}), "one subsong a path");
}

void hostWrites() {
    addPlaylist("A", 6);
    auto &state = fake_host::state();
    SdkPlaylistHost host;
    const PlaylistRef a = refOf(0), gone = PlaylistRef::fromGuid(GUID{99, 0, 0, {}});
    auto expect = [](const std::vector<std::string> &want, const char *what) {
        CHECK(hostLog() == want, what);
        if (hostLog() != want) for (const std::string &line : hostLog()) printf("  %s\n", line.c_str());
        hostLog().clear();
    };

    host.setSelection(a, {{1, 3}, {5, 9}});
    expect({"select 011001"}, "a selection, cut at the end");
    CHECK((host.selection(a) == std::vector<IndexRange>{{1, 3}, {5, 6}}), "read back as runs");
    CHECK(host.selection(gone).empty(), "none in a gone one");
    host.setFocusItem(a, 77);
    expect({"focus 77"}, "a focus goes on as it is");
    CHECK(host.reorderItems(a, {1, 0, 2, 3, 4, 5}), "an order");
    CHECK(!host.reorderItems(a, {1, 1, 2, 3, 4, 5}) && !host.reorderItems(a, {0}), "not a permutation");
    expect({"reorder 1 0 2 3 4 5"}, "only the real one reaches the host");
    CHECK(host.removeItems(a, {{0, 2}}), "a removal");
    host.undoBackup(a);
    CHECK(host.undoRestore(a) && host.redoRestore(a) && !host.undoRestore(gone), "undo and redo");
    CHECK(host.sortByFormat(a, nullptr, false) && host.sortByFormat(a, "%x%", true), "sorts");
    expect({"remove 2", "undo point", "undo", "redo", "sort (random)", "sort %x% selection"}, "each as asked");

    const TrackListPtr two = host.tracksFromLocations({"file:///x", "file:///y"}, {0, 0});
    CHECK(host.insertTracks(a, 1, *two, true) == std::optional<size_t>(1), "an insert says where");
    CHECK(host.insertTracks(a, 40, *two, false) == std::optional<size_t>(6), "past the end is the end");
    CHECK(host.insertTracks(a, std::nullopt, *two, false) == std::optional<size_t>(8), "nowhere is the end");
    state.playlists[0].lock = playlist_lock::filter_add | playlist_lock::filter_remove;
    CHECK(!host.insertTracks(a, 0, *two, false) && !host.removeItems(a, {{0, 1}}), "a lock refuses");
    expect({"insert 2 at 1", "insert 2 at 6", "insert 2 at 8"}, "three inserts");

    host.executeDefaultAction(a, 9);
    host.executeDefaultAction(a, 10);
    host.executeDefaultAction(gone, 0);
    host.queueItem(a, 0);
    host.queueItem(a, 10);
    expect({"play 0:9", "queue 0:0"}, "a place past the end does nothing");
    host.togglePlayPause();
    state.paused = true;
    host.togglePlayPause();
    CHECK(!host.isPlaying(), "paused isn't playing");
    expect({"play", "toggle pause"}, "the Space key");

    const metadb_handle_ptr first = state.playlists[0].items[0], second = state.playlists[0].items[1];
    state.queue = {{first, 0, 0}, {first, 0, 1}, {second, 5, 0}, {second, 0, 50}, {first, pfc_infinite, pfc_infinite}};
    CHECK_EQ(host.queueCount(), 5, "the queue's length");
    host.saveQueue()->replay();
    expect({"queue 0:0", "queue " + first->track.path, "queue " + second->track.path, "queue " + second->track.path,
            "queue " + first->track.path},
           "a saved place only while it holds the same track");

    CHECK(!host.show(a, {0}) && host.roleOf(a) == PlaylistRole::None, "no role with Browsing off");
    g_browsing = true;
    addPlaylist("B", 1);
    CHECK(host.browsingOn() && host.roleOf(refOf(1)) == PlaylistRole::Browser && host.roleOf(gone) == PlaylistRole::None, "roles");
    CHECK(host.playFromBrowser(refOf(1), 0) && host.show(a, {0, 1}) && !host.show(gone, {0}) && !host.playFromBrowser(gone, 0), "verbs");
    host.queueTracks(a, {3});
    host.queueTracks(gone, {3});
    CHECK((g_routed == std::vector<std::string>{"play 1:0", "show 0 x2", "queue 0 x1"}), "by number");
}

void hostPatches() {
    addPlaylist("A", 300);
    auto &items = fake_host::state().playlists[0].items;
    SdkPlaylistHost host;
    const PlaylistRef a = refOf(0);
    std::vector<int> enumerated;
    int whole = 0;
    g_onCall = [&](const std::string &call) {
        if (call == "playlist_get_all_items") whole++;
    };

    TrackListPtr list = host.snapshot(a);
    list->locationHash(299);
    // Two tracks go in at 10, and the one at 100 before that goes out.
    const metadb_handle_ptr one = items[0], two = items[1];
    items.erase(items.begin() + 100);
    items.insert(items.begin() + 10, {one, two});
    fake_host::state().playlists[0].selected.assign(items.size(), false);
    TrackPatch patch;
    patch.oldCount = 300;
    patch.newCount = 301;
    patch.runs = {{true, 0, 10}, {false, 0, 2}, {true, 10, 90}, {true, 101, 199}};
    PatchOutcome outcome = PatchOutcome::Copied;
    whole = 0;
    TrackListPtr patched = host.snapshotPatched(a, std::move(list), patch, &outcome);
    CHECK(outcome == PatchOutcome::Patched && whole == 0, "what the patch takes alone is read");
    bool same = patched->count() == items.size();
    for (size_t i = 0; same && i < items.size(); i++) same = patched->identity(i) == (uint64_t)(uintptr_t)items[i].get();
    CHECK(same, "and it's the playlist");
    CHECK(patched->locationHash(300) == hashTrackLocation(items[300]->get_path(), 0), "a kept track's hash went along");
    CHECK(patched->locationHash(10) == hashTrackLocation(items[10]->get_path(), 0), "a taken one's is worked out");

    const TrackPatch still{301, 301, {{true, 0, 301}}};
    const TrackListPtr alsoHeld = patched;
    patched = host.snapshotPatched(a, std::move(patched), still, &outcome);
    CHECK(outcome == PatchOutcome::Copied && whole == 1, "one somebody else holds isn't built on");
    g_changesPending = true;
    patched = host.snapshotPatched(a, std::move(patched), still, &outcome);
    CHECK(outcome == PatchOutcome::Copied && whole == 2, "nor with a note waiting");
    g_changesPending = false;
    patched = host.snapshotPatched(a, std::move(patched), still, &outcome);
    CHECK(outcome == PatchOutcome::Copied && whole == 3, "nor one taken while one waited");
    std::swap(items[0], items[300]);
    patched = host.snapshotPatched(a, std::move(patched), still, &outcome);
    CHECK(outcome == PatchOutcome::Mismatch && whole == 4, "nor with an edit nobody brought");
    CHECK(patched->identity(0) == (uint64_t)(uintptr_t)items[0].get(), "the playlist as it is");

    auto changed = [&](std::vector<size_t> places) {
        auto handles = std::make_shared<metadb_handle_list>();
        for (size_t place : places) handles->add_item(items[place]);
        return makeChangedTracks(handles);
    };
    const ChangedTracksPtr first = changed({20, 21, 40});
    CHECK((first->positionsIn(*patched) == std::vector<IndexRange>{{20, 22}, {40, 41}}), "where changed tracks are");
    ChangedTracksPtr merged = host.mergeChangedTracks(first, changed({21, 50}));
    CHECK_EQ(merged->count(), 4, "each once");
    const ChangedTracks *before = merged.get();
    merged = host.mergeChangedTracks(std::move(merged), changed({51}));
    CHECK_EQ(merged->count(), 5, "more");
    CHECK(before != merged.get() || merged->count() == 5, "a set of its own");
    const ChangedTracksPtr held = merged;
    const ChangedTracksPtr more = host.mergeChangedTracks(merged, changed({52}));
    CHECK(more != held && held->count() == 5 && more->count() == 6, "one somebody else holds stays as it is");
    CHECK(host.mergeChangedTracks(nullptr, first) == first && host.mergeChangedTracks(first, nullptr) == first, "with nothing");
    g_onCall = nullptr;
}

// --- Header sorts ---

using Order = std::optional<std::vector<size_t>>;

void sorts() {
    addPlaylist("A", 4);
    SdkPlaylistHost host;
    const TrackListPtr list = host.snapshot(refOf(0));
    std::vector<Order> answers;
    auto done = [&](Order order) { answers.push_back(std::move(order)); };
    CHECK(!host.startSortOrder(nullptr, kSort, false, done), "nothing to sort");
    CHECK(!host.startSortOrder(list, "$bad(", false, done), "a pattern that doesn't compile");
    const SortJobPtr up = host.startSortOrder(list, kSort, false, done), down = host.startSortOrder(list, kSort, true, done);
    CHECK(up && down && answers.empty(), "never inline");
    CHECK(waitFor([&] { return answers.size() == 2; }), "both answer");
    CHECK(answers[0] == Order({3, 2, 1, 0}) && answers[1] == Order({0, 1, 2, 3}), "in the order asked");
    up->cancel();

    g_onCall = [](const std::string &call) {
        if (call == "sort_by_format track") std::this_thread::sleep_for(std::chrono::milliseconds(5));
    };
    addPlaylist("Long", 5000);
    answers.clear();
    g_sorted = 0;
    const SortJobPtr out = host.startSortOrder(host.snapshot(refOf(1)), kSort, false, done);
    const SortJobPtr behind = host.startSortOrder(list, kSort, false, done);
    CHECK(waitFor([&] { return g_sorted > 3; }), "the first is in the host");
    out->cancel();
    out->cancel();
    behind->cancel();
    CHECK(answers.empty(), "a cancel doesn't answer by itself");
    CHECK(waitFor([&] { return answers.size() == 2; }), "both answer");
    CHECK(!answers[0] && !answers[1], "with nothing");
    CHECK(g_sorted < 5000, "aborted in the middle");
    settle();
    CHECK_EQ(answers.size(), 2, "once each");
    g_onCall = [](const std::string &call) {
        if (call == "sort_by_format") throw std::runtime_error("no");
    };
    host.startSortOrder(list, kSort, false, done);
    CHECK(waitFor([&] { return answers.size() == 3; }) && !answers[2], "one that throws answers with nothing");
    settle();
    g_onCall = nullptr;
}

void quitDuringSorts() {
    addPlaylist("Long", 100000);
    SdkPlaylistHost host;
    int answers = 0;
    auto token = std::make_shared<int>(1);
    std::weak_ptr<int> commandHeld = token;
    g_onCall = [](const std::string &call) {
        if (call == "sort_by_format track") std::this_thread::sleep_for(std::chrono::milliseconds(1));
    };
    host.startSortOrder(host.snapshot(refOf(0)), kSort, false, [&answers, token](Order) { answers++; });
    host.startSortOrder(host.snapshot(refOf(0)), kSort, true, [&answers, token](Order) { answers++; });
    token.reset();
    CHECK(waitFor([] { return g_sorted > 3; }), "one is in the host");
    quit([&] { CHECK(commandHeld.expired(), "what the commands gave goes at once, on main"); });
    CHECK(g_sorted < 90000, "aborted in the middle");
    CHECK(!host.startSortOrder(host.snapshotAt(SIZE_MAX), kSort, false, [&](Order) { answers++; }), "no more sorts");
    g_late = 0;  // that was the test's own look at the host
    nothingAfterTheQuit();
    CHECK_EQ(answers, 0, "no answer");
}

// --- Detection ---

void detection() {
    addPlaylist("A", 5000);
    SdkPlaylistHost host;
    GroupDetectionService detector;
    const TrackListPtr list = host.snapshot(refOf(0));
    const GroupLayoutPtr window = detector.detectWindowNow(list, albums(), 100, 5, 5);
    CHECK(window && window->detectedBegin <= 95 && window->detectedEnd >= 105 && !window->isFull(), "a window");
    CHECK_EQ(g_parallel, 0, "on this thread alone");

    std::vector<std::string> events;
    GroupLayoutPtr full;
    g_onFlush = [&] { events.push_back("flush"); };
    auto done = [&](GroupLayoutPtr result) {
        full = result;
        events.push_back("done");
    };
    auto failed = [&] { events.push_back("failed"); };
    const LayoutDetector::Job job{LayoutDetector::Path::Continuation, albums(), list, nullptr, std::nullopt};
    detector.detectAsync(job, done, failed);
    CHECK_EQ(backgroundBuildActivity().jobs(), 1, "a job is out");
    CHECK(waitFor([&] { return events.size() == 2; }), "an answer");
    CHECK((events == std::vector<std::string>{"flush", "done"}), "what the callbacks noted goes first");
    CHECK(full && full->isFull() && full->groupStarts.size() == 500 && full->specKey == albums().key(), "the whole list's");
    CHECK(full->fingerprint == layoutFingerprint(full->groupStarts, 5000, *list), "with its fingerprint");
    CHECK_EQ(g_parallel, 3, "in chunks");
    CHECK(waitFor([] { return backgroundBuildActivity().jobs() == 0; }), "and it's over");

    LayoutDetector::Job span{LayoutDetector::Path::Span, albums(), list, full, IndexRange{100, 101}};
    const GroupLayoutPtr spanned = detector.detectSpanNow(span);
    CHECK(spanned && spanned->groupStarts.size() == 500 && spanned->fingerprint == full->fingerprint, "a span, on this thread");
    CHECK_EQ(g_parallel, 3, "with no fan-out");

    events.clear();
    detector.detectAsync(job, done, failed);
    detector.detectAsync(span, done, failed);
    CHECK(waitFor([&] { return events.size() >= 2; }), "the second answers");
    settle();
    CHECK((events == std::vector<std::string>{"flush", "done"}), "a new job cancels the one before");
    events.clear();
    detector.detectAsync(job, done, failed);
    detector.cancelAll();
    settle(0.4);
    CHECK(events.empty(), "a cancelled one says nothing");
    g_onFlush = [&] {
        events.push_back("flush");
        detector.cancelAll();
    };
    detector.detectAsync(job, done, failed);
    CHECK(waitFor([&] { return !events.empty(); }), "it lands");
    settle();
    CHECK((events == std::vector<std::string>{"flush"}), "and the flush can cancel it");
    g_onFlush = [&] { events.push_back("flush"); };

    g_onCall = [](const std::string &call) {
        if (call == "queryMultiParallel") throw std::runtime_error("no metadb");
    };
    const char *const names[] = {"Group detection continuation", "Group validation", "Group detection span"};
    for (int path = 0; path < 3; path++) {
        events.clear();
        LayoutDetector::Job broken = job;
        broken.path = (LayoutDetector::Path)path;
        detector.detectAsync(broken, done, failed);
        CHECK(waitFor([&] { return events.size() == 2; }), "a read that throws");
        CHECK((events == std::vector<std::string>{"flush", "failed"}), "says so, the flush first");
        CHECK_EQ(said("[SimPlaylist] " + std::string(names[path]) + " failed: no metadb"), 1, "and the console why");
    }
    settle();
    g_onCall = nullptr;

    events.clear();
    std::vector<IndexRange> positions;
    auto handles = std::make_shared<metadb_handle_list>();
    handles->add_item(fake_host::state().playlists[0].items[42]);
    detector.findTracksAsync(list, makeChangedTracks(handles), [&](std::vector<IndexRange> found) {
        positions = std::move(found);
        events.push_back("found");
    }, failed);
    detector.cancelAll();
    CHECK(waitFor([&] { return events.size() == 2; }), "a lookup answers, whatever is cancelled");
    CHECK((events == std::vector<std::string>{"flush", "found"} && positions == std::vector<IndexRange>{{42, 43}}), "where they are");

    GroupSpec three = albums();
    three.subgroupPattern = kSort;
    three.groupPattern = kSort;
    BackgroundDetection background(list, three);
    int asked = 0;
    const GroupLayoutPtr read = background.run(1000, [&] {
        asked++;
        return false;
    });
    CHECK(background.count() == 5000 && read && read->groupStarts.size() == 5000 && read->fingerprint != 0, "the builder's read");
    CHECK_EQ(asked, 5, "it asks before each chunk");
    CHECK(!background.run(1000, [] { return true; }), "and stops");
}

void quitDuringDetection() {
    addPlaylist("A", 9000);
    SdkPlaylistHost host;
    auto detector = std::make_unique<GroupDetectionService>();
    std::vector<std::string> events;
    g_onCall = [](const std::string &call) {
        if (call == "queryMultiParallel") untilTheGateCloses();
    };
    const LayoutDetector::Job job{LayoutDetector::Path::Continuation, albums(), host.snapshot(refOf(0)), nullptr, std::nullopt};
    detector->detectAsync(job, [&](GroupLayoutPtr) { events.push_back("done"); }, [&] { events.push_back("failed"); });
    CHECK(waitFor([] { return g_parallel > 0; }), "it's in the host");
    auto handles = std::make_shared<metadb_handle_list>();
    handles->add_item(fake_host::state().playlists[0].items[1]);
    detector->findTracksAsync(job.tracks, makeChangedTracks(handles), [&](std::vector<IndexRange>) { events.push_back("found"); },
                              [&] { events.push_back("not found"); });
    handles.reset();
    const_cast<TrackListPtr &>(job.tracks).reset();
    quit([&] {
        detector->cancelAll();
        detector.reset();
    });
    CHECK_EQ(g_parallel, 1, "the chunk that was out was the last");
    nothingAfterTheQuit();
    CHECK(events.empty() && g_flushes == 0, "no answer reaches a panel");
}

// --- The layout cache ---

GroupLayoutPtr layoutOf(size_t playlist) {
    SdkPlaylistHost host;
    GroupDetectionService detector;
    BackgroundDetection whole(host.snapshotAt(playlist), albums());
    return whole.run(kDetectionChunk, nullptr);
}

void layoutCache() {
    addPlaylist("A", 100);
    addPlaylist("B", 100);
    const PlaylistRef a = refOf(0), b = refOf(1);
    CHECK(!layoutMarkSequenceIfStore() && layoutMarkedSince(a, 5), "nothing known without a store");
    markLayoutDirty(0);
    CHECK_EQ(playlistSetMark(a), 0, "no set mark");
    markPlaylistItems(0);
    const uint64_t mark = playlistSetMark(a);
    CHECK(mark != 0 && playlistSetMark(b) == 0, "the set mark is kept without one");
    CHECK(!layoutMarkSequenceIfStore(), "and neither makes one");

    CacheLayoutStore store;
    CHECK_EQ(store.metadbEpoch(), 1, "the first epoch");
    advanceMetadbEpoch();
    CHECK_EQ(metadbEpoch(), 2, "the next");
    const std::string folder = g_root + "/simplaylist_layout";
    CHECK(layoutCacheStore().directory() == folder, "in the profile's folder, with no scheme");
    CHECK(layoutMarkSequenceIfStore() == std::optional<uint64_t>(0) && !layoutMarkedSince(a, 0), "marks from now on");
    store.put(a, layoutOf(0), 2, store.markSequence());
    const auto hit = store.lookup(a, albums().key(), 100, 2);
    CHECK(hit && hit->freshness == LayoutFreshness::Clean, "what was put, clean");
    CHECK(store.staleAverageGroupSize(a) == std::optional<double>(10), "its groups' size");
    markLayoutDirty(0);
    CHECK_EQ(playlistSetMark(a), mark, "a reorder leaves the set mark");
    CHECK(store.markSequence() == 1 && store.markedSince(a, 0) && layoutMarkedSince(a, 0) && !layoutMarkedSince(b, 0), "but marks the layout");
    CHECK(store.lookup(a, albums().key(), 100, 2)->freshness != LayoutFreshness::Clean, "which isn't clean any more");
    markPlaylistItems(1);
    CHECK(playlistSetMark(b) != 0 && store.markSequence() == 2, "an add marks both");
    layoutCacheStore().waitForLane();
    CHECK([[NSFileManager defaultManager] fileExistsAtPath:@((folder).c_str())], "on the disk");
    CHECK(layoutCacheStore().hasFile(a) && !layoutCacheStore().hasFile(b), "a file of its own");
}

std::string anchorKey(const PlaylistRef &ref) { return std::string("foo_simplaylist_mac.") + scrollAnchorKey(ref); }

void sweep() {
    addPlaylist("A", 100);
    addPlaylist("B", 100);
    const PlaylistRef a = refOf(0), gone = refOf(1);
    auto &config = fake_host::state().config;
    config[anchorKey(a)] = config[anchorKey(gone)] = encodeScrollAnchor(ScrollAnchor{});
    config["foo_simplaylist_mac.group_cache.B"] = "old";
    config["foo_simplaylist_mac.group_cache.C"] = "old";
    CacheLayoutStore store;
    store.put(a, layoutOf(0), 1, 0);
    store.put(gone, layoutOf(1), 1, 0);
    layoutCacheStore().waitForLane();
    fake_host::state().playlists.pop_back();
    hostLog().clear();
    const auto began = std::chrono::steady_clock::now();
    scheduleOrphanSweep();
    scheduleOrphanSweep();
    CHECK(waitFor([] { return g_artSweeps > 0; }, std::chrono::seconds(60)), "it runs");
    CHECK(std::chrono::steady_clock::now() - began >= std::chrono::seconds(30), "30 s later");
    layoutCacheStore().waitForLane();
    const std::vector<std::string> want{"erase " + anchorKey(gone), "transaction", "erase foo_simplaylist_mac.group_cache.B",
                                        "erase foo_simplaylist_mac.group_cache.C", "transaction ends"};
    CHECK(hostLog() == want, "the gone playlist's position, then the old version's rows in one transaction");
    for (const std::string &line : hostLog()) if (hostLog() != want) printf("  %s\n", line.c_str());
    CHECK(layoutCacheStore().hasFile(a) && !layoutCacheStore().hasFile(gone), "and its file");
    CHECK_EQ(said("[SimPlaylist] Removed 1 saved position(s) of playlists that no longer exist"), 1, "a line for it");
    CHECK_EQ(said("[SimPlaylist] Removed 2 group cache row(s) left by SimPlaylist 1.6.x"), 1, "and one for the rows");
    CHECK_EQ(g_artSweeps, 1, "once");
}

void quitWithUnsaved() {
    addPlaylist("A", 100);
    addPlaylist("B", 100);
    const PlaylistRef a = refOf(0), b = refOf(1);
    CacheLayoutStore store;
    store.put(a, layoutOf(0), 1, 0);
    layoutCacheStore().waitForLane();
    auto changed = std::make_shared<GroupLayout>(*layoutOf(0));
    changed->fingerprint = 4711;
    store.put(a, changed, 1, 0);
    store.put(b, layoutOf(1), 1, 0);  // queued now, and the quit waits for it
    quit(nullptr);
    CHECK(layoutCacheStore().hasFile(a) && layoutCacheStore().hasFile(b), "both files");
    g_late = 0;
    nothingAfterTheQuit();
    jl::ShutdownGate open;
    const auto files = jl::makeFiles();
    CachedLayouts again(g_root + "/simplaylist_layout", {}, {files, jl::makeExecutor(), jl::makeClock(), CachedLayouts::entering(open), nullptr});
    const auto hit = again.lookup(a, albums().key(), 100, 1);
    CHECK(hit && hit->layout->fingerprint == 4711, "the later layout is on the disk");
}

// The sweep is due after the quit, and doesn't come.
void quitBeforeTheSweep() {
    addPlaylist("A", 10);
    scheduleOrphanSweep();
    quit(nullptr);
    settle(31);
    CHECK_EQ(g_artSweeps, 0, "no sweep");
    nothingAfterTheQuit();
}

// --- The background builder ---

void builder() {
    addPlaylist("Active", 600);
    addPlaylist("Long", 600);
    addPlaylist("Short", 512);
    addPlaylist("Edited", 700);
    fake_host::state().active = 0;
    g_panelSpec = albums();
    g_onCall = [](const std::string &call) {
        if (call != "queryMulti") return;
        CHECK(!pthread_main_np(), "read off main");
        // The first chunk of the fourth playlist.
        if (g_multi == 11) dispatch_sync(dispatch_get_main_queue(), ^{ markLayoutDirty(3); });
    };
    const auto began = std::chrono::steady_clock::now();
    backgroundBuilderNoteOpen(refOf(0));
    CHECK(waitFor([] { return g_multi > 0; }, std::chrono::seconds(60)), "it begins");
    CHECK(std::chrono::steady_clock::now() - began >= std::chrono::seconds(10), "10 s after the first open");
    CHECK(waitFor([] { return layoutCacheStore().hasFile(refOf(3)); }, std::chrono::seconds(60)), "the last file");
    settle(1);
    CHECK(layoutCacheStore().hasFile(refOf(1)), "a file for a long playlist");
    CHECK(!layoutCacheStore().hasFile(refOf(0)) && !layoutCacheStore().hasFile(refOf(2)), "none for the active or a short one");
    CHECK_EQ(g_multi, 10 + 1 + 11, "the edited one stopped at its chunk and was read again");
    CHECK(layoutCacheStore().entryCount() == 0 && hostLog().empty(), "nothing in memory, nothing changed");
    g_onCall = nullptr;
}

void quitDuringABuild() {
    addPlaylist("Active", 10);
    addPlaylist("Long", 5000);
    fake_host::state().active = 0;
    g_panelSpec = albums();
    g_onCall = [](const std::string &call) {
        if (call == "queryMulti" && g_multi == 3) untilTheGateCloses();
    };
    backgroundBuilderNoteOpen(refOf(0));
    CHECK(waitFor([] { return g_multi == 3; }, std::chrono::seconds(60)), "it's in the host");
    quit(nullptr);
    CHECK_EQ(g_multi, 3, "the chunk that was out was the last");
    CHECK(!layoutCacheStore().hasFile(refOf(1)), "no file");
    nothingAfterTheQuit();
}

// The gate closes while a scroll has the build waiting for quiet: its pause ends with that.
void quitDuringAPause() {
    addPlaylist("Active", 10);
    addPlaylist("Long", 5000);
    fake_host::state().active = 0;
    g_panelSpec = albums();
    g_onCall = [](const std::string &call) {
        if (call == "queryMulti" && g_multi == 3) backgroundBuilderNoteActivity();
    };
    backgroundBuilderNoteOpen(refOf(0));
    CHECK(waitFor([] { return g_multi == 3; }, std::chrono::seconds(60)), "it's reading");
    settle(0.5);
    CHECK_EQ(g_multi, 3, "it waits");
    quit(nullptr);
    CHECK_EQ(g_multi, 3, "and reads no more");
    nothingAfterTheQuit();
}

// --- Imports ---

void complete(const std::vector<fake_host::Track> &tracks) {
    metadb_handle_list items;
    for (const auto &track : tracks) items.add_item(std::make_shared<metadb_handle>(track));
    auto notify = std::static_pointer_cast<process_locations_notify>(fake_host::state().import);
    fake_host::state().import.reset();
    notify->on_completion(items);
}
std::string pathsIn(size_t playlist) {
    std::string out;
    for (const auto &item : fake_host::state().playlists[playlist].items) out += item->track.path + " ";
    return out;
}

void imports() {
    addPlaylist("A", 2);
    auto &state = fake_host::state();
    SdkPlaylistHost host;
    const PlaylistRef a = refOf(0);
    using Paths = std::vector<std::string>;
    host.importURLs(a, std::nullopt, {"file:///m/10%20b.flac", "file:///m/9%20a.flac", "/m/x%20y/2.mp3", "https://example.com/1.mp3?sig=s%2F",
                                      "not a url at all \xff"}, false);
    CHECK((state.imported == Paths{"https://example.com/1.mp3?sig=s%2F", "/m/x y/2.mp3", "/m/9 a.flac", "/m/10 b.flac"}),
          "by name, numbers as numbers; files as paths, the rest whole");
    CHECK_EQ(said("[SimPlaylist] importing web URL, scheme: https"), 1, "only the scheme is said");
    CHECK(hostLog() == Paths{"import flags 7"}, "with no filter, in the background, its window later");
    hostLog().clear();
    host.importURLs(a, 0, {"tidal://track/2", "tidal://track/1"}, true);
    CHECK((state.imported == Paths{"tidal://track/2", "tidal://track/1"}), "in the source's order");
    state.playlists[0].selected = {true, false};
    hostLog().clear();
    complete({{"t2", 0, 0, {}}, {"t1", 0, 0, {}}});
    CHECK((hostLog() == Paths{"undo point", "select 00", "insert 2 at 0", "focus 0"}), "how they go in");
    CHECK(pathsIn(0) == "t2 t1 file:///music/A/0.flac file:///music/A/1.flac ", "as they came");

    host.importPaths(a, 99, {"file://b/2.mp3", "mac-volume://X/a/1.mp3", "", "bad \xff"});
    CHECK((state.imported == Paths{"mac-volume://X/a/1.mp3", "file://b/2.mp3"}), "native paths, by name");
    hostLog().clear();
    auto tagged = [](const char *path, const char *album, const char *disc, const char *number) {
        return fake_host::Track{path, 0, 0, {{"%album artist%", "X"}, {"%album%", album}, {"%discnumber%", disc}, {"%tracknumber%", number},
                                             {"%path_sort%", path}, {"$directory_path(%path%)", "/f"}}};
    };
    complete({tagged("d2t1", "One", "2", "1"), tagged("d1t10", "One", "1", "10"), tagged("d1t2", "One", "1", "2")});
    CHECK((hostLog() == Paths{"undo point", "select 0000", "insert 3 at 4", "focus 4"}), "past the end is the end");
    CHECK(pathsIn(0).ends_with("d1t2 d1t10 d2t1 "), "by disc and track");

    hostLog().clear();
    host.importPaths(a, 0, {"file://b/2.mp3"});
    state.playlists[0].lock = playlist_lock::filter_add;
    complete({{"late", 0, 0, {}}});
    CHECK_EQ(said("[SimPlaylist] The playlist being imported into is locked against adding; 1 tracks not added"), 1, "a lock by then");
    host.importPaths(a, 0, {"file://b/2.mp3"});
    complete({});
    host.importPaths(a, 0, {"file://b/2.mp3"});
    state.playlists.clear();
    complete({{"late", 0, 0, {}}});
    CHECK_EQ(said("[SimPlaylist] The playlist being imported into was removed; 1 tracks not added"), 1, "or gone");
    CHECK((hostLog() == Paths{"import flags 7", "import flags 7", "import flags 7"}), "nothing goes in");
}

// What the host is given for each URL, and the name it's sorted by: core/simplaylist/tests/fixtures/import-locations.tsv.
void importLocations() {
    addPlaylist("A", 0);
    SdkPlaylistHost host;
    fixture::checkTable("import-locations.tsv", 1, [&](const fixture::Fields &in) -> fixture::Fields {
        auto &given = fake_host::state().imported;
        given.clear();
        host.importURLs(refOf(0), std::nullopt, {in[0]}, true);
        const char *name = importURLFromString(in[0]).lastPathComponent.UTF8String;
        return {given.empty() ? "(none)" : given[0], name ? name : "(none)"};
    });

    // A file reference URL is its file's path now; with the file gone there is nothing to read.
    NSString *file = [NSTemporaryDirectory() stringByAppendingPathComponent:[NSUUID UUID].UUIDString];
    [NSData.data writeToFile:file atomically:NO];
    NSURL *reference = [NSURL fileURLWithPath:file].fileReferenceURL;
    const std::string asked = importURLString(reference), resolved = reference.path.UTF8String;
    CHECK(asked.starts_with("file:///.file/id="), "a file reference URL");
    host.importURLs(refOf(0), std::nullopt, {asked}, true);
    CHECK(fake_host::state().imported == std::vector<std::string>{resolved}, "its file's path");
    [NSFileManager.defaultManager removeItemAtPath:file error:nil];
    fake_host::state().imported.clear();
    host.importURLs(refOf(0), std::nullopt, {asked}, true);
    CHECK(fake_host::state().imported.empty(), "none for one that's gone");
}

const std::vector<std::pair<std::string, void (*)()>> kCases{
    {"host-reads", hostReads},       {"host-writes", hostWrites},     {"host-patches", hostPatches},
    {"sorts", sorts},                {"detection", detection},        {"layout-cache", layoutCache},
    {"sweep", sweep},                {"builder", builder},            {"imports", imports},
    {"import-locations", importLocations},
    {"quit-sorts", quitDuringSorts}, {"quit-detection", quitDuringDetection}, {"quit-unsaved", quitWithUnsaved},
    {"quit-sweep", quitBeforeTheSweep}, {"quit-build", quitDuringABuild}, {"quit-pause", quitDuringAPause},
};

}  // namespace

int main(int argc, char **argv) {
    @autoreleasepool {
        if (argc > 1) {
            g_context = argv[1];
            g_root = std::string([NSTemporaryDirectory() stringByAppendingPathComponent:[NSUUID UUID].UUIDString].UTF8String);
            fake_host::state().profile = "file://" + g_root;
            for (const auto &[name, run] : kCases) if (name == argv[1]) run();
            CHECK(g_checks > 0, "a case of that name");
            [[NSFileManager defaultManager] removeItemAtPath:@(g_root.c_str()) error:nil];
        } else {
            for (const auto &[name, run] : kCases) {
                g_context = name;
                NSTask *task = [[NSTask alloc] init];
                task.executableURL = [NSURL fileURLWithPath:@(argv[0])];
                task.arguments = @[@(name.c_str())];
                const bool started = [task launchAndReturnError:nil];
                CHECK(started, "starts");
                if (!started) continue;
                [task waitUntilExit];
                CHECK_EQ(task.terminationStatus, 0, "passes");
            }
        }
    }
    TEST_MAIN_END();
}
