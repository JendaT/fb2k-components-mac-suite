#include "HostFakes.h"
#include "album_art/HostGate.h"
#include "album_art/fb2k/ArtPanels.h"
#include "album_art/fb2k/ArtworkEmbed.h"
#include "album_art/fb2k/CoverFallback.h"
#include "album_art/fb2k/HostAlbum.h"
#include "album_art/fb2k/HostPanel.h"
#include "common/Text.h"

namespace {

void addAlbum(World& w, MemoryFiles& files) {
    for (const char* name : {"01.flac", "02.flac"}) {
        files.addFile(kFolder + name, "x");
        w.database.knows("file://" + kFolder + name, 0, {{"ARTIST", "Band"}, {"ALBUM", "Record"}, {"TITLE", name}, {"TRACKNUMBER", std::string(name).substr(0, 2)}});
    }
}

}  // namespace

TEST(looks) {
    host();
    World w;
    addAlbum(w, *w.files);
    FolderJudge judge(w.files);
    std::vector<std::string> answers;
    const auto look = [&](bool coverOnly) {
        judge.look({kSong, 0}, coverOnly, [&](AlbumLook l) {
            answers.push_back(std::string(l.cover == CoverState::Has ? "has" : l.cover == CoverState::InTags ? "in tags" : l.cover == CoverState::Missing ? "missing" : "unreachable") + (l.album.oneAlbum ? " " + l.album.album.album : ""));
        });
        executor().runAll();
        return answers.empty() ? "" : answers.back();
    };
    w.art.answers = {{kNotFound, {}}};
    CHECK_EQ(look(false), "missing Record");
    CHECK_EQ(look(true), "missing");
    w.art.answers = {{{}, {"file://" + kFolder + "cover.jpg"}}};
    CHECK_EQ(look(false), "has");
    w.art.answers = {{{}, {kSong}}};
    CHECK_EQ(look(false), "in tags");
    w.art.answers = {{[] { throw exception_io(); }, {}}};
    CHECK_EQ(look(false), "unreachable");
    answers.clear();
    judge.look({kSong, 0}, true, [&](AlbumLook) { answers.push_back("late"); });
    judge.stop();
    executor().runAll();
    CHECK(answers.empty());
}

TEST(drivenByPlayback) {
    host();
    World w;
    addAlbum(w, *coverFiles);
    startCovers();
    executor().runAll();
    w.art.answers = {{kNotFound, {}}};
    ArtPanels::instance().playingTrack(w.track());
    executor().advance(Millis(10000));
    executor().runAll();
    CHECK_EQ(albumNote(w.track()).line, "");                       // off
    CHECK_EQ(w.art.asked, 0);

    coverSettings->setInt("foo_jl_album_art.auto.mode", 2);
    ArtPanels::instance().playingTrack(w.track());
    executor().advance(Millis(10000));
    executor().runAll();
    CHECK_EQ(albumNote(w.track("file://" + kFolder + "02.flac")).line, "No source to ask. See Automatic Covers...");
    CHECK_EQ(albumNote(w.track("file://C:\\Music\\Other\\01.flac")).line, "");
}

TEST(undoFromTheMenu) {
    host();
    World w;
    CHECK(albumNote(w.track()).undo.empty());
    undoSavedCover(w.track());                                     // nothing to undo
    executor().runAll();
    CHECK_EQ(coverPrompts->asked, "");

    coverFiles->addFile(kFolder + "cover.jpg", "new");
    TrackInfo track;
    track.location = kSong;
    Picture p;
    p.bytes = std::make_shared<const Bytes>(Bytes{'n', 'e', 'w'});
    const SavedCover saved = savedCoverOf(track, {}, p, {.path = kFolder + "cover.jpg"}, SavedBy::Hand, {});
    CHECK_EQ(fileOf(saved).value_or("-"), kFolder + "cover.jpg");
    artWrites().post([&](WriteGate::Turn&) { CHECK(coverLog()->add(saved)); });
    executor().runAll();
    CHECK_EQ(albumNote(w.track()).undo, "cover.jpg");
    undoSavedCover(w.track());
    executor().runAll();
    CHECK_EQ(coverPrompts->asked, "This drive has no Trash. Delete cover.jpg?");
    CHECK(coverFiles->exists(kFolder + "cover.jpg"));
}

TEST(selectedAlbums) {
    host();
    World w;
    addAlbum(w, *coverFiles);
    coverFiles->remove(kFolder + "cover.jpg");
    coverSettings->setInt("foo_jl_album_art.auto.mode", 0);
    coverSources = {"none"};
    w.art.answers = {{kNotFound, {}}};
    metadb_handle_list tracks;
    for (const std::string& path : {kSong, "file://" + kFolder + "02.flac", std::string("http://radio/x")}) tracks.add_item(w.track(path));
    findCoversOf(tracks);
    CHECK_EQ(coverPrompts->asked, "Covers are saved to the album folders. Nothing is replaced.");
    coverPrompts->answer(0);
    CHECK_EQ(autoCovers().selected(), "0 of 1, 0 saved");
    executor().runAll();
    CHECK_EQ(coverPrompts->asked.substr(0, coverPrompts->asked.find('\n')), "1 had no certain match.");
    CHECK(w.playlists.all.size() == 1);
    coverPrompts->answer(1);
    CHECK(w.playlists.all.size() == 2 && w.playlists.active == 1);
    CHECK_EQ(w.playlists.all.back().first, "No Certain Cover");
    CHECK_EQ(jl::text::join(w.playlists.all.back().second, ";"), kSong);
}

TEST(shownWithoutSaving) {
    host();
    World w;
    addAlbum(w, *coverFiles);
    startCovers();
    executor().runAll();
    const std::string second = "file://" + kFolder + "02.flac";
    const auto front = pfc::list_single_ref_t<GUID>(album_art_ids::cover_front), back = pfc::list_single_ref_t<GUID>(album_art_ids::cover_back);
    const auto shows = [&](const std::string& path, const pfc::list_base_const_t<GUID>& types) -> std::string {
        metadb_handle_list tracks;
        tracks.add_item(w.track(path));
        try {
            const auto extractor = openShownCover(tracks, types);
            CHECK_EQ(extractor->query_paths(album_art_ids::cover_front, w.abort)->get_count(), 0u);
            bool other = true;
            try { extractor->query(album_art_ids::disc, w.abort); } catch (const exception_album_art_not_found&) { other = false; }
            CHECK(!other);
            const album_art_data_ptr data = extractor->query(album_art_ids::cover_front, w.abort);
            return {static_cast<const char*>(data->data()), data->size()};
        } catch (const exception_album_art_not_found&) {
            return "none";
        }
    };
    const auto changeMode = [&](int mode) {
        coverSettings->setInt("foo_jl_album_art.auto.mode", mode);
        w.refreshes.calls.clear();
        artSettingsChanged().notify();
        return w.refreshes.calls.size();
    };
    changeMode(1);
    Picture p;
    p.bytes = std::make_shared<const Bytes>(Bytes{'p', 'i', 'c'});
    artWrites().post([&](WriteGate::Turn&) {
        const std::string folder = siblingOf(kSong, "");
        CHECK(coverCache()->add({.location = kSong, .key = albumKey(folder, "Record"), .album = "Record", .source = "TIDAL"}, p));
    });
    executor().runAll();
    CHECK_EQ(shows(kSong, front), "pic");
    CHECK_EQ(shows(second, front), "pic");                         // the same album
    CHECK_EQ(shows(kSong, back), "none");
    CHECK_EQ(shows("file://" + kFolder + "03.flac", front), "none");   // its tags are unknown
    CHECK_EQ(changeMode(2), 0u);
    CHECK_EQ(changeMode(0), 1u);                                   // what showed it looks again
    CHECK_EQ(shows(kSong, front), "none");
    CHECK_EQ(changeMode(1), 1u);

    ArtPanels::instance().playingTrack(w.track(second));
    w.refreshes.calls.clear();
    clearShownCovers();
    executor().runAll();
    CHECK(w.refreshes.calls == std::vector<Strings>({{"01.flac#0", "02.flac#0"}}));   // one track of each album, and the one that plays
    CHECK(shows(kSong, front) == "none" && coverCache()->size() == 0);
    ArtPanels::instance().playingTrack({});
    executor().runAll();
}

TEST(quit) {
    host();
    World w;
    hostShutdownGate().beginShutdown();
    autoCovers().quit();
    w.art.asked = 0;
    ArtPanels::instance().playingTrack(w.track());
    executor().advance(Millis(20000));
    executor().runAll();
    CHECK_EQ(w.art.asked, 0);
    coverPrompts->asked.clear();
    metadb_handle_list tracks;
    tracks.add_item(w.track());
    findCoversOf(tracks);
    coverPrompts->answer(1);                                       // the question of before
    CHECK(coverPrompts->asked.empty() && w.playlists.all.size() == 1);
    artWrites().close();
}
