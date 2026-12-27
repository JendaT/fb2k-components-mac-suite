#include "album_art/CoverCheck.h"
#include "common/tests/Check.h"

using namespace jl;
using namespace jl::album_art;

namespace {

constexpr auto kPosix = path::Style::Posix, kWindows = path::Style::Windows;
const std::string kSong = "/Volumes/music/Artist/Album/01.flac";

HostCover picture(std::vector<std::string> paths) { return {HostCover::Answer::Picture, std::move(paths)}; }
const HostCover kNone{HostCover::Answer::None, {}}, kFailed{HostCover::Answer::Failed, {}};

std::string state(const HostCover& cover, const std::string& track = kSong, bool there = true, path::Style style = kPosix) {
    switch (coverStateOf(cover, track, [&] { return there; }, style)) {
        case CoverState::Has: return "has";
        case CoverState::InTags: return "in tags";
        case CoverState::Missing: return "missing";
        case CoverState::Unreachable: return "unreachable";
    }
    return "?";
}

}  // namespace

TEST(hasACover) {
    CHECK_EQ(state(picture({"/Volumes/music/Artist/Album/cover.jpg"})), "has");
    CHECK_EQ(state(picture({"/Volumes/music/Artist/Album/Scans/front.jpg"})), "has");
    CHECK_EQ(state(picture({"/Volumes/music/Artist/folder.jpg"})), "has");   // of a set with a folder for each disc
    CHECK_EQ(state(picture({"/stub.png", "/Volumes/music/Artist/Album/cover.jpg"})), "has");
    CHECK_EQ(state(picture({"/Volumes/Music/artist/ALBUM/cover.jpg"})), "has");
    CHECK_EQ(state(picture({"/Volumes/music/Caf\u00E9/A/cover.jpg"}), "/Volumes/music/Cafe\u0301/A/01.flac"), "has");
    CHECK_EQ(state(picture({"C:\\Music\\Album\\cover.jpg"}), "C:\\Music\\Album\\01.flac", true, kWindows), "has");
}

TEST(onlyInTheTrack) {
    CHECK_EQ(state(picture({kSong})), "in tags");
    CHECK_EQ(state(picture({"/Volumes/Music/artist/ALBUM/01.FLAC"})), "in tags");
    CHECK_EQ(state(picture({"/stub.png", kSong})), "in tags");
    CHECK_EQ(state(picture({kSong, "/Volumes/music/Artist/Album/cover.jpg"})), "has");
    CHECK_EQ(state(picture({"tidal://track/1"}), "tidal://track/1"), "in tags");
}

TEST(aMadeUpPictureIsNone) {
    CHECK_EQ(state(picture({})), "missing");
    CHECK_EQ(state(picture({}), kSong, false), "unreachable");     // a component may have it although the drive has gone
}

TEST(aGeneralPictureIsNone) {
    CHECK_EQ(state(picture({"/Users/a/Library/foobar2000-v2/stub.png"})), "missing");
    CHECK_EQ(state(picture({"/Volumes/music/Artist2/cover.jpg"})), "missing");
    CHECK_EQ(state(picture({"/Volumes/music/stub.png"})), "missing");
    CHECK_EQ(state(picture({"/Volumes/music/stub.png"}), kSong, false), "unreachable");
    // Not everything on the disk is around a track near its root
    CHECK_EQ(state(picture({"/Library/stub.png"}), "/Album/01.flac"), "missing");
    CHECK_EQ(state(picture({"/Album/cover.jpg"}), "/Album/01.flac"), "has");
    CHECK_EQ(state(picture({"C:\\stub.png"}), "C:\\Album\\01.flac", true, kWindows), "missing");
}

TEST(noAnswerIsNotNoCover) {
    CHECK_EQ(state(kNone), "missing");
    CHECK_EQ(state(kNone, kSong, false), "unreachable");
    CHECK_EQ(state(kFailed), "unreachable");
}

TEST(tracksWithoutAFolder) {
    CHECK_EQ(state(picture({"https://a.example/cover.jpg"}), "tidal://track/1"), "has");
    CHECK_EQ(state(picture({}), "tidal://track/1"), "missing");
    CHECK_EQ(state(kNone, "http://radio.example/x"), "missing");
}

// Looking for the file costs time on a network drive.
TEST(theFileIsLookedForOnlyIfNeeded) {
    int asked = 0;
    const auto there = [&] { ++asked; return true; };
    coverStateOf(picture({kSong}), kSong, there, kPosix);
    coverStateOf(kFailed, kSong, there, kPosix);
    CHECK_EQ(asked, 0);
    coverStateOf(kNone, kSong, there, kPosix);
    CHECK_EQ(asked, 1);
}

TEST(whatIsShownInstead) {
    const std::string saved = "/Volumes/music/Artist/Album/cover.jpg";
    const auto instead = [&](const HostCover& cover) { return shownInstead(ArtworkType::Back, cover, saved, kSong, kPosix); };
    CHECK(!instead(picture({saved})));
    CHECK(!instead(picture({"/Volumes/music/Artist/Album/Cover.JPG"})));
    CHECK(!instead(picture({kSong, saved})));
    CHECK(!instead(picture({})) && !instead(kNone) && !instead(kFailed));
    CHECK((instead(picture({kSong})) == ShownInstead{ArtworkType::Back, ""}));
    CHECK((instead(picture({"/Volumes/music/Artist/Album/album.png"})) == ShownInstead{ArtworkType::Back, "album.png"}));
}

TEST(whatIsOnADisk) {
    for (const char* on : {"/Music/a.mp3", "file:///Music/a.mp3", "FILE://C:\\a.mp3", "mac-volume://ABC/a.mp3", "unpack://zip|5|file://a|b.mp3"}) CHECK(onADisk(on));
    for (const char* off : {"", "http://radio.example/x", "tidal://track/1", "cdda://1"}) CHECK(!onADisk(off));
}
