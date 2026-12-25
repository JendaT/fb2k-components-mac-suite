//
//  FoobarPlaylistsTests.cpp
//  foo_plorg
//
//  What foobar2000 is asked for: names, places, selection, filters, and where the tracks of an import go.
//

#include "plorg/fb2k/FoobarPlaylists.h"

#include "common/tests/Check.h"
#include "plorg/fb2k/tests/FakeFoobar.h"

#include <algorithm>
#include <cstdint>
#include <memory>
#include <string>
#include <utility>
#include <vector>

using namespace jl::plorg;

namespace {

// An import ends when the test says so.
struct Filter : playlist_incoming_item_filter_v2 {
    Strings paths;
    t_uint32 flags = 0;
    process_locations_notify_ptr notify;
    void process_locations_async(const pfc::list_base_const_t<const char *> &urls, t_uint32 f, const char *, const char *, fb2k::hwnd_t,
                                 process_locations_notify_ptr n) override {
        paths.clear();
        for (size_t i = 0; i < urls.get_count(); i++) paths.emplace_back(urls[i]);
        flags = f;
        notify = std::move(n);
    }
    void arrive(const Strings &tracks) {
        metadb_handle_list items;
        for (const std::string &t : tracks) items.add_item(handle(t));
        notify->on_completion(items);
    }

    // Not asked for.
    bool filter_items(metadb_handle_list_cref, metadb_handle_list_ref) override { return false; }
    bool process_locations(const pfc::list_base_const_t<const char *> &, pfc::list_base_t<metadb_handle_ptr> &, bool, const char *, const char *, fb2k::hwnd_t) override {
        return false;
    }
    bool process_dropped_files(IDataObject *, pfc::list_base_t<metadb_handle_ptr> &, bool, HWND) override { return false; }
    bool process_dropped_files_check(IDataObject *) override { return false; }
    bool process_dropped_files_check_if_native(IDataObject *) override { return false; }
    IDataObject *create_dataobject(const pfc::list_base_const_t<metadb_handle_ptr> &) override { return nullptr; }
    bool process_dropped_files_check_ex(IDataObject *, DWORD *) override { return false; }
    bool process_dropped_files_delayed(dropped_files_data &, IDataObject *) override { return false; }
    void process_dropped_files_async(IDataObject *, t_uint32, HWND, process_locations_notify_ptr) override {}
};

struct Lines final : jl::Log {
    void line(std::string_view text) override { all.emplace_back(text); }
    Strings all;
};

struct Fixture {
    explicit Fixture(std::vector<Playlist> playlists) {
        (void)service<Database, metadb>();
        manager.all = std::move(playlists);
        manager.activeOne = manager.playingOne = pfc_infinite;
        manager.refuses = playback.playing = false;
        filter.paths.clear();
    }
    const Playlist &at(size_t index) const { return manager.all.at(index); }

    Manager &manager = service<Manager, playlist_manager>();
    Playback &playback = service<Playback, playback_control>();
    Filter &filter = service<Filter, playlist_incoming_item_filter>();
    std::shared_ptr<Lines> log = std::make_shared<Lines>();
    Strings arrived;
    std::shared_ptr<OrganizerHost> playlists = makeFoobarPlaylists({
        .log = log,
        .stored = [](const Strings &paths) {
            Strings out = paths;
            for (std::string &p : out) {
                if (p.starts_with("N:")) p = "L:" + p.substr(2);
                else if (p == "refused") p.clear();
            }
            return out;
        },
        .dropArrived = [this](const std::string &name) { arrived.push_back(name); },
    });
};

constexpr t_uint32 kNoFilter = playlist_incoming_item_filter_v2::op_flag_no_filter, kDelayUi = playlist_incoming_item_filter_v2::op_flag_delay_ui;

} // namespace

TEST(playlistsByNameAndPlace) {
    Fixture f({{"A", {"x"}, {false}}, {"B", {}, {}}});
    CHECK_EQ(f.playlists->count(), 2u);
    CHECK_EQ(f.playlists->name(1), "B");
    CHECK(f.playlists->find("B") == 1u);
    CHECK(f.playlists->find("b") == 1u);
    CHECK(!f.playlists->find("C"));
    CHECK(f.playlists->create("C") == 2u);
    CHECK(f.playlists->rename(2, std::string("D\0E", 3)));
    CHECK_EQ(f.at(2).name, "D");
    CHECK_EQ(f.playlists->trackCount(0), 1u);
    f.playlists->remove(0);
    CHECK_EQ(f.at(0).name, "B");
    f.manager.refuses = true;
    CHECK(!f.playlists->create("E"));
}

TEST(activeAndPlaying) {
    Fixture f({{"A", {}, {}}, {"B", {}, {}}});
    CHECK(!f.playlists->active());
    f.playlists->activate(1);
    CHECK(f.playlists->active() == 1u);
    f.manager.playingOne = 0;
    CHECK(!f.playlists->playing());  // foobar2000 keeps the last one while stopped
    f.playback.playing = true;
    CHECK(f.playlists->playing() == 0u);
}

TEST(addedTracks) {
    Fixture f({{"A", {"old"}, {false}}});
    CHECK_EQ(f.playlists->addTracks(0, 0, {{"file://C:\\one.flac", 0}, {"file://C:\\two.flac", 3}}, false), 2u);
    CHECK_EQ(f.playlists->addTracks(0, 3, {{"file://C:\\three.flac", 0}}, true), 1u);
    CHECK(f.at(0).tracks == (Strings{"file://C:\\one.flac", "file://C:\\two.flac#3", "old", "file://C:\\three.flac"}));
    CHECK(f.at(0).selected == (std::vector<bool>{false, false, false, true}));
}

TEST(copiedTracks) {
    Fixture f({{"A", {"a", "b", "c"}, {false, false, false}}, {"B", {"d"}, {false}}});
    CHECK_EQ(f.playlists->copyTracks(0, {0, 2}, 1), 2u);
    CHECK(f.at(1).tracks == (Strings{"d", "a", "c"}));
    CHECK(f.at(1).selected == (std::vector<bool>{false, true, true}));
}

TEST(importToTheStartWithoutFilter) {
    Fixture f({{"A", {"old"}, {false}}});
    f.playlists->importTracks(0, "A", {"N:\\one.flac", "C:\\two.flac"});
    CHECK(f.filter.paths == (Strings{"L:\\one.flac", "C:\\two.flac"}));
    CHECK_EQ(f.filter.flags, kNoFilter | kDelayUi);
    CHECK_EQ(f.at(0).tracks.size(), 1u);
    f.filter.arrive({"one", "two"});
    CHECK(f.at(0).tracks == (Strings{"one", "two", "old"}));
    CHECK(f.at(0).selected == (std::vector<bool>{false, false, false}));
    CHECK(f.log->all == Strings{"Added 2 tracks to playlist: A"});
    f.filter.arrive({});
    CHECK_EQ(f.log->all.size(), 1u);
    f.filter.notify->on_aborted();
    CHECK_EQ(f.log->all.back(), "Track import aborted for playlist: A");
}

TEST(dropToTheEndByName) {
    Fixture f({{"A", {"old"}, {false}}, {"B", {}, {}}});
    CHECK(f.playlists->importDropped("A", {"C:\\one.flac", "refused"}));
    CHECK(f.filter.paths == Strings{"C:\\one.flac"});
    CHECK_EQ(f.filter.flags, kDelayUi);
    // The playlist gets another place before the tracks arrive.
    std::swap(f.manager.all[0], f.manager.all[1]);
    f.filter.arrive({"one"});
    CHECK(f.at(0).tracks.empty());
    CHECK(f.at(1).tracks == (Strings{"old", "one"}));
    CHECK(f.at(1).selected == (std::vector<bool>{false, true}));
    CHECK(f.arrived == Strings{"A"});
    CHECK(f.log->all == Strings{"Added 1 dropped tracks to playlist: A"});

    f.filter.arrive({});
    CHECK_EQ(f.log->all.back(), "Drop contained no playable tracks for playlist: A");
    f.manager.all.pop_back();
    f.filter.arrive({"one"});
    CHECK_EQ(f.log->all.back(), "Drop target playlist no longer exists: A");
    f.filter.notify->on_aborted();
    CHECK_EQ(f.log->all.back(), "Drop import aborted for playlist: A");
    CHECK_EQ(f.arrived.size(), 1u);
}

TEST(dropsWithNothingToImport) {
    Fixture f({{"A", {}, {}}});
    CHECK(!f.playlists->importDropped("A", {"refused"}));
    CHECK(!f.playlists->importDropped("", {"C:\\one.flac"}));
    CHECK(f.filter.paths.empty());
}
