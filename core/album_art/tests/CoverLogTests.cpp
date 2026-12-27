#include "album_art/CoverLog.h"
#include "common/tests/Check.h"
#include "PictureSamples.h"

using namespace samples;
using namespace std::chrono_literals;

namespace {

const std::string kFile = "/profile/foo_jl_album_art/covers.json";

TrackInfo track(const std::string& location, const std::string& album = "Album") {
    TrackInfo t;
    t.albumArtist = "Artist";
    t.album = album;
    t.location = location;
    t.subsong = 3;
    return t;
}

struct Bench {
    std::shared_ptr<ManualExecutor> executor = std::make_shared<ManualExecutor>();
    std::shared_ptr<MemoryFiles> files = std::make_shared<MemoryFiles>();
    std::shared_ptr<CoverLog> log = open();
    std::shared_ptr<CoverLog> open() { return std::make_shared<CoverLog>(files, kFile, executor, path::Style::Posix); }
    WallTime now() { return executor->clock().wall(); }
    SavedCover cover(const std::string& location, RemoteType type = RemoteType::Front, SavedBy by = SavedBy::Automatic) {
        RemoteArtwork art;
        art.type = type;
        art.sourceName = "TIDAL";
        art.match.level = MatchLevel::Proved;
        Picture p;
        p.bytes = shared("picture");
        p.pixels = {1400, 1300};
        return savedCoverOf(track(location), art, p, {.path = "/Volumes/music/Album/cover.jpg", .moved = {{"/Volumes/music/Album/cover.png", "/T/cover.png", true}, {"/Volumes/music/Album/folder.jpg", "/Volumes/music/Album/old-folder.jpg"}}},
                            by, now(), path::Style::Posix);
    }
};

TEST(keptOverAStart) {
    Bench b;
    CHECK(b.log->add(b.cover("mac-volume://ID/Album/01.flac")));
    CHECK(b.log->noteTried("k", {b.now(), {"caa", "deezer"}, 500}));
    CHECK(b.files->wasFlushed(kFile));
    const auto again = b.open();
    CHECK(again->saved().empty());
    CHECK(again->load());
    const SavedCover c = again->saved().at(0), was = b.log->saved().at(0);
    CHECK(c.id == was.id && !c.id.empty() && c.location == "mac-volume://ID/Album/01.flac" && c.subsong == 3 && c.artist == "Artist" && c.album == "Album");
    CHECK(c.file == "cover.jpg" && c.size == 7 && c.hash == hexLower(sha256(bytes("picture"))) && c.pixels == Size{1400, 1300} && c.source == "TIDAL");
    CHECK(c.level == MatchLevel::Proved && c.by == SavedBy::Automatic && c.type == RemoteType::Front);
    CHECK_EQ(iso8601(c.when), iso8601(b.now()));
    CHECK_EQ(c.old.size(), 2u);
    CHECK(c.old.at(0).name == "cover.png" && c.old.at(0).now == "/T/cover.png" && c.old.at(0).trash);
    CHECK(c.old.at(1).name == "folder.jpg" && c.old.at(1).now == "old-folder.jpg" && !c.old.at(1).trash);
    CHECK_EQ(c.folder(), "mac-volume://ID/Album");
    CHECK(again->wasTried("k", {"caa"}, 500, b.now()));
    CHECK(again->undone(c.id));
    const auto third = b.open();
    CHECK(third->load());
    CHECK(third->saved().empty() && third->isLeftAlone(albumKey("mac-volume://ID/Album", "Album")));
}

TEST(finds) {
    Bench b;
    b.log->add(b.cover("mac-volume://ID/A/1.flac"));
    b.log->add(b.cover("mac-volume://ID/Bjo\xCC\x88rk/1.flac", RemoteType::Back));
    b.log->add(b.cover("mac-volume://ID/A/2.flac", RemoteType::Back, SavedBy::Hand));
    CHECK(b.log->latestIn("mac-volume://ID/A")->type == RemoteType::Back);
    CHECK(b.log->latestIn("mac-volume://ID/A", RemoteType::Front)->location == "mac-volume://ID/A/1.flac");
    CHECK(!b.log->latestIn("mac-volume://ID/Bj\xC3\xB6rk", RemoteType::Front));
    CHECK(b.log->latestIn("mac-volume://ID/Bj\xC3\xB6rk").has_value());
    CHECK(!b.log->latestIn("mac-volume://ID"));
    CHECK(b.log->find(b.log->saved().at(2).id)->location == "mac-volume://ID/A/1.flac");
    CHECK(!b.log->find("x"));
    b.log->undone(b.log->saved().at(0).id);                        // no front cover: the album may still get one
    CHECK(!b.log->isLeftAlone(albumKey("mac-volume://ID/A", "Album")));
}

TEST(onlyTheLast) {
    Bench b;
    for (int i = 0; i < 203; ++i) b.log->add(b.cover("/a/" + std::to_string(i) + "/x.flac"));
    CHECK_EQ(b.log->saved().size(), 200u);
    CHECK_EQ(b.log->saved().front().location, "/a/202/x.flac");
    CHECK_EQ(b.log->saved().back().location, "/a/3/x.flac");
}

TEST(tried) {
    Bench b;
    const WallTime then = b.now();
    b.log->noteTried("k", {then, {"caa", "itunes"}, 500});
    CHECK(b.log->wasTried("k", {"caa", "itunes"}, 500, then) && b.log->wasTried("k", {"caa"}, 1000, then + 24h * 29));
    CHECK(!b.log->wasTried("k", {"caa", "itunes", "tidal"}, 500, then));   // one more to ask
    CHECK(!b.log->wasTried("k", {"caa", "itunes"}, 300, then));
    CHECK(!b.log->wasTried("k", {"caa"}, 500, then + 24h * 30));
    CHECK(!b.log->wasTried("k", {"caa"}, 500, then - 24h * 31));   // the clock was wrong
    CHECK(!b.log->wasTried("other", {"caa"}, 500, then));
}

TEST(keys) {
    CHECK(albumKey("mac-volume://ID/A", "The Album") == albumKey("mac-volume://ID/A", "Album"));
    CHECK(albumKey("mac-volume://ID/A/CD1", "Album") != albumKey("mac-volume://ID/A/CD2", "Album"));
    CHECK(albumKey("/A", "+") != albumKey("/A", "-"));             // nothing is left of these
}

TEST(aDamagedFileIsPutAside) {
    for (const char* bad : {"{\"saved\":[", "[]", "{\"saved\":[],\"tried\":[],\"undone\":[]}", ""}) {
        Bench b;
        b.files->addFile(kFile, bad);
        b.files->addFile("/profile/foo_jl_album_art/covers-damaged.json", "older");
        CHECK(b.log->load() && b.log->usable());
        CHECK(!b.files->exists(kFile));
        CHECK_EQ(b.files->textAt("/profile/foo_jl_album_art/covers-damaged-2.json").value_or("-"), bad);
        CHECK_EQ(b.files->textAt("/profile/foo_jl_album_art/covers-damaged.json").value_or("-"), "older");
        CHECK(b.log->add(b.cover("/a/x.flac")));
        CHECK(b.open()->load());
    }
}

TEST(anUnreadableFileIsNeverWrittenOver) {
    Bench b;
    b.files->addFile(kFile, "{\"saved\":[],\"tried\":{},\"undone\":[\"k\"]}");
    b.files->setUnreachable(kFile, true);
    CHECK(!b.log->load() && !b.log->usable());
    b.files->setUnreachable(kFile, false);
    CHECK(!b.log->add(b.cover("/a/x.flac")) && !b.log->usable());
    CHECK_EQ(b.log->saved().size(), 1u);                           // known until the quit
    CHECK(b.files->textAt(kFile)->find("\"k\"") != std::string::npos && b.files->textAt(kFile)->find("x.flac") == std::string::npos);
}

TEST(aBadEntryIsLeftOut) {
    Bench b;
    b.log->add(b.cover("/a/x.flac"));
    std::string text = *b.files->textAt(kFile);
    text.replace(text.find("\"cover.jpg\""), 11, "\"../a.jpg\"");
    b.files->addFile(kFile, text);
    const auto again = b.open();
    CHECK(again->load() && again->saved().empty());
}

TEST(aFullDisk) {
    Bench b;
    b.files->setFreeSpace(3);
    CHECK(!b.log->add(b.cover("/a/x.flac")) && !b.log->usable());
    b.files->setFreeSpace(1 << 20);
    CHECK(b.log->add(b.cover("/a/y.flac")) && b.log->usable());
    CHECK_EQ(b.log->saved().size(), 2u);
}

TEST(tellsItsPages) {
    Bench b;
    int told = 0;
    const auto token = b.log->changed().add([&] { ++told; });
    b.log->add(b.cover("/a/x.flac"));
    CHECK_EQ(told, 0);                                             // on the main thread, later
    b.executor->runAll();
    CHECK(told > 0);
}

TEST(rows) {
    Bench b;
    b.log->add(b.cover("/a/x.flac"));
    b.log->add(b.cover("/b/x.flac", RemoteType::Back, SavedBy::Hand));
    const auto rows = savedRows(*b.log, FixedCalendar());
    CHECK_EQ(rows.at(0).album, "Artist - Album (cover.jpg)");
    CHECK_EQ(rows.at(0).tip, "cover.jpg, saved by you");
    CHECK_EQ(rows.at(1).album, "Artist - Album");
    CHECK_EQ(rows.at(1).tip, "cover.jpg, saved automatically");
    CHECK(rows.at(1).source == "TIDAL" && rows.at(1).size == "1400 x 1300" && rows.at(1).time == "2024-10-04" && rows.at(1).id == b.log->saved().at(1).id);
    CHECK_EQ(savedLine(b.log->saved().at(1)), "Cover saved from TIDAL, 1400 x 1300");
    CHECK_EQ(savedLine(b.log->saved().at(0)), "Back Cover saved from TIDAL, 1400 x 1300");
}

}  // namespace
