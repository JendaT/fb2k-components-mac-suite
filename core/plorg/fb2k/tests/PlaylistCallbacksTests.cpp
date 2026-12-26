//
//  PlaylistCallbacksTests.cpp
//  foo_plorg
//
//  What foobar2000's callbacks bring to PlaylistWatch and to the links; what comes of it is in WatchCasesTests.cpp.
//

#include "plorg/fb2k/PlaylistCallbacks.h"

#include "common/tests/Check.h"
#include "common/tests/Fakes.h"
#include "fb2k/SdkServices.h"
#include "plorg/fb2k/FoobarPlaylists.h"
#include "plorg/fb2k/tests/FakeFoobar.h"

#include <memory>
#include <string>

using namespace jl::plorg;

namespace {

const jl::Uuid kFirst = *jl::Uuid::parse("00112233-4455-6677-8899-AABBCCDDEEFF"), kSecond = *jl::Uuid::parse("10112233-4455-6677-8899-AABBCCDDEEFF");

struct NoFile final : TreeFile {
    std::string path() override { return ""; }
    std::optional<std::string> load() override { return "tree:\n  - playlist: \"A\"\n  - playlist: \"B\"\n"; }
    void save(const std::string &) override {}
};

struct Setup {
    Manager &manager = service<Manager, playlist_manager>();
    Playback &playback = service<Playback, playback_control>();
    std::shared_ptr<jl::SettingsStore> settings = jl::fb2kx::makeSettingsStore();
    std::shared_ptr<jl::Log> log = jl::fb2kx::makeConsoleLog("[Plorg]");
    std::shared_ptr<jl::ManualExecutor> executor = std::make_shared<jl::ManualExecutor>();
    std::shared_ptr<OrganizerHost> playlists = makeFoobarPlaylists();
    std::shared_ptr<PlaylistIds> ids = makePlaylistIds();
    PlaylistTree tree{{playlists, std::make_shared<NoFile>(), settings, log, executor}};
    PlaylistRoles roles{{tree, playlists, ids, settings, log, executor}};
    PlaylistWatch watch{{tree, roles, playlists, ids, makePlaylistPlayer(), log, executor}};
    std::string told;
    PlaylistListeners links{
        .watch = watch,
        .edited = [this](size_t playlist) { told += "edited " + std::to_string(playlist) + '\n'; },
        .replaced = [this](size_t playlist, const ReplacedItems &items) {
            told += "replaced " + std::to_string(playlist) + ' ' + items[0].m_old->get_path() + ' ' + items[0].m_new->get_path() + '\n';
        },
        .renamed = [this](size_t playlist, const std::string &name) { told += "renamed " + std::to_string(playlist) + ' ' + name + '\n'; },
        .removed = [this] { told += "removed\n"; },
    };
    decltype(PlaylistWatch::activeChanged)::Token active = watch.activeChanged.add([this](size_t index) { told += "active " + std::to_string(index) + '\n'; });
    decltype(PlaylistWatch::playingChanged)::Token playing = watch.playingChanged.add([this](const auto &name) { told += "playing " + name.value_or("nothing") + '\n'; });

    std::string turn() {
        executor->runMain();
        return std::exchange(told, "");
    }
};
Setup &setup() {
    static Setup &only = *new Setup();
    return only;
}
Setup &fresh() {
    host().store->broken = false;
    Setup &s = setup();
    listeners = &s.links;
    s.manager.withIds = true;
    s.manager.all = {{"A", {}, {}, jl::fb2kx::toGuid(kFirst)}, {"B", {}, {}, jl::fb2kx::toGuid(kSecond)}};
    s.manager.playingOne = pfc_infinite;
    s.playback.playing = false;
    s.tree.load();
    s.watch.start();
    s.turn();
    FakeConsole::lines.clear();
    return s;
}

playlist_callback_static &playlists() { return registered<playlist_callback_static>(); }
play_callback_static &player() { return registered<play_callback_static>(); }

} // namespace

TEST(flags) {
    using P = playlist_callback_static;
    CHECK_EQ(playlists().get_flags(), P::flag_on_playlist_activate | P::flag_on_playlist_created | P::flag_on_playlist_renamed | P::flag_on_playlists_removed |
                                          P::flag_on_items_added | P::flag_on_items_reordered | P::flag_on_items_removed | P::flag_on_items_replaced);
    CHECK_EQ(player().get_flags(), play_callback::flag_on_playback_new_track | play_callback::flag_on_playback_stop);
}

TEST(idsOfPlaylists) {
    Setup &s = fresh();
    CHECK(s.ids->available());
    CHECK(s.ids->at(1) == kSecond);
    CHECK(!s.ids->at(2));
    CHECK(s.ids->find(kSecond) == 1u);
    CHECK(!s.ids->find(jl::Uuid{}));
    s.manager.all[0].id = pfc::guid_null;
    CHECK(!s.ids->at(0));
    s.manager.withIds = false;
    CHECK(!s.ids->available());
    CHECK(!s.ids->at(1));
    CHECK(!s.ids->find(kSecond));
}

TEST(activated) {
    Setup &s = fresh();
    playlists().on_playlist_activate(0, 1);
    CHECK_EQ(s.told, "");  // not inside of the callback
    CHECK_EQ(s.turn(), "active 1\n");
    playlists().on_playlist_activate(1, pfc_infinite);
    CHECK_EQ(s.turn(), "");
}

TEST(createdRenamedRemoved) {
    Setup &s = fresh();
    s.manager.all.push_back({"C", {}, {}, jl::fb2kx::toGuid(jl::Uuid::random())});
    playlists().on_playlist_created(2, "Cxx", 1);  // the length counts
    s.turn();
    CHECK(s.tree.findPlaylistNamed("C") != nullptr);

    s.manager.all[1].name = "D";
    playlists().on_playlist_renamed(1, "D", 1);
    CHECK_EQ(s.told, "renamed 1 D\n");  // the links are told at once
    s.turn();
    CHECK(s.tree.findPlaylistNamed("D") != nullptr);
    CHECK(s.tree.findPlaylistNamed("B") == nullptr);

    playlists().on_playlists_removed(pfc::bit_array_false(), 3, 2);
    CHECK_EQ(s.told, "removed\n");
    s.turn();
    CHECK_EQ(FakeConsole::lines.back(), "[Plorg] Playlists removed, count changed from 3 to 2");
}

TEST(itemsForLinks) {
    Setup &s = fresh();
    playlists().on_items_added(3, 0, metadb_handle_list(), pfc::bit_array_false());
    playlists().on_items_reordered(4, nullptr, 0);
    playlists().on_items_removed(5, pfc::bit_array_false(), 1, 0);
    pfc::list_t<playlist_callback::t_on_items_replaced_entry> items;
    items.add_item({0, handle("old"), handle("new")});
    playlists().on_items_replaced(6, pfc::bit_array_false(), items);
    CHECK_EQ(s.told, "edited 3\nedited 4\nedited 5\nreplaced 6 old new\n");
    s.turn();
}

TEST(playback) {
    Setup &s = fresh();
    s.manager.playingOne = 1;
    player().on_playback_new_track(nullptr);
    CHECK_EQ(s.turn(), "playing B\n");
    player().on_playback_stop(play_control::stop_reason_starting_another);
    player().on_playback_stop(play_control::stop_reason_shutting_down);
    CHECK_EQ(s.turn(), "");
    player().on_playback_stop(play_control::stop_reason_eof);
    CHECK_EQ(s.turn(), "playing nothing\n");
    player().on_playback_stop(play_control::stop_reason_user);
    CHECK_EQ(s.turn(), "playing nothing\n");
}

TEST(exceptionsStayHere) {
    Setup &s = fresh();
    const auto renamed = s.links.renamed;
    s.links.renamed = [](size_t, const std::string &) { throw std::runtime_error("no"); };
    playlists().on_playlist_renamed(0, "X", 1);
    s.links.renamed = renamed;
    CHECK(FakeConsole::lines == Strings{"[Plorg] Exception in on_playlist_renamed: no"});
}

TEST(roleKeys) {
    Setup &s = fresh();
    { const RoleKeysWatch watch(s.roles, *s.log); }
    CHECK(FakeConsole::lines.empty());
}
