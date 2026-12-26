//
//  PanelCallbacksTests.cpp
//  foo_simplaylist_mac
//
//  The panels' callbacks on foobar2000's SDK: what is registered, that an event reaches a panel, and the quit. The Mac's
//  Tests/PlaylistCallbacksTests.mm goes through every event.
//

#include "FakePlaylists.h"
#include "common/tests/Check.h"
#include "common/tests/Fakes.h"
#include "simplaylist/fb2k/PanelCallbacks.h"

using namespace jl;
using namespace jl::simplaylist;

namespace {

using Lines = std::vector<std::string>;
Lines g_log;
void note(const std::string &line) { g_log.push_back(line); }
Lines said() { return std::exchange(g_log, {}); }

struct Panel final : EventPanel {
    void playlistSwitched() override { note("switched"); }
    void playlistSetChanged() override { note("set changed"); }
    void changesCame(const PlaylistChangesPtr &changes, const ChangedTracksPtr &tracks) override {
        std::string line = "changes";
        for (const PlaylistDelta &delta : changes->deltas) {
            for (const PlaylistEdit &edit : delta.edits) {
                line += (delta.bound ? " bound " : " ") + std::to_string(edit.oldCount) + ">" + std::to_string(edit.newCount);
            }
        }
        note(line + (tracks ? ", tags of " + std::to_string(tracks->count()) : ""));
    }
    void selectionChanged(const std::optional<PlaylistRef> &, bool bound) override { note(bound ? "selection bound" : "selection"); }
    void focusChanged(std::optional<size_t> from, std::optional<size_t> to, const std::optional<PlaylistRef> &, bool) override {
        note("focus " + (from ? std::to_string(*from) : "-") + ">" + (to ? std::to_string(*to) : "-"));
    }
    void playlistRenamed(const PlaylistRef &) override { note("renamed"); }
    void newTrack() override { note("new track"); }
    void playbackStopped() override { note("stopped"); }
    void queueChanged() override { note("queue"); }
    void saveForQuit() override { note("save"); }
    void stopForQuit() override { note("stop"); }
};

struct Panels final : EventPanels {
    std::shared_ptr<EventPanel> panel = std::make_shared<Panel>();
    bool any() override { return true; }
    std::vector<std::shared_ptr<EventPanel>> all() override { return {panel}; }
};

struct Parts final : PanelCallbackParts {
    ShutdownGate &closing;
    explicit Parts(ShutdownGate &gate) : closing(gate) {}

    void artMayHaveChanged(metadb_handle_list_cref tracks) override { note("art of " + std::to_string(tracks.get_count())); }
    void browserMayHaveChanged() override {}
    void panelsMoved() override {}
    void playbackActivity() override { note("activity"); }
    void startPlayingGuard() override { note("start playing guard"); }
    void startLibrarySort() override { note("start library sort"); }
    void startFinderOpen() override { note("start finder open"); }
    void startRouter() override { note("start router"); }
    void startKinds() override { note("start kinds"); }
    void stopRouter() override { note("stop router"); }
    void stopKinds() override { note("stop kinds"); }
    void closeGate() override { closing.beginShutdown(), note("close gate"); }
    void stopSorts() override { note("stop sorts"); }
    void stopSearch() override { note("stop search"); }
    void stopWelcome() override { note("stop welcome"); }
    void stopStatus() override { note("stop status"); }
    void stopArt() override { note("stop art"); }
    void stopBuilder() override { note("stop builder"); }
    void flushLayouts() override { note("flush layouts"); }
    void stopPlayingGuard() override { note("stop playing guard, every " + std::to_string(FakePlaylists::every.size())); }
    void stopLibrarySort() override { note("stop library sort, every " + std::to_string(FakePlaylists::every.size())); }
    void stopFinderOpen() override { note("stop finder open, single " + std::to_string(FakePlaylists::single.size())); }
    size_t waitForWorkers(Millis limit) override {
        note("wait " + std::to_string((int)limit.count()) + ", single " + std::to_string(FakePlaylists::single.size()) + ", tags " +
             std::to_string(FakeMetadbIo::heard.size()));
        return 2;
    }
};

struct Rig {
    std::shared_ptr<ManualExecutor> executor = std::make_shared<ManualExecutor>();
    ShutdownGate closing;
    QuitGateOf<ShutdownGate> gate{closing};
    Panels panels;
    Parts parts{closing};
    PanelCallbacksTrace trace;
    ProfileLayouts layouts{{gate, std::make_shared<MemoryFiles>(), executor, std::make_shared<ManualClock>(), [](const PlaylistRef &) {}, [] {}}};
    PlaylistNotesService notes{*executor, [](const PlaylistRef &) { return PlaylistRole::None; }};
    PanelCallbacks callbacks{{*executor, gate, panels, parts, trace, layouts, notes}};
};

// The service as foobar2000 finds it.
template <class T>
service_ptr_t<T> registered() {
    service_ptr_t<T> out;
    int found = 0;
    for (service_factory_base *f = service_factory_base::__internal__list; f; f = f->__internal__next) {
        if (f->get_class_guid() != T::class_guid) continue;
        service_ptr made;
        f->instance_create(made);
        out = static_cast<T *>(made.get_ptr());
        found++;
    }
    CHECK_EQ(found, 1);
    return out;
}

}  // namespace

TEST(eventsAndQuit) {
    hostWithPlaylist(3);
    const service_ptr_t<play_callback_static> playback = registered<play_callback_static>();
    const service_ptr_t<playback_queue_callback> queue = registered<playback_queue_callback>();
    playback->on_playback_stop(play_control::stop_reason_user);
    queue->on_changed(playback_queue_callback::changed_user_added);

    Rig rig;
    rig.callbacks.start();
    CHECK((said() == Lines{"start playing guard", "start library sort", "start finder open", "start router", "start kinds"}));
    CHECK(FakePlaylists::single.size() == 1 && FakePlaylists::every.size() == 1 && FakeMetadbIo::heard.size() == 1);
    CHECK_EQ(playback->get_flags(), unsigned{play_callback::flag_on_playback_starting | play_callback::flag_on_playback_new_track |
                                             play_callback::flag_on_playback_stop});

    metadb_handle_list one;
    one.add_item(FakePlaylists::lists[0].items[2]);
    playlist_callback_single &active = *FakePlaylists::single[0].callback;
    active.on_items_added(2, one, pfc::bit_array_false());
    active.on_items_removed(pfc::bit_array_one(0), 3, 2);
    active.on_item_focus_change(SIZE_MAX, 1);
    active.on_playlist_switch();
    FakeMetadbIo::heard[0]->on_changed_sorted(one, false);
    playback->on_playback_stop(play_control::stop_reason_user);
    queue->on_changed(playback_queue_callback::changed_user_added);
    CHECK((said() == Lines{"art of 1"}));
    rig.executor->runMain();
    CHECK((said() == Lines{"changes 2>3 3>2, tags of 1", "focus ->1", "switched", "stopped", "queue"}));

    FakePlaylists::List other;
    other.guid.Data1 = 2;
    other.items = {one[0]};
    FakePlaylists::lists.push_back(other);
    rig.callbacks.watch(&rig, PlaylistRef::fromGuid(other.guid));
    CHECK_EQ(FakePlaylists::every.size(), 2);
    FakePlaylists::every[1].callback->on_items_added(1, 0, one, pfc::bit_array_false());
    FakePlaylists::every[1].callback->on_items_added(0, 0, one, pfc::bit_array_false());
    rig.executor->runMain();
    CHECK((said() == Lines{"changes bound 0>1"}));

    active.on_playlist_switch();
    FakeConsole::lines.clear();
    rig.callbacks.quit();
    CHECK((said() == Lines{"stop router", "stop kinds", "close gate", "stop sorts", "stop search", "stop welcome", "stop status",
                           "stop art", "stop builder", "save", "stop", "flush layouts", "stop playing guard, every 2",
                           "stop library sort, every 1", "stop finder open, single 1", "wait 1000, single 0, tags 0"}));
    CHECK((FakeConsole::lines == Lines{"[SimPlaylist] 2 background task(s) still running at quit"}));
    CHECK(FakePlaylists::every.empty());
    rig.executor->runAll();
    CHECK(said().empty());
}
