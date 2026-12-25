#include "cloud_streamer/TrackTagMapper.h"
#include "common/tests/Check.h"

using namespace jl::cloud_streamer;

// Return the value of the first MetaSet/InfoSet field with the given key, or a
// sentinel if absent.
static std::string metaValue(const std::vector<FileInfoField>& fields, const std::string& key) {
    for (const auto& f : fields) {
        if ((f.op == FileInfoField::Op::MetaSet || f.op == FileInfoField::Op::InfoSet) && f.key == key) {
            return f.value;
        }
    }
    return "<absent>";
}

static bool hasKey(const std::vector<FileInfoField>& fields, const std::string& key) {
    for (const auto& f : fields) {
        if (f.key == key) return true;
    }
    return false;
}

// Full metadata maps every field
TEST(full) {
    TrackInfo info;
    info.service = CloudService::SoundCloud;
    info.title = "My Track";
    info.artist = "The Artist";
    info.album = "The Album";
    info.uploader = "uploader1";
    info.description = "a comment";
    info.uploadDate = "20240115";
    info.duration = 123.0;
    info.webURL = "https://soundcloud.com/uploader1/my-track";
    info.tags = {"House", "Techno"};

    auto f = TrackTagMapper::map(info);
    CHECK(metaValue(f, "TITLE") == "My Track");  // TITLE
    CHECK(metaValue(f, "ARTIST") == "The Artist");  // ARTIST
    CHECK(metaValue(f, "ALBUM") == "The Album");  // ALBUM uses album when present
    CHECK(metaValue(f, "ALBUM ARTIST") == "The Artist");  // ALBUM ARTIST uses artist when present
    CHECK(metaValue(f, "UPLOADER") == "uploader1");  // UPLOADER
    CHECK(metaValue(f, "COMMENT") == "a comment");  // COMMENT from description
    CHECK(metaValue(f, "DATE") == "20240115");  // DATE from uploadDate
    CHECK(metaValue(f, "CLOUD_SERVICE") == "SoundCloud");  // CLOUD_SERVICE
    CHECK(metaValue(f, "URL") == info.webURL);  // URL from webURL

    // Length op present with the right value.
    bool foundLen = false;
    for (const auto& x : f) {
        if (x.op == FileInfoField::Op::Length) { foundLen = (x.length == 123.0); }
    }
    CHECK(foundLen);  // Length op = duration

    // Two GENRE add ops.
    int genres = 0;
    for (const auto& x : f) {
        if (x.op == FileInfoField::Op::MetaAdd && x.key == "GENRE") genres++;
    }
    CHECK(genres == 2);  // two GENRE add ops
}

// ALBUM falls back to title when album empty
TEST(albumFallback) {
    TrackInfo info;
    info.service = CloudService::Mixcloud;
    info.title = "Only Title";
    auto f = TrackTagMapper::map(info);
    CHECK(metaValue(f, "ALBUM") == "Only Title");  // ALBUM falls back to title
    CHECK(metaValue(f, "CLOUD_SERVICE") == "Mixcloud");  // Mixcloud service name
}

// ALBUM ARTIST falls back artist -> uploader -> absent
TEST(albumartistFallback) {

    TrackInfo a;
    a.artist = "A";
    a.uploader = "U";
    CHECK(metaValue(TrackTagMapper::map(a), "ALBUM ARTIST") == "A");  // prefers artist

    TrackInfo b;
    b.uploader = "U";
    CHECK(metaValue(TrackTagMapper::map(b), "ALBUM ARTIST") == "U");  // falls back to uploader

    TrackInfo c;
    c.title = "T";  // no artist, no uploader
    CHECK(!hasKey(TrackTagMapper::map(c), "ALBUM ARTIST"));  // absent when no artist/uploader
}

// Empty fields are skipped
TEST(emptySkipped) {
    TrackInfo info;  // everything empty, service Unknown
    auto f = TrackTagMapper::map(info);
    CHECK(!hasKey(f, "TITLE"));  // no TITLE when empty
    CHECK(!hasKey(f, "ARTIST"));  // no ARTIST when empty
    CHECK(!hasKey(f, "ALBUM"));  // no ALBUM when title empty
    CHECK(!hasKey(f, "URL"));  // no URL when webURL empty
    CHECK(!hasKey(f, "CUESHEET"));  // no CUESHEET without chapters
    // CLOUD_SERVICE is always emitted (defaults to SoundCloud for Unknown).
    CHECK(hasKey(f, "CLOUD_SERVICE"));  // CLOUD_SERVICE always present
}

// CUESHEET present when chapters exist
TEST(cuesheet) {
    TrackInfo info;
    info.title = "Mix";
    info.artist = "DJ";
    Chapter ch; ch.title = "Song"; ch.startTime = 0.0;
    info.chapters.push_back(ch);
    auto f = TrackTagMapper::map(info);
    CHECK(hasKey(f, "CUESHEET"));  // CUESHEET emitted with chapters
}

// synthesizeFromURL: de-slug + username, run through map()
TEST(synthesize) {
    TrackInfo info = TrackTagMapper::synthesizeFromURL("soundcloud://dj-mike/late-night_set");
    CHECK(info.title == "late night set");  // slug de-slugged (dashes+underscores -> spaces)
    CHECK(info.artist == "dj-mike");  // username as artist
    CHECK(info.service == CloudService::SoundCloud);  // service from scheme

    auto f = TrackTagMapper::map(info);
    CHECK(metaValue(f, "TITLE") == "late night set");  // TITLE from synthesized title
    CHECK(metaValue(f, "ALBUM") == "late night set");  // ALBUM falls back to title
    CHECK(metaValue(f, "ALBUM ARTIST") == "dj-mike");  // ALBUM ARTIST falls back to artist
}

// YouTube: no genres from keywords, an id is left as it is
TEST(youtube) {
    TrackInfo info;
    info.service = CloudService::YouTube;
    info.title = "T";
    info.tags = {"official video", "hd"};
    auto f = TrackTagMapper::map(info);
    CHECK(!hasKey(f, "GENRE"));  // its tags are no genres
    bool named = false;
    for (const auto& field : f) named = named || (field.key == "CLOUD_SERVICE" && field.value == "YouTube");
    CHECK(named);  // service name

    TrackInfo bare = TrackTagMapper::synthesizeFromURL("youtube://-bC_dE3fGh4");
    CHECK(bare.title == "-bC_dE3fGh4");  // the id, unchanged
    CHECK(bare.artist.empty());  // no artist
}

// The order in which the fields go into foobar2000's info
TEST(order) {
    TrackInfo info;
    info.service = CloudService::Mixcloud;
    info.title = "T"; info.artist = "A"; info.album = "L"; info.uploader = "U"; info.description = "D";
    info.uploadDate = "20260115"; info.duration = 5; info.webURL = "W"; info.tags = {"G1", "G2"};
    info.chapters = {{"C", "", 0, 0}};
    std::string all;
    for (const FileInfoField& f : TrackTagMapper::map(info))
        all += "sail"[static_cast<int>(f.op)] + f.key + "=" + (f.key == "CUESHEET" ? "" : f.value) + "|";
    CHECK_EQ(all, "sTITLE=T|sARTIST=A|sALBUM=L|sALBUM ARTIST=A|sUPLOADER=U|sCOMMENT=D|sDATE=20260115|l=|aGENRE=G1|aGENRE=G2|"
                  "iCLOUD_SERVICE=Mixcloud|iURL=W|sCUESHEET=|");
}
