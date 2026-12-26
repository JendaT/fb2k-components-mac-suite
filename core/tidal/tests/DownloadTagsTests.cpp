#include "tidal/DownloadTags.h"
#include "common/tests/Check.h"
#include "tidal/ReleaseDate.h"

using namespace jl;
using namespace jl::tidal;

static std::string shown(const Metadata &tags) {
    std::string out;
    for (const auto &[name, value] : tags) {
        if (!value.empty()) out += (out.empty() ? "" : "|") + name + "=" + value;
    }
    return out;
}

static const SaveAlbum kAlbum{.id = "70", .artist = "Ada", .title = "Lamps"};

TEST(ofDownloads) {
    Track track;
    track.id = "1";
    track.title = "First Light";
    CHECK_EQ(shown(downloadTags(track, kAlbum)), "title=First Light|album=Lamps|album_artist=Ada|TIDAL_TRACK_ID=1|TIDAL_ALBUM_ID=70|INTAKE_SOURCE=tidal");

    track.version = "Long Mix";
    track.artist = "Bob";
    track.trackNumber = 3;
    track.discNumber = 2;
    track.isrc = "QZAB12400001";
    track.copyright = "(P) Invented";
    track.bpm = 123.5;
    track.releaseDate = parseReleaseDate("2019-07-08");
    CHECK_EQ(shown(downloadTags(track, kAlbum)),
             "title=First Light (Long Mix)|artist=Bob|album=Lamps|album_artist=Ada|track=3|disc=2|date=2019-07-08|isrc=QZAB12400001|bpm=124|"
             "copyright=(P) Invented|TIDAL_TRACK_ID=1|TIDAL_ALBUM_ID=70|INTAKE_SOURCE=tidal");

    track.totalTracks = 9;
    SaveAlbum dated = kAlbum;
    dated.releaseDate = parseReleaseDate("2021-03-05");
    const std::string all = shown(downloadTags(track, dated));
    CHECK(all.find("|track=3/9|") != std::string::npos);
    CHECK(all.find("|date=2021-03-05|") != std::string::npos);
}

TEST(forTheTagWriter) {
    CHECK_EQ(shown(idTags("1", "QZAB12400001", kAlbum)), "TIDAL_TRACK_ID=1|ISRC=QZAB12400001|ALBUM ARTIST=Ada|TIDAL_ALBUM_ID=70|INTAKE_SOURCE=tidal");
    CHECK_EQ(idTags("1", "", kAlbum).size(), std::size_t(4));
}
