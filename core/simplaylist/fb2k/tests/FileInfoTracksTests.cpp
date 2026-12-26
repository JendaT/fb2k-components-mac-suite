//
//  FileInfoTracksTests.cpp
//  foo_simplaylist_mac
//
//  A File Info panel's tracks at the quit: exit() comes after foobar2000 has shut down, and the panel may stay until then.
//

#include "FakePlaylists.h"
#include "common/tests/Check.h"
#include "common/tests/Fakes.h"
#include "simplaylist/fb2k/FileInfoTracks.h"

using namespace jl;
using namespace jl::simplaylist;
using namespace jl::simplaylist::fileinfo;

namespace {

struct FakeSelection : ui_selection_manager_v2 {
    inline static metadb_handle_list selected;
    inline static std::vector<ui_selection_callback *> heard;

    void get_selection(metadb_handle_list_ref out) override { out = selected; }
    void get_selection(metadb_handle_list_ref out, t_uint32) override { out = selected; }
    void register_callback(ui_selection_callback *callback) override { heard.push_back(callback); }
    void register_callback(ui_selection_callback *callback, t_uint32) override { heard.push_back(callback); }
    void unregister_callback(ui_selection_callback *callback) override { std::erase(heard, callback); }
    ui_selection_holder::ptr acquire() override { unasked(); }
    GUID get_selection_type() override { unasked(); }
    GUID get_selection_type(t_uint32) override { unasked(); }
};

struct FakePlayCallbacks : play_callback_manager {
    inline static std::vector<play_callback *> heard;
    void register_callback(play_callback *callback, unsigned, bool) override { heard.push_back(callback); }
    void unregister_callback(play_callback *callback) override { std::erase(heard, callback); }
};

struct Screen final : FileInfoScreen {
    bool showing() override { return true; }
    void show(const FileInfoView &) override {}
    void setCaption(const std::string &) override {}
};

}  // namespace

TEST(theQuitReleasesTheTracks) {
    hostWithPlaylist(0);
    host().services.emplace_back(ui_selection_manager::class_guid, new service_impl_t<FakeSelection>());
    host().services.emplace_back(play_callback_manager::class_guid, new service_impl_t<FakePlayCallbacks>());
    FakeSelection::selected.add_item(trackAt("file://C:\\music\\a"));
    FakeSelection::selected.add_item(trackAt("file://C:\\music\\b"));

    ManualExecutor executor;
    Screen screen;
    HostFileInfoTracks tracks{[] { return false; }};
    FileInfoPanel panel{tracks, screen, executor, [](std::int64_t) { return std::string(); }};
    tracks.start(panel);
    CHECK(tracks.attached() && FakeSelection::heard.size() == 1 && FakePlayCallbacks::heard.size() == 1);
    tracks.guarded([&] { tracks.read({ShownSource::Selection, 0}); });   // the fake track tells nothing of itself
    CHECK(tracks.selected() == 2 && tracks.shownTrack().is_valid());

    FakeSelection::selected.remove_all();
    CHECK_EQ(FakeTrack::alive, 2);
    fileInfoQuit();
    CHECK_EQ(FakeTrack::alive, 0);
    CHECK(tracks.selected() == 0 && !tracks.attached() && FakeSelection::heard.empty() && FakePlayCallbacks::heard.empty());
    executor.runAll();
}
