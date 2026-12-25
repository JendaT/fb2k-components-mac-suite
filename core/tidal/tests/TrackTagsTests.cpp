#include "tidal/TrackTags.h"

#include "common/tests/Check.h"
#include "tidal/ReleaseDate.h"

using namespace jl;
using namespace jl::tidal;

static std::string shown(const std::vector<Tag> &tags) {
    std::string out;
    for (const Tag &tag : tags) {
        out += std::string(out.empty() ? "" : " | ") + tag.name + "=";
        for (std::size_t i = 0; i < tag.values.size(); ++i) out += (i ? "; " : "") + tag.values[i];
    }
    return out;
}

TEST(everyTag) {
    Track track;
    track.title = "First Light";
    track.version = "Long Mix";
    track.artist = "Ada";
    track.allArtists = {"Ada", "Cy"};
    track.album = "Lamps";
    track.trackNumber = 3;
    track.discNumber = 2;
    track.totalTracks = 9;
    track.isrc = "QZAB12400001";
    track.bpm = 123.5;
    track.releaseDate = parseReleaseDate("2024-02-29");
    track.copyright = "(P) Invented Records";
    track.isExplicit = true;
    CHECK_EQ(shown(trackTags(track, "Various Artists")),
             "TITLE=First Light (Long Mix) | ARTIST=Ada; Cy | ALBUM=Lamps | ALBUM ARTIST=Various Artists | TRACKNUMBER=3 | DISCNUMBER=2 | "
             "TOTALTRACKS=9 | ISRC=QZAB12400001 | BPM=124 | DATE=2024-02-29 | COPYRIGHT=(P) Invented Records | EXPLICIT=1");
    track.albumArtist = "Dee";
    track.allArtists.clear();
    const std::string own = shown(trackTags(track, "Various Artists"));
    CHECK(own.find("ARTIST=Ada | ALBUM=Lamps | ALBUM ARTIST=Dee |") != std::string::npos);
}

// Nothing is set for what isn't known, so a decoder's own tags stay.
TEST(missingOnes) {
    Track track;
    track.title = "T";
    CHECK_EQ(shown(trackTags(track, std::nullopt)), "TITLE=T");
    track.albumArtist = "";
    CHECK_EQ(shown(trackTags(track, "")), "TITLE=T");
    CHECK_EQ(shown(placeholderTags("12")), "TITLE=Tidal Track 12 | ARTIST=Tidal");
    CHECK_EQ(shown(placeholderTags("")), "TITLE=Unknown Tidal Track | ARTIST=Tidal");
}

TEST(length) {
    Track track;
    CHECK(!trackLength(track, 0));
    track.duration = 252;
    CHECK(trackLength(track, 0) == 252.0);
    CHECK(!trackLength(track, 252.37));
}

TEST(gain) {
    Track track;
    CHECK(catalogueGain(track).isEmpty());
    track.hasReplayGain = true;
    track.replayGain = -7.25;
    CHECK(catalogueGain(track).trackGain == -7.25f);
    CHECK(!catalogueGain(track).trackPeak);
    track.peakAmplitude = 0.5;
    CHECK(catalogueGain(track).trackPeak == 0.5f);

    PlaybackInfo info;
    info.trackReplayGain = -3;
    info.albumPeakAmplitude = 0.25;
    CHECK(streamGain(info).isEmpty());
    info.hasAlbumReplayGain = true;
    info.albumReplayGain = -4;
    const GainTags gain = streamGain(info);
    CHECK(!gain.trackGain && !gain.trackPeak);
    CHECK(gain.albumGain == -4.0f && gain.albumPeak == 0.25f);
}
