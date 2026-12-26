#include "HostFakes.h"
#include "album_art/HostGate.h"
#include "album_art/fb2k/AlbumFolder.h"
#include "album_art/fb2k/ArtFetch.h"
#include "album_art/fb2k/ArtPanels.h"
#include "album_art/fb2k/ArtworkGuid.h"
#include "album_art/fb2k/HostAlbum.h"
#include "album_art/fb2k/HostArt.h"

TEST(coverStates) {
    host();
    World w;
    w.art.answers = {{{}, {"file://" + kFolder + "cover.jpg"}}};
    CHECK_EQ(w.state(), "has");
    CHECK_EQ(w.art.asked, 1);
    w.art.answers = {{{}, {kSong}}};                               // in its tags
    CHECK_EQ(w.state(), "has");
    w.art.answers = {{{}, {"file://C:\\stub.png"}}};
    CHECK_EQ(w.state(), "missing");
    w.art.answers = {{{}, {}}};
    CHECK_EQ(w.state(), "missing");
    w.art.answers = {{[] { throw exception_io(); }, {}}};
    CHECK_EQ(w.state(), "unreachable");
    w.art.answers = {{{}, {}, true}};                              // where it is from, isn't known
    CHECK_EQ(w.state(), "unreachable");
}

TEST(askedTwiceBeforeItIsMissing) {
    host();
    World w;
    w.art.answers = {{kNotFound, {}}};
    CHECK_EQ(w.state(), "missing");
    CHECK_EQ(w.art.asked, 2);
    w.art.asked = 0;
    w.art.answers = {{kNotFound, {}}, {{}, {"file://" + kFolder + "cover.jpg"}}};
    CHECK_EQ(w.state(), "has");
    w.disk.there.clear();
    w.art.answers = {{kNotFound, {}}};
    CHECK_EQ(w.state(), "unreachable");
    w.disk.broken = true;
    CHECK_EQ(w.state(), "unreachable");
}

TEST(anAbortIsNoAnswer) {
    host();
    World w;
    w.abort.abort();
    bool aborted = false;
    try {
        (void)coverState(w.track(), w.abort);
    } catch (const exception_aborted&) {
        aborted = true;
    }
    CHECK(aborted);
}

TEST(drives) {
    host();
    World w;
    CHECK(driveThere(w.track(), w.abort));
    w.disk.there = {"file://C:\\Music\\Album"};                    // the file was deleted
    CHECK(driveThere(w.track(), w.abort));
    w.disk.there.clear();
    CHECK(!driveThere(w.track(), w.abort));
    w.disk.broken = true;
    CHECK(!driveThere(w.track(), w.abort));
    CHECK(driveThere(w.track("http://radio.example/x"), w.abort));
}

TEST(theFolderOfATrack) {
    host();
    World w;
    for (const char* name : {"01.flac", "._01.flac", "02.flac", "03 broken.flac", "disc.cue", "cover.jpg", "More\\04.flac"}) w.files->addFile(kFolder + name, "x");
    w.database.knows(kSong, 0, {{"ALBUM", "Record"}, {"TRACKNUMBER", "1/2"}});
    FolderFacts facts = readFolder(w.track(), *w.files, w.abort);
    CHECK(facts.listed && !facts.fromCueSheet && !facts.tooMany);
    CHECK_EQ(facts.files.size(), 3u);
    if (facts.files.size() != 3) return;
    CHECK_EQ(facts.files[0].location, kSong);
    CHECK_EQ(facts.files[0].info.album, "Record");
    CHECK_EQ(facts.files[0].number, 1);
    CHECK_EQ(facts.files[0].tracks, 1u);
    CHECK_EQ(facts.files[0].seconds, 60.0);
    CHECK_EQ(facts.files[1].info.title, "read 1");
    CHECK_EQ(facts.files[1].tracks, 3u);
    CHECK(facts.files[1].readable && !facts.files[2].readable);
    CHECK_EQ(w.inputs.opened, (Strings{"02.flac", "03 broken.flac"}));   // the database has the first

    w.database.knows(kSong, 0, {}, {{"cue_embedded", "yes"}});
    CHECK(readFolder(w.track(), *w.files, w.abort).fromCueSheet);
    CHECK(readFolder(w.track("file://" + kFolder + "disc.cue"), *w.files, w.abort).fromCueSheet);
    CHECK(!readFolder(w.track("http://radio.example/x"), *w.files, w.abort).listed);
    CHECK(!readFolder(w.track("file://C:\\Gone\\01.flac"), *w.files, w.abort).listed);
}

TEST(aFolderWithTooMany) {
    host();
    World w;
    for (int n = 0; n < 200; ++n) w.files->addFile(kFolder + std::to_string(1000 + n) + ".flac", "x");
    CHECK_EQ(readFolder(w.track(), *w.files, w.abort).files.size(), 200u);
    w.files->addFile(kFolder + "one more.flac", "x");
    w.inputs.opened.clear();
    const FolderFacts facts = readFolder(w.track(), *w.files, w.abort);
    CHECK(facts.tooMany && facts.files.empty());
    CHECK(w.inputs.opened.empty());
}

TEST(theAlbumOfASearch) {
    host();
    World w;
    for (const char* name : {"01.flac", "02.flac"}) {
        w.files->addFile(kFolder + name, "x");
        w.database.knows("file://" + kFolder + name, 0, {{"ARTIST", "Band"}, {"ALBUM", "Record"}, {"TITLE", name}, {"TRACKNUMBER", std::string(name).substr(0, 2)}});
    }
    const auto reader = makeAlbumReader(w.files);
    std::vector<std::string> answers;
    const auto read = [&](const std::string& location) {
        TrackInfo track;
        track.location = location;
        reader->read(track, [&](std::optional<AlbumFacts> album) { answers.push_back(album ? album->artist + "/" + album->album + "/" + std::to_string(album->tracks.size()) : "none"); });
    };
    read(kSong);
    CHECK(answers.empty());
    executor().runAll();
    CHECK_EQ(answers, (Strings{"Band/Record/2"}));
    read("http://radio.example/x");
    executor().runAll();
    CHECK_EQ(answers.back(), "none");

    // Only the last one answers, and none after a stop, however far it is.
    read(kSong);
    read("http://radio.example/x");
    executor().runAll();
    CHECK_EQ(answers.size(), 3u);
    CHECK_EQ(answers.back(), "none");
    read(kSong);
    executor().runWorkers();
    reader->stop();
    executor().runAll();
    CHECK_EQ(answers.size(), 3u);

    w.database.knows("file://" + kFolder + "02.flac", 0, {{"ARTIST", "Band"}, {"ALBUM", "Another"}});
    read(kSong);
    executor().runAll();
    CHECK_EQ(answers.back(), "none");
}

namespace {
struct Panel final : ArtPanel {
    metadb_handle_ptr track;
    int refreshed = 0, drives = 0;
    void trackSourceChanged() override {}
    void playingTrackInfoChanged() override {}
    void tracksChanged(metadb_handle_list_cref) override {}
    void artChanged(metadb_handle_list_cref tracks) override { refreshed += metadb_handle_list_helper::bsearch_by_pointer(tracks, track) < tracks.get_count(); }
    void drivesChanged() override { ++drives; }
    void releaseTracksForQuit() override {}
};
}  // namespace

TEST(afterASave) {
    host();
    World w;
    for (const char* name : {"01.flac", "02.flac", "disc.cue", "new.flac"}) w.files->addFile(kFolder + name, "x");
    w.database.knows(kSong, 0, {});
    for (const unsigned n : {1u, 2u}) w.database.knows("file://" + kFolder + "02.flac", n, {});
    w.database.knows("file://" + kFolder + "disc.cue", 1, {});
    const auto own = std::make_shared<Panel>(), beside = std::make_shared<Panel>(), other = std::make_shared<Panel>();
    own->track = w.track();
    beside->track = w.database.at_("file://" + kFolder + "02.flac", 2);
    other->track = w.track("file://C:\\Music\\Other\\01.flac");
    for (const auto& panel : {own, beside, other}) ArtPanels::instance().add(panel);
    const auto art = makeArtHost(w.files);
    std::vector<std::vector<ShownInstead>> answers;
    const auto answered = [&](std::vector<ShownInstead> a) { answers.push_back(std::move(a)); };

    TrackInfo track;
    track.location = kSong;
    track.file = kFolder + "01.flac";
    art->artSaved(track, {}, answered);                            // only into its tags
    CHECK_EQ(answers.size(), 1u);
    CHECK_EQ(w.refreshes.calls, (std::vector<Strings>{{"01.flac#0"}}));

    w.art.answers = {{{}, {kSong}}, {{}, {"file://" + kFolder + "back.jpg"}}};
    art->artSaved(track, {{ArtworkType::Front, kFolder + "cover.jpg"}, {ArtworkType::Back, kFolder + "back.jpg"}}, answered);
    CHECK_EQ(own->refreshed, 2);
    CHECK_EQ(answers.size(), 1u);                                  // not on the main thread
    executor().runAll();
    CHECK_EQ(answers.size(), 2u);
    CHECK((answers.back() == std::vector<ShownInstead>{{ArtworkType::Front, ""}}));
    CHECK_EQ(w.refreshes.calls.back(), (Strings{"02.flac#1", "02.flac#2", "disc.cue#1"}));   // not the one it doesn't know
    CHECK_EQ(own->refreshed, 2);
    CHECK_EQ(beside->refreshed, 1);
    CHECK_EQ(other->refreshed, 0);
    CHECK(w.inputs.opened.empty());

    ArtPanels::instance().drivesChanged();
    CHECK_EQ(other->drives, 1);

    // The quit
    const std::size_t before = w.refreshes.calls.size();
    art->artSaved(track, {{ArtworkType::Front, kFolder + "cover.jpg"}}, answered);
    hostShutdownGate().beginShutdown();
    executor().runAll();
    art->artSaved(track, {}, answered);
    ArtPanels::instance().drivesChanged();
    CHECK_EQ(answers.size(), 2u);
    CHECK_EQ(w.refreshes.calls.size(), before + 1);
    CHECK_EQ(other->drives, 1);
}
