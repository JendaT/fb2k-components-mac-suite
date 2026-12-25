#include "album_art/FolderFacts.h"
#include "common/tests/Check.h"

#include <map>

using namespace jl;
using namespace jl::album_art;

namespace {

FileFact fact(const std::map<std::string, std::string>& tags) {
    return fileFact([&](const char* field) { const auto t = tags.find(field); return t == tags.end() ? nullptr : t->second.c_str(); }, "file:///Music/Album/03.flac", 215.5, 1);
}

}  // namespace

TEST(numbers) {
    const FileFact f = fact({{"ARTIST", "Band"}, {"ALBUM", "Record"}, {"TITLE", "Song"}, {"DISCNUMBER", "2/2"}, {"TRACKNUMBER", "03/12"}, {"DATE", "1979-11-30"}, {"MUSICBRAINZ_ALBUMID", "x"}});
    CHECK(f.readable);
    CHECK_EQ(f.disc, 2);
    CHECK_EQ(f.number, 3);
    CHECK_EQ(f.year, 1979);
    CHECK_EQ(f.seconds, 215.5);
    CHECK_EQ(f.tracks, 1u);
    CHECK_EQ(f.location, "file:///Music/Album/03.flac");
    CHECK_EQ(f.info.artist + f.info.album + f.info.title + f.info.releaseId.value_or(""), "BandRecordSongx");
}

TEST(unknownNumbers) {
    for (const FileFact& f : {fact({}), fact({{"DISCNUMBER", ""}, {"TRACKNUMBER", "A1"}, {"DATE", "?"}}), fact({{"DISCNUMBER", "0"}, {"TRACKNUMBER", "-3"}, {"DATE", "19791130"}})}) {
        CHECK_EQ(f.disc, 1);
        CHECK_EQ(f.number, 0);
        CHECK_EQ(f.year, 0);
    }
    CHECK_EQ(fact({{"YEAR", "1980"}}).year, 1980);
}

TEST(otherFilesOfTheFolder) {
    constexpr auto kPosix = path::Style::Posix, kWindows = path::Style::Windows;
    CHECK_EQ(siblingOf("mac-volume://ABC/Artist/100% #1/01.flac", "02 \\ x.flac", kPosix), "mac-volume://ABC/Artist/100% #1/02 \\ x.flac");
    CHECK_EQ(siblingOf("mac-volume://ABC/Artist/Album/a\\b.flac", "c.flac", kPosix), "mac-volume://ABC/Artist/Album/c.flac");
    CHECK_EQ(siblingOf("file://C:\\Music\\01.flac", "02.flac", kWindows), "file://C:\\Music\\02.flac");
    CHECK_EQ(siblingOf("mac-volume://ABC/Artist/Album/01.flac", "", kPosix), "mac-volume://ABC/Artist/Album");
}

TEST(cueSheets) {
    CHECK(isCueSheet("file:///Album/x.cue") && isCueSheet("file:///Album/X.CUE"));
    CHECK(!isCueSheet("file:///Album/x.flac") && !isCueSheet("cue") && !isCueSheet(""));
}
