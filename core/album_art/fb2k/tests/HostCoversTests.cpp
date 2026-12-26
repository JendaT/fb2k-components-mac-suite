#include "HostFakes.h"
#include "album_art/HostGate.h"
#include "album_art/fb2k/ArtPanels.h"
#include "album_art/fb2k/ArtworkEmbed.h"
#include "album_art/fb2k/HostAlbum.h"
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
            answers.push_back(std::string(l.cover == CoverState::Has ? "has" : l.cover == CoverState::Missing ? "missing" : "unreachable") + (l.album.oneAlbum ? " " + l.album.album.album : ""));
        });
        executor().runAll();
        return answers.empty() ? "" : answers.back();
    };
    w.art.answers = {{kNotFound, {}}};
    CHECK_EQ(look(false), "missing Record");
    CHECK_EQ(look(true), "missing");
    w.art.answers = {{{}, {"file://" + kFolder + "cover.jpg"}}};
    CHECK_EQ(look(false), "has");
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
