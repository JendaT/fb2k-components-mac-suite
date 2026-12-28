#include "playlist_tabs/fb2k/SdkPlaylists.h"
#include "common/tests/Check.h"
#include "playlist_tabs/fb2k/tests/FakeFoobar.h"
using namespace jl;
using namespace jl::playlist_tabs;

namespace {

struct ListLog final : Log {
    Strings lines;
    void line(std::string_view text) override { lines.emplace_back(text); }
};

// Two playlists, Rock (active) and Jazz, with the fake services reset.
struct World {
    Manager& manager = service<Manager, playlist_manager>();
    Playback& playback = service<Playback, playback_control>();
    Autoplaylists& autoplaylists = service<Autoplaylists, autoplaylist_manager>();
    FileReader& reader = service<FileReader, playlist_incoming_item_filter>();
    std::shared_ptr<ListLog> log = std::make_shared<ListLog>();
    std::shared_ptr<Playlists> playlists = makeSdkPlaylists(log);

    World() {
        service<Database, metadb>();
        service<Queries, search_filter_manager>();
        manager.all = {{.name = "Rock", .tracks = {"file:///a.mp3", "file:///b.mp3"}}, {.name = "Jazz"}};
        manager.bin.clear();
        manager.undo.clear();
        manager.active = 0;
        manager.playing = pfc::infinite_size;
        manager.refusesPlaylists = manager.refusesTracks = false;
        playback.playing = false;
        autoplaylists.clients.clear();
        autoplaylists.added.clear();
        autoplaylists.broken = false;
        reader.asked.clear();
        reader.notify.release();
    }
    std::string id(size_t i) { return playlists->list()->tabs.at(i).id; }
    Strings names() {
        Strings out;
        for (const Playlist& playlist : manager.all) out.push_back(playlist.name);
        return out;
    }
};

}  // namespace

TEST(listHasNamesActiveAndPlaying) {
    World w;
    w.manager.playing = 1;
    auto list = *w.playlists->list();
    CHECK_EQ(list.tabs.size(), 2u);
    CHECK_EQ(list.tabs[1].name, "Jazz");
    CHECK_EQ(list.active, list.tabs[0].id);
    CHECK_EQ(list.playing, "");                                    // foobar2000 keeps the playlist after a stop
    w.playback.playing = true;
    CHECK_EQ(w.playlists->list()->playing, list.tabs[1].id);
    w.manager.active = pfc::infinite_size;
    CHECK_EQ(w.playlists->list()->active, "");
}

TEST(locksAreRead) {
    World w;
    w.manager.all[0].lock = playlist_lock::filter_rename | playlist_lock::filter_add;
    w.manager.all[1].lock = playlist_lock::filter_remove_playlist;
    const auto tabs = w.playlists->list()->tabs;
    CHECK(!tabs[0].canRename && !tabs[0].canAdd && tabs[0].canDelete);
    CHECK(tabs[1].canRename && tabs[1].canAdd && !tabs[1].canDelete);
}

TEST(idStaysWhenPlaylistsAreMoved) {
    World w;
    const std::string rock = w.id(0);
    w.playlists->reorder({1, 0});
    CHECK((w.names() == Strings{"Jazz", "Rock"}));
    CHECK_EQ(w.id(1), rock);
    w.playlists->rename(rock, "Hard Rock");
    w.playlists->activate(rock);
    CHECK((w.names() == Strings{"Jazz", "Hard Rock"}));
    CHECK_EQ(w.manager.active, 1u);
    CHECK_EQ(*w.playlists->trackCount(rock), 2u);
    w.playlists->reorder({0});                                     // an order for another number of playlists
    CHECK((w.names() == Strings{"Jazz", "Hard Rock"}));
}

TEST(deletedPlaylistOrWrongIdDoesNothing) {
    World w;
    const std::string rock = w.id(0);
    w.playlists->remove(rock);
    for (const std::string& id : {rock, std::string("text"), std::string()}) {
        CHECK(!w.playlists->trackCount(id));
        w.playlists->rename(id, "X");
        w.playlists->activate(id);
        w.playlists->duplicate(id, "X");
        w.playlists->remove(id);
        w.playlists->showProperties(id);
    }
    CHECK(w.names() == Strings{"Jazz"});
}

TEST(removingTheActivePlaylistActivatesAnother) {
    World w;
    w.playlists->remove(w.id(0));
    CHECK_EQ(w.manager.active, 0u);
    const auto deleted = w.playlists->deleted();
    CHECK_EQ(deleted.size(), 1u);
    CHECK_EQ(deleted[0].name, "Rock");
    w.playlists->restore(deleted[0].id);
    CHECK((w.names() == Strings{"Jazz", "Rock"}));
}

TEST(createAndDuplicate) {
    World w;
    w.playlists->createAndActivate();
    CHECK_EQ(w.manager.active, 2u);
    w.playlists->duplicate(w.id(0), "Rock copy");
    CHECK((w.names() == Strings{"Rock", "Rock copy", "Jazz", "New Playlist"}));
    CHECK(w.manager.all[1].tracks == w.manager.all[0].tracks);
    CHECK_EQ(w.manager.active, 1u);
    CHECK(w.log->lines.empty());

    w.manager.refusesPlaylists = true;
    w.playlists->createAndActivate();
    w.playlists->duplicate(w.id(0), "X");
    CHECK_EQ(w.manager.all.size(), 4u);
    CHECK_EQ(w.log->lines.size(), 2u);
}

TEST(rowsAreCopiedInTheirOrder) {
    World w;
    CHECK(w.playlists->addRows(w.id(1), {.playlist = 0, .rows = {1, 99, 0, std::uint64_t(-1)}}));   // two don't exist
    CHECK((w.manager.all[1].tracks == Strings{"file:///b.mp3", "file:///a.mp3"}));
    CHECK(w.manager.undo == Strings{"Jazz"});
    CHECK(w.playlists->addRows(w.id(1), {.rows = {0}}));           // no playlist: the active one
    CHECK_EQ(w.manager.all[1].tracks.size(), 3u);
}

TEST(rowsOfTheSameOrOfNoPlaylistAreNotAdded) {
    World w;
    CHECK(!w.playlists->addRows(w.id(0), {.playlist = 0, .rows = {0}}));
    CHECK(!w.playlists->addRows(w.id(1), {.playlist = 7, .rows = {0}}));
    CHECK(!w.playlists->addRows(w.id(1), {.playlist = std::uint64_t(-1), .rows = {0}}));
    CHECK(w.manager.all[1].tracks.empty() && w.manager.undo.empty());
}

TEST(tracksKeepTheirSubsong) {
    World w;
    CHECK(w.playlists->addTracks(w.id(1), {{.location = "file:///disc.cue", .subsong = 3}}));
    CHECK(w.manager.all[1].tracks == Strings{"file:///disc.cue#3"});
    w.manager.refusesTracks = true;
    CHECK(!w.playlists->addTracks(w.id(1), {{.location = "file:///c.mp3"}}));
    CHECK(w.log->lines == Strings{"Tracks not added: foobar2000 refused them"});
}

TEST(filesGoToTheirPlaylistAlsoIfItMovedMeanwhile) {
    World w;
    CHECK(w.playlists->addPlaces(w.id(1), {"/music"}));
    CHECK(w.reader.asked == Strings{"/music"});
    CHECK(w.manager.all[1].tracks.empty());
    w.playlists->reorder({1, 0});
    w.reader.finish({"file:///music/c.mp3"});
    CHECK(w.manager.all[0].tracks == Strings{"file:///music/c.mp3"});
    CHECK(w.log->lines.empty());
}

TEST(filesThatCannotBeAddedAreLogged) {
    World w;
    w.playlists->addPlaces(w.id(1), {"/text.txt"});
    w.reader.finish({});
    w.reader.notify->on_aborted();
    w.playlists->remove(w.id(1));
    w.reader.finish({"file:///c.mp3"});
    CHECK((w.log->lines == Strings{"Tracks not added: nothing playable was dropped", "Tracks not added: reading the files was cancelled",
                                   "Tracks not added: the playlist was deleted"}));
    CHECK_EQ(w.manager.all[0].tracks.size(), 2u);
}

TEST(autoplaylistIsCreatedAndActivated) {
    World w;
    CHECK(w.playlists->createAutoplaylist({.name = "Best", .query = "%rating% IS 5", .sort = "%date%"}));
    CHECK((w.names() == Strings{"Rock", "Jazz", "Best"}));
    CHECK(w.autoplaylists.added == Strings{"%rating% IS 5|%date%"});
    CHECK_EQ(w.manager.active, 2u);
}

TEST(failedAutoplaylistLeavesNoPlaylist) {
    World w;
    const Status wrong = w.playlists->createAutoplaylist({.name = "X", .query = "wrong"});
    CHECK(!wrong);
    CHECK_EQ(wrong.error().message, "Bad query");
    w.autoplaylists.broken = true;
    CHECK(!w.playlists->createAutoplaylist({.name = "X", .query = "fine"}));
    w.autoplaylists.broken = false;
    w.manager.refusesPlaylists = true;
    CHECK(!w.playlists->createAutoplaylist({.name = "X", .query = "fine"}));
    CHECK((w.names() == Strings{"Rock", "Jazz"}));
    CHECK_EQ(w.manager.active, 0u);
    CHECK_EQ(w.log->lines.size(), 3u);
}

TEST(propertiesOnlyIfTheAutoplaylistHasADialog) {
    World w;
    auto& with = w.autoplaylists.clients[0] = new service_impl_t<AutoplaylistClient>();
    auto& without = w.autoplaylists.clients[1] = new service_impl_t<AutoplaylistClient>();
    without->hasDialog = false;
    const auto tabs = w.playlists->list()->tabs;
    CHECK(tabs[0].hasProperties && !tabs[1].hasProperties);
    w.playlists->showProperties(tabs[0].id);
    w.playlists->showProperties(tabs[1].id);
    CHECK_EQ(with->shown, 1);
    CHECK_EQ(without->shown, 0);
    w.autoplaylists.broken = true;
    CHECK(!w.playlists->list()->tabs[0].hasProperties);
    CHECK(!w.log->lines.empty());
}

TEST(callbacksNotifyThePanels) {
    World w;
    int notified = 0;
    const auto token = playlistChanges().add([&] { notified++; });
    const auto playlists = registered<playlist_callback_static>();
    const auto playback = registered<play_callback_static>();
    CHECK(playlists.is_valid() && playback.is_valid());
    if (!playlists.is_valid() || !playback.is_valid()) return;
    playlists->on_playlist_activate(0, 1);
    playlists->on_playlist_created(2, "X", 1);
    playlists->on_playlists_reorder(nullptr, 0);
    playlists->on_playlists_removed(pfc::bit_array_false(), 2, 1);
    playlists->on_playlist_renamed(0, "X", 1);
    playlists->on_playlist_locked(0, true);
    CHECK_EQ(notified, 6);
    playback->on_playback_new_track({});
    playback->on_playback_stop(playback_control::stop_reason_user);
    CHECK_EQ(notified, 8);
}
