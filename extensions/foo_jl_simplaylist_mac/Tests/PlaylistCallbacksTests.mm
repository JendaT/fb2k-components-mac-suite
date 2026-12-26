//
//  PlaylistCallbacksTests.mm
//  foo_simplaylist_mac
//
//  What reaches the panels and the rest of the component from foobar2000's callbacks, and in which order: a turn's notes
//  before any other handler, one panel's failure away from the others, a bound panel's playlist, the start and the quit.
//  The host is Tests/FakeSdkHost; the panels and the other parts only write down that they were called.
//
// TEST_CFLAGS: -I@PROJECT@/Tests/FakeSdkHost
// TEST_DEPS: src/Integration/PlaylistCallbacks.mm src/Integration/HostServices.mm src/Integration/SdkPlaylistHost.mm
// TEST_DEPS: ../../core/simplaylist/fb2k/PanelCallbacks.cpp ../../core/simplaylist/fb2k/ProfileLayouts.cpp ../../core/simplaylist/fb2k/SDKGuard.cpp ../../core/simplaylist/fb2k/SdkPlaylists.cpp ../../core/simplaylist/fb2k/TitleFormatHelper.cpp ../../core/simplaylist/fb2k/TrackImport.cpp
// TEST_FRAMEWORKS: AppKit

#import "../src/Core/AlbumArtCache.h"
#import "../src/Integration/PlaylistCallbacks.h"
#import "../src/UI/SimPlaylistController+Binding.h"
#import "../src/UI/SimPlaylistController.h"
#include "../src/Core/ShutdownGate.h"
#include "../src/Integration/BackgroundLayoutBuilder.h"
#include "../src/Integration/LayoutCache.h"
#include "../src/Integration/PlayRouterService.h"
#include "../src/Integration/PlaylistKindsService.h"
#include "../src/Integration/PlaylistPolicies.h"
#include "../src/Integration/SdkPlaylistHost.h"
#include "../src/Integration/SourceHost.h"
#import "../src/Integration/StatusHost.h"
#import "../src/Integration/WelcomeCoordinator.h"
#include "Services.h"
#include "fb2k/SdkServices.h"
#include "simplaylist/PlaylistChangeFlush.h"
#include "simplaylist/fb2k/TitleFormatHelper.h"
#import "TestHarness.h"

#include <chrono>

using namespace simplaylist;

namespace {

using Lines = std::vector<std::string>;
Lines g_log;  // main
void note(const std::string &line) { g_log.push_back(line); }
Lines taken() { return std::exchange(g_log, {}); }
bool g_quitting = false;
bool g_saveFails = false;
std::map<const void *, std::string> g_names;  // the panels'

std::string nameOf(const PlaylistRef &ref) {
    for (const auto &list : fake_host::state().playlists) {
        if (PlaylistRef::fromGuid(list.guid) == ref) return list.name;
    }
    return ref == PlaylistRef() ? "none" : "?";
}
std::string nameOf(const std::optional<PlaylistRef> &ref) { return ref ? nameOf(*ref) : "-"; }

std::string shown(const PlaylistChanges &changes) {
    std::string out;
    for (const PlaylistDelta &delta : changes.deltas) {
        out += " " + nameOf(delta.ref) + (delta.bound ? "(bound)" : "") + (delta.movesTracks ? "(moves)" : "");
        for (const PlaylistEdit &edit : delta.edits) {
            out += std::string(" ") + "+-~%"[edit.kind];
            for (const IndexRange &range : edit.ranges) out += std::to_string(range.begin) + ".." + std::to_string(range.end) + ",";
            out += std::to_string(edit.oldCount) + ">" + std::to_string(edit.newCount);
        }
        if (delta.replaceAll) out += " all";
        out += ";";
    }
    if (changes.trackChanges) out += " tags x" + std::to_string(changes.trackChanges);
    return out;
}

void expect(const Lines &want, const char *what, const char *file, int line) {
    const Lines got = taken();
    g_checks++;
    if (got == want) return;
    FAIL_AT(file, line, "%s", what);
    for (const std::string &one : got) printf("    got  %s\n", one.c_str());
    for (const std::string &one : want) printf("    want %s\n", one.c_str());
}
#define EXPECT(what, ...) expect(Lines __VA_ARGS__, what, __FILE__, __LINE__)

}  // namespace

// --- foobar2000's part ---

void fake_host::called(const char *) {}
void fake_host::console(const std::string &line) { note("console: " + line); }
JL_BEGIN
namespace fb2kx {
std::shared_ptr<Log> makeConsoleLog(const char *) { return nullptr; }
std::shared_ptr<SettingsStore> makeSettingsStore() { return nullptr; }
void setForeignCatch(ForeignCatch) {}
bool guarded(const char *where, const std::function<void()> &f) noexcept {
    try {
        f();
        return true;
    } catch (const std::exception &e) {
        note(std::string(where) + ": " + e.what());
        return false;
    }
}
}  // namespace fb2kx
JL_END

// --- The component's other parts ---

#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wincomplete-implementation"
#pragma clang diagnostic ignored "-Wobjc-designated-initializers"
#pragma clang diagnostic ignored "-Wobjc-protocol-method-implementation"
@implementation SimPlaylistController
- (void)say:(const std::string &)what {
    const std::string name = g_names[(__bridge const void *)self];
    note(name + ": " + what);
    if (name == "bad") throw std::runtime_error("broken");
}
- (void)handlePlaylistSwitched { [self say:"switched"]; }
- (void)handlePlaylistSetChanged { [self say:"set changed"]; }
- (void)applyPlaylistChanges:(const std::shared_ptr<const simplaylist::PlaylistChanges> &)changes
               changedTracks:(const simplaylist::ChangedTracksPtr &)changedTracks {
    [self say:"changes" + shown(*changes) + (changedTracks ? " with tracks" : "")];
}
- (void)handleSelectionChangedInPlaylist:(const std::optional<simplaylist::PlaylistRef> &)ref bound:(BOOL)bound {
    [self say:"selection " + nameOf(ref) + (bound ? " bound" : "")];
}
- (void)handleFocusChanged:(NSInteger)from
                        to:(NSInteger)to
                inPlaylist:(const std::optional<simplaylist::PlaylistRef> &)ref
                     bound:(BOOL)bound {
    [self say:"focus " + std::to_string((long)from) + ">" + std::to_string((long)to) + " " + nameOf(ref) + (bound ? " bound" : "")];
}
- (void)handlePlaybackNewTrack { [self say:"new track"]; }
- (void)handlePlaybackStopped { [self say:"stopped"]; }
- (void)handleQueueChanged { [self say:"queue"]; }
- (void)storeColumnGestureForQuit { [self say:"store columns"]; }
- (void)persistPositionForQuit {
    if (g_saveFails) throw 5;
    [self say:"store position"];
}
- (void)cancelGroupDetection { note(g_names[(__bridge const void *)self] + ": cancel detection"); }
- (void)releaseTracksForQuit { note(g_names[(__bridge const void *)self] + ": release tracks"); }
@end
@implementation SimPlaylistController (Binding)
- (void)handlePlaylistRenamed:(const simplaylist::PlaylistRef &)ref { [self say:"renamed " + nameOf(ref)]; }
@end
@implementation AlbumArtCache
+ (void)stopLoadsForHostShutdown { note("stop art"); }
+ (void)tracksDidChange:(metadb_handle_list_cref)tracks { note("art of " + std::to_string(tracks.get_count())); }
@end
#pragma clang diagnostic pop

void simplaylistStatusQueuePanelsChanged() { note("status asked"); }
void simplaylistStopStatusForQuit() { note("stop status"); }

namespace simplaylist {
ProfileLayouts &profileLayouts() {
    static auto *layouts = new ProfileLayouts({hostQuitGate(), jl::makeFiles(), jl::makeExecutor(), jl::makeClock(),
                                               [](const PlaylistRef &ref) { note("edited " + nameOf(ref)); }, [] {}});
    if (g_quitting) note("layouts");
    return *layouts;
}
void backgroundBuilderNoteActivity() { note("builder waits"); }
void stopBackgroundBuilderForQuit() { note("stop builder"); }

bool browsingOn() { return false; }
PlaylistRole playlistRoleOfIndex(size_t) { return PlaylistRole::None; }
bool playFromBrowserAt(size_t, size_t) { return false; }
bool queueTracksAt(size_t, const std::vector<size_t> &) { return false; }
bool showTracksAt(size_t, const std::vector<size_t> &) { return false; }

void noteBrowserContent() { note("browser asked"); }
void startPlayRouter() { note("start router"); }
void stopPlayRouter() { note(std::string("stop router") + (hostIsShuttingDown() ? " late" : "")); }
void startPlaylistKinds() { note("start kinds"); }
void stopPlaylistKinds() { note(std::string("stop kinds") + (hostIsShuttingDown() ? " late" : "")); }

namespace {
std::string registered() {
    return " with " + std::to_string(fake_host::callbacks<playlist_callback_single>.size()) + "+" +
           std::to_string(fake_host::callbacks<playlist_callback>.size()) + "+" +
           std::to_string(fake_host::callbacks<metadb_io_callback_dynamic>.size());
}
}  // namespace
void startPlayingPlaylistGuard() { note("start playing guard" + registered()); }
void stopPlayingPlaylistGuard() { note("stop playing guard" + registered()); }
void startLibrarySelectionSort() { note("start library sort" + registered()); }
void stopLibrarySelectionSort() { note("stop library sort" + registered()); }
void startFinderOpenPolicy() { note("start finder open"); }
void stopFinderOpenPolicy() { note("stop finder open" + registered()); }
void stopWelcome() { note(std::string("stop welcome") + (hostIsShuttingDown() ? "" : " early")); }
namespace search {
void stopSearchForQuit() { note(std::string("stop search") + (hostIsShuttingDown() ? "" : " early")); }
}  // namespace search
}  // namespace simplaylist

namespace {

using Single = playlist_callback_single;
using Every = playlist_callback;

void pump() {
    // Each hop may ask for another.
    for (int i = 0; i < 3; i++) {
        __block bool done = false;
        dispatch_async(dispatch_get_main_queue(), ^{ done = true; });
        const auto end = std::chrono::steady_clock::now() + std::chrono::seconds(20);
        while (!done && std::chrono::steady_clock::now() < end) {
            @autoreleasepool {
                [[NSRunLoop currentRunLoop] runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.01]];
            }
        }
    }
}

SimPlaylistController *makePanel(const std::string &name) {
    SimPlaylistController *panel = [SimPlaylistController alloc];
    g_names[(__bridge const void *)panel] = name;
    return panel;
}

void addPlaylist(const std::string &name, size_t tracks) {
    auto &all = fake_host::state().playlists;
    fake_host::Playlist list;
    list.guid = GUID{(uint32_t)all.size() + 1, 7, 7, {1, 2, 3, 4, 5, 6, 7, 8}};
    list.name = name;
    for (size_t i = 0; i < tracks; i++) {
        list.items.push_back(std::make_shared<metadb_handle>(fake_host::Track{"file:///music/" + name + std::to_string(i), 0, 1, {}}));
    }
    list.selected.assign(tracks, false);
    all.push_back(std::move(list));
}
PlaylistRef refAt(size_t playlist) { return PlaylistRef::fromGuid(fake_host::state().playlists.at(playlist).guid); }

pfc::bit_array_bittable mask(size_t count, std::initializer_list<size_t> on) {
    pfc::bit_array_bittable bits(count);
    for (size_t i : on) bits.set(i, true);
    return bits;
}
const pfc::bit_array_false kNone;
struct NoReplaced final : Every::Replaced {
    size_t get_count() const override { return 0; }
    const Every::t_on_items_replaced_entry &operator[](size_t) const override { throw std::out_of_range("none"); }
} const kNoReplaced;

metadb_handle_list tracksOf(size_t playlist, size_t from, size_t count) {
    metadb_handle_list tracks;
    for (size_t i = 0; i < count; i++) tracks.add_item(fake_host::state().playlists.at(playlist).items.at(from + i));
    return tracks;
}

// The events as the host tells them: the panels' own callback only of the active playlist's, the others of every one's.
void tellAdded(size_t playlist, size_t at, size_t count) {
    const metadb_handle_list tracks = tracksOf(playlist, at, count);
    fake_host::tell<Every>(Every::flag_on_items_added, [&](Every &c) { c.on_items_added(playlist, at, tracks, kNone); });
    if (playlist != fake_host::state().active) return;
    fake_host::tell<Single>(Single::flag_on_items_added, [&](Single &c) { c.on_items_added(at, tracks, kNone); });
}
void tellRemoved(size_t playlist, const bit_array &gone, size_t before, size_t after) {
    fake_host::tell<Every>(Every::flag_on_items_removed, [&](Every &c) { c.on_items_removed(playlist, gone, before, after); });
    if (playlist != fake_host::state().active) return;
    fake_host::tell<Single>(Single::flag_on_items_removed, [&](Single &c) { c.on_items_removed(gone, before, after); });
}
void tellReordered(size_t playlist, const std::vector<size_t> &order) {
    fake_host::tell<Every>(Every::flag_on_items_reordered, [&](Every &c) { c.on_items_reordered(playlist, order.data(), order.size()); });
    if (playlist != fake_host::state().active) return;
    fake_host::tell<Single>(Single::flag_on_items_reordered, [&](Single &c) { c.on_items_reordered(order.data(), order.size()); });
}
void tellModified(size_t playlist, const bit_array &which, bool replaced) {
    const unsigned flag = replaced ? Every::flag_on_items_replaced : Every::flag_on_items_modified;
    fake_host::tell<Every>(flag, [&](Every &c) {
        replaced ? c.on_items_replaced(playlist, which, kNoReplaced) : c.on_items_modified(playlist, which);
    });
    if (playlist != fake_host::state().active) return;
    const unsigned single = replaced ? Single::flag_on_items_replaced : Single::flag_on_items_modified;
    fake_host::tell<Single>(single, [&](Single &c) { replaced ? c.on_items_replaced(which, kNoReplaced) : c.on_items_modified(which); });
}
void tellSelection(size_t playlist) {
    fake_host::tell<Every>(Every::flag_on_items_selection_change, [&](Every &c) { c.on_items_selection_change(playlist, kNone, kNone); });
    if (playlist != fake_host::state().active) return;
    fake_host::tell<Single>(Single::flag_on_items_selection_change, [&](Single &c) { c.on_items_selection_change(kNone, kNone); });
}
void tellFocus(size_t playlist, size_t from, size_t to) {
    fake_host::tell<Every>(Every::flag_on_item_focus_change, [&](Every &c) { c.on_item_focus_change(playlist, from, to); });
    if (playlist != fake_host::state().active) return;
    fake_host::tell<Single>(Single::flag_on_item_focus_change, [&](Single &c) { c.on_item_focus_change(from, to); });
}
void tellSwitch(size_t to) {
    fake_host::state().active = to;
    fake_host::tell<Single>(Single::flag_on_playlist_switch, [](Single &c) { c.on_playlist_switch(); });
}
void tellRenamed(size_t playlist) {
    fake_host::tell<Every>(Every::flag_on_playlist_renamed, [&](Every &c) { c.on_playlist_renamed(playlist, "", 0); });
}
void tellTags(const metadb_handle_list &tracks, bool fromHook) {
    fake_host::tell<metadb_io_callback_dynamic>(1, [&](metadb_io_callback_dynamic &c) { c.on_changed_sorted(tracks, fromHook); });
}
play_callback_static &playback() { return *fake_host::services<play_callback_static>.at(0); }
playback_queue_callback &queueCallback() { return *fake_host::services<playback_queue_callback>.at(0); }

SimPlaylistCallbackManager &manager() { return SimPlaylistCallbackManager::instance(); }

void testStart() {
    g_context = "start";
    manager().initCallbacks();
    EXPECT("the callbacks and the other parts, in turn",
           {"start playing guard with 1+0+1", "start library sort with 1+1+1", "start finder open", "start router", "start kinds"});
    manager().initCallbacks();
    CHECK_EQ(fake_host::callbacks<Single>.size(), 1, "one for the active playlist");
    CHECK_EQ(fake_host::callbacks<Every>.size(), 1, "one for every playlist");
    CHECK_EQ(fake_host::callbacks<metadb_io_callback_dynamic>.size(), 1, "and one for the tags, also after another start");
    CHECK_EQ(fake_host::callbacks<Single>[0].flags,
             Single::flag_on_items_added | Single::flag_on_items_removed | Single::flag_on_items_reordered |
                 Single::flag_on_items_selection_change | Single::flag_on_item_focus_change | Single::flag_on_items_modified |
                 Single::flag_on_items_replaced | Single::flag_on_playlist_switch,
             "what the panels' own asks for");
    CHECK_EQ(fake_host::callbacks<Every>[0].flags,
             Every::flag_on_playlist_created | Every::flag_on_playlists_reorder | Every::flag_on_playlists_removed |
                 Every::flag_on_items_added | Every::flag_on_items_reordered | Every::flag_on_items_removed |
                 Every::flag_on_items_modified | Every::flag_on_items_replaced,
             "what the one of every playlist asks for");
    CHECK_EQ(playback().get_flags(),
             play_callback_static::flag_on_playback_starting | play_callback_static::flag_on_playback_new_track |
                 play_callback_static::flag_on_playback_stop,
             "what the playback one asks for");
    taken();
}

void testNoPanels() {
    g_context = "no panels";
    const uint64_t epoch = profileLayouts().metadbEpoch();
    const uint64_t mark = profileLayouts().setMark(refAt(1));
    tellAdded(1, 0, 1);
    tellTags(tracksOf(0, 0, 2), false);
    tellTags(tracksOf(0, 0, 1), true);
    tellSelection(0);
    tellSwitch(0);
    playback().on_playback_starting(play_control::track_command_play, false);
    playback().on_playback_new_track(nullptr);
    queueCallback().on_changed(playback_queue_callback::changed_user_added);
    CHECK(!manager().changesPending(), "nothing is noted");
    CHECK_EQ(profileLayouts().metadbEpoch(), epoch + 2, "the epoch moves for each, from a hook too");
    CHECK(profileLayouts().setMark(refAt(1)) != mark, "the playlist's set mark");
    pump();
    EXPECT("only what outlives the panels", {"browser asked", "art of 2", "status asked", "builder waits", "builder waits"});
}

void testNotes(SimPlaylistController *) {
    g_context = "notes";
    // Before the store no playlist is marked.
    profileLayouts().store();
    tellAdded(0, 2, 3);
    CHECK(manager().changesPending(), "noted at once");
    tellRemoved(0, mask(10, {0, 1, 5}), 10, 7);
    EXPECT("nothing reaches a panel inside a callback", {"edited A", "browser asked", "edited A", "browser asked"});
    pump();
    CHECK(!manager().changesPending(), "taken");
    EXPECT("one flush for both", {"one: changes A(moves) +2..5,7>10 -0..2,5..6,10>7;"});

    const uint64_t mark = profileLayouts().setMark(refAt(0));
    tellReordered(0, {0, 2, 1, 3, 4, 5, 6, 7, 8, 9});
    tellModified(0, mask(10, {3, 4}), false);
    CHECK_EQ(profileLayouts().setMark(refAt(0)), mark, "neither an order nor tags move the set mark");
    pump();
    EXPECT("an order and tags", {"edited A", "browser asked", "edited A", "one: changes A(moves) %1..3,10>10 ~3..5,10>10;"});
    tellModified(0, mask(10, {9}), true);
    CHECK(profileLayouts().setMark(refAt(0)) != mark, "other tracks in their places do");
    pump();
    EXPECT("other tracks in the same places", {"edited A", "browser asked", "one: changes A(moves) ~9..10,10>10;"});
    tellReordered(0, {0, 1, 2, 3, 4, 5, 6, 7, 8, 9});
    pump();
    EXPECT("an order that moved nothing still comes", {"edited A", "browser asked", "one: changes"});
    tellAdded(1, 0, 2);
    pump();
    EXPECT("another playlist's edit is no panel's", {"edited B", "browser asked"});

    // The host's count can be behind its own event.
    fake_host::tell<Single>(Single::flag_on_items_added, [&](Single &c) {
        metadb_handle_list many;
        for (int i = 0; i < 12; i++) many.add_item(fake_host::state().playlists[0].items[0]);
        c.on_items_added(0, many, kNone);
    });
    pump();
    EXPECT("more tracks added than there are", {"one: changes A(moves) +0..12,0>12;"});

    tellTags(tracksOf(0, 0, 2), false);
    tellTags(tracksOf(0, 1, 2), true);
    pump();
    EXPECT("two rounds of tags", {"art of 2", "one: changes tags x2 with tracks"});

    const size_t active = std::exchange(fake_host::state().active, SIZE_MAX);
    fake_host::tell<Single>(Single::flag_on_items_modified, [](Single &c) { c.on_items_modified(mask(1, {0})); });
    pump();
    EXPECT("with no playlist active there is no place", {"one: changes"});
    fake_host::state().active = active;
}

void testFlushFirst() {
    g_context = "the notes first";
    SimPlaylistController *bad = makePanel("bad");
    manager().registerController(bad);
    auto run = [](const char *what, const std::function<void()> &event, const std::string &handler, const Lines &aside = {}) {
        fake_host::tell<Single>(Single::flag_on_items_modified, [](Single &c) { c.on_items_modified(mask(10, {1})); });
        const size_t before = g_log.size();
        event();
        CHECK(Lines(g_log.begin() + (ptrdiff_t)before, g_log.end()) == aside, "what is asked at once");
        g_log.clear();
        pump();
        Lines got = taken();
        // The registry keeps no order.
        const std::string notes = "changes A ~1..2,10>10;";
        Lines panels, all;
        for (size_t i = 0; i < got.size(); i++) {
            if (got[i].ends_with("Callback handler failed: broken")) {
                CHECK(i > 0 && got[i - 1].starts_with("bad: "), "said right after it");
            } else {
                all.push_back(got[i]);
            }
        }
        CHECK_EQ(all.size(), 4, what);
        if (all.size() != 4) return;
        auto both = [&](size_t at, const std::string &line) {
            return (all[at] == "one: " + line && all[at + 1] == "bad: " + line) || (all[at] == "bad: " + line && all[at + 1] == "one: " + line);
        };
        CHECK(both(0, notes), "each panel has the notes, whichever fails");
        CHECK(both(2, handler), what);
        CHECK_EQ(got.size(), 6, "each failure said once");
    };
    run("a switch", [] { tellSwitch(0); }, "switched", {"status asked"});
    run("the selection", [] { tellSelection(0); }, "selection -");
    run("the focus", [] { tellFocus(0, SIZE_MAX, 4); }, "focus -1>4 -");
    run("no focus", [] { tellFocus(0, 4, SIZE_MAX); }, "focus 4>-1 -");
    run("a new track", [] { playback().on_playback_new_track(nullptr); }, "new track", {"builder waits"});
    run("a stop", [] { playback().on_playback_stop(play_control::stop_reason_user); }, "stopped");
    run("the queue", [] { queueCallback().on_changed(playback_queue_callback::changed_user_added); }, "queue");
    run("a playlist made", [] { fake_host::tell<Every>(Every::flag_on_playlist_created, [](Every &c) { c.on_playlist_created(2, "", 0); }); },
        "set changed", {"status asked", "browser asked"});
    run("playlists gone",
        [] { fake_host::tell<Every>(Every::flag_on_playlists_removed, [](Every &c) { c.on_playlists_removed(kNone, 3, 2); }); },
        "set changed", {"status asked", "browser asked"});
    run("playlists moved",
        [] { fake_host::tell<Every>(Every::flag_on_playlists_reorder, [](Every &c) { c.on_playlists_reorder(nullptr, 0); }); },
        "set changed", {"status asked"});

    fake_host::tell<Single>(Single::flag_on_items_modified, [](Single &c) { c.on_items_modified(mask(10, {1})); });
    manager().flushPendingNow();
    CHECK(!manager().changesPending(), "a flush asked for is at once");
    CHECK_EQ(taken().size(), 3, "for each panel");
    pump();
    EXPECT("the hop then finds nothing", {});
    manager().unregisterController(bad);
}

void testBound(SimPlaylistController *one) {
    g_context = "bound";
    SimPlaylistController *other = makePanel("other");
    const PlaylistRef a = refAt(0), b = refAt(1), c = refAt(2);
    manager().setWatched(one, b);
    manager().setWatched(other, b);
    manager().setWatched(other, b);
    CHECK_EQ(fake_host::callbacks<Every>.size(), 2, "one callback for both");
    CHECK_EQ(fake_host::callbacks<Every>[1].flags,
             Every::flag_on_items_added | Every::flag_on_items_reordered | Every::flag_on_items_removed | Every::flag_on_items_modified |
                 Every::flag_on_items_replaced | Every::flag_on_items_selection_change | Every::flag_on_item_focus_change |
                 Every::flag_on_playlist_renamed,
             "what it asks for");
    CHECK(manager().isWatched(b) && !manager().isWatched(a), "which is watched");
    manager().setWatched(one, c);
    CHECK(manager().isWatched(b) && manager().isWatched(c), "one of two went on");
    manager().setWatched(other, std::nullopt);
    CHECK(!manager().isWatched(b), "and the other stopped");
    manager().setWatched(one, b);
    CHECK(manager().isWatched(b) && !manager().isWatched(c), "back");
    taken();

    tellRemoved(1, mask(4, {0}), 4, 3);
    tellAdded(1, 1, 2);
    tellModified(1, mask(5, {2}), false);
    tellModified(1, mask(5, {3}), true);
    taken();
    pump();
    EXPECT("a watched playlist's edits", {"one: changes B(bound)(moves) -0..1,4>3 +1..3,3>5 ~2..4,5>5;"});
    tellReordered(1, {1, 0, 2, 3, 4});
    taken();
    pump();
    EXPECT("an order over much of it is all of it", {"one: changes B(bound)(moves) all;"});
    tellModified(2, mask(4, {0}), false);
    taken();
    pump();
    EXPECT("not one nobody shows", {});
    tellModified(0, mask(10, {0}), false);
    tellModified(1, mask(5, {0}), false);
    tellTags(tracksOf(1, 0, 1), true);
    taken();
    pump();
    EXPECT("beside the active one's", {"one: changes A ~0..1,10>10; B(bound) ~0..1,5>5; tags x1 with tracks"});

    tellSelection(1);
    tellFocus(1, SIZE_MAX, 2);
    tellSelection(0);
    tellFocus(0, 1, 2);
    tellSelection(2);
    fake_host::state().active = 1;  // what was heard names the playlist of its time
    pump();
    EXPECT("selection and focus, by playlist", {"one: selection B bound", "one: focus -1>2 B bound", "one: selection A", "one: focus 1>2 A"});
    tellSelection(1);
    tellModified(1, mask(5, {0}), false);
    taken();
    pump();
    EXPECT("a watched playlist that is active is the panels' own", {"one: changes B ~0..1,5>5;", "one: selection B"});

    tellRenamed(1);
    tellRenamed(2);
    fake_host::state().active = 0;
    tellRenamed(1);
    pump();
    EXPECT("a new name, active or not", {"one: renamed B", "one: renamed B"});

    manager().setWatched(one, std::nullopt);
    CHECK_EQ(fake_host::callbacks<Every>.size(), 1, "none once nobody shows one");
    manager().registerController(other);
    manager().setWatched(other, b);
    manager().unregisterController(other);
    CHECK(!manager().isWatched(b) && fake_host::callbacks<Every>.size() == 1, "a panel's watch goes with it");
}

void testRegistry(SimPlaylistController *one) {
    g_context = "registry";
    CHECK(SimPlaylistCallbackManager_controllers().count == 1 && SimPlaylistCallbackManager_controllers()[0] == one, "who is there");
    SimPlaylistController *late = makePanel("late");
    SimPlaylistCallbackManager_registerController(late);
    SimPlaylistCallbackManager_registerController(late);
    CHECK_EQ(SimPlaylistCallbackManager_controllers().count, 2, "each once");
    tellSelection(0);
    SimPlaylistCallbackManager_unregisterController(late);
    pump();
    EXPECT("who has gone by the hop hears nothing", {"one: selection -"});
}

void testQuit(SimPlaylistController *one) {
    g_context = "quit";
    manager().setWatched(one, refAt(1));
    tellSelection(0);
    tellModified(0, mask(10, {0}), false);
    tellTags(tracksOf(0, 0, 1), true);
    taken();
    const auto alive = fake_host::tracksAlive.load();
    auto place = std::make_unique<QuitGate::Entry>(hostQuitGate().enter());
    CHECK((bool)*place, "a worker is in the host");
    // A header's sort whose answer waits for main. What it was started with goes when it is stopped.
    std::shared_ptr<void> sorting(nullptr, [](void *) { note(std::string("stop sorts") + (hostIsShuttingDown() ? "" : " early")); });
    SdkPlaylistHost lists;
    const SortJobPtr sort = lists.startSortOrder(lists.allTracks(refAt(0)), "%title%", false,
                                                 [sorting](std::optional<std::vector<size_t>>) { note("sorted"); });
    sorting.reset();
    CHECK((bool)sort && taken().empty(), "a sort is out");
    const std::weak_ptr<titleformat_object> script = TitleFormatHelper::compileWithCache("%tracknumber%");
    CHECK(!script.expired(), "a compiled pattern is kept");
    g_quitting = true;
    g_saveFails = true;
    const auto start = std::chrono::steady_clock::now();
    manager().shutdownCallbacks();
    CHECK(std::chrono::steady_clock::now() - start >= std::chrono::milliseconds(990), "it is waited for, for a second");
    EXPECT("the parts in turn", {
        "stop router", "stop kinds", "stop sorts", "stop search", "stop welcome", "stop status", "stop art", "stop builder",
        "one: store columns", "console: [SimPlaylist] Save on shutdown failed", "one: cancel detection", "one: release tracks",
        "layouts", "stop playing guard with 1+2+1", "stop library sort with 1+1+1", "stop finder open with 1+1+1",
        "console: [SimPlaylist] 1 background task(s) still running at quit"});
    place.reset();
    CHECK(fake_host::callbacks<Single>.empty() && fake_host::callbacks<Every>.empty() &&
              fake_host::callbacks<metadb_io_callback_dynamic>.empty(), "no callback is left");
    CHECK(!manager().changesPending() && fake_host::tracksAlive == alive && script.expired(), "nothing is kept");
    CHECK(!manager().isWatched(refAt(1)), "nothing is watched");
    manager().setWatched(one, refAt(1));
    CHECK(!manager().isWatched(refAt(1)) && fake_host::callbacks<Every>.empty(), "nor from here on");
    manager().onSelectionChanged();
    pump();
    EXPECT("what was asked for before and after stays away", {});

    // A save that says why, and one that works.
    @autoreleasepool {
        manager().registerController(makePanel("gone"));
    }
    g_saveFails = false;
    manager().onShutdown();
    EXPECT("a panel's quit", {"one: store columns", "one: store position", "one: cancel detection", "one: release tracks"});
    g_names[(__bridge const void *)one] = "bad";
    manager().onShutdown();
    EXPECT("a reason", {"bad: store columns", "console: [SimPlaylist] Save on shutdown failed: broken", "bad: cancel detection",
                        "bad: release tracks"});
}

}  // namespace

// A panel may be let go of only while exit() runs. Registered before the program's own statics are made, so it runs after
// what exit() destroys of them; a destroyed mutex throws.
__attribute__((constructor)) static void registerLast() {
    atexit([] {
        try {
            SimPlaylistCallbackManager_unregisterController(nil);
        } catch (const std::exception &e) {
            printf("FAIL the panels' list is gone at exit: %s\n", e.what());
            fflush(stdout);
            _Exit(1);
        }
    });
}

int main() {
    @autoreleasepool {
        addPlaylist("A", 10);
        addPlaylist("B", 5);
        addPlaylist("C", 4);
        fake_host::state().active = 0;
        fake_host::state().profile = "file:///nowhere";
        testStart();
        testNoPanels();
        SimPlaylistController *one = makePanel("one");
        manager().registerController(one);
        testNotes(one);
        testFlushFirst();
        testBound(one);
        testRegistry(one);
        testQuit(one);
    }
    TEST_MAIN_END();
}
