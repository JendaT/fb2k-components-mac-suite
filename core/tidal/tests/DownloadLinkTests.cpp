//
//  DownloadLinkTests.cpp
//
//  Unit tests for the logic that ties playlist entries to downloaded files:
//  save keys from playlist paths, track ids from paths and tags, and the
//  Pull substitution of imported items by downloaded files.
//

#include "tidal/DownloadLink.h"
#include "common/tests/Check.h"

using namespace jl;
using namespace jl::tidal;

TEST(saveKeys) {
    CHECK_EQ(saveKey("tidal://track/123456"), "123456");  // unpinned track -> id
    CHECK_EQ(saveKey("tidal://track/123456?q=LOSSLESS"), "123456|LOSSLESS");  // pinned track -> id|QUALITY
    CHECK_EQ(saveKey("tidal://track/9?q=HIGH"), "9|HIGH");  // HIGH pin
    CHECK_EQ(saveKey("tidal://track/9?q=HI_RES_LOSSLESS"), "9|HI_RES_LOSSLESS");  // HI_RES_LOSSLESS pin
    CHECK_EQ(saveKey("tidal://track/9?q=BOGUS"), "9");  // unknown pin plays at the preference, so it saves as unpinned
    CHECK_EQ(saveKey("https://tidal.com/browse/track/77"), "77");  // web track link

    CHECK(saveKey("tidal://album/5") == std::nullopt);  // album is not a track
    CHECK(saveKey("tidal://playlist/abc-def") == std::nullopt);  // playlist is not a track
    CHECK(saveKey("file:///Users/x/Music/01 - A.flac") == std::nullopt);  // local file
    CHECK(saveKey("") == std::nullopt);  // empty
    CHECK(saveKey({}) == std::nullopt);  // no path

    // Two spellings of one pinned track share the key, which is why the
    // swap context keeps every spelling per key.
    CHECK_EQ(saveKey("tidal://track/42?q=LOW"), saveKey("tidal://track/42?q=LOW&x=1"));  // same key for two spellings
    CHECK(saveKey("tidal://track/42") != saveKey("tidal://track/42?q=LOW"));  // pinned and unpinned are different keys
}

TEST(trackIDForPath) {
    CHECK_EQ(trackIdFor("tidal://track/123", {}), "123");  // tidal path
    CHECK_EQ(trackIdFor("tidal://track/123?q=HIGH", {}), "123");  // pinned path, id only
    CHECK_EQ(trackIdFor("tidal://track/123", "999"), "123");  // a tidal path wins over any tag
    CHECK_EQ(trackIdFor("https://tidal.com/browse/track/55", {}), "55");  // web track link
    CHECK(trackIdFor("tidal://album/5", "7") == std::nullopt);  // album link is no track, tag or not

    const std::string local = "file:///Users/x/income/Artist [2020] Album/01 - Song.flac";
    CHECK_EQ(trackIdFor(local, "4242"), "4242");  // downloaded file: the tag
    CHECK_EQ(trackIdFor(local, " 4242\n"), "4242");  // surrounding whitespace trimmed
    CHECK(trackIdFor(local, {}) == std::nullopt);  // no tag (or info not loaded): no id
    CHECK(trackIdFor(local, "") == std::nullopt);  // empty tag
    CHECK(trackIdFor(local, "12a") == std::nullopt);  // non-numeric tag rejected
    CHECK(trackIdFor(local, "1/../2") == std::nullopt);  // path-like tag rejected
    CHECK(trackIdFor(local, "-5") == std::nullopt);  // sign rejected
    CHECK(trackIdFor(local, "123456789012345678901") == std::nullopt);  // over 20 digits rejected
    CHECK_EQ(trackIdFor("mac-volume://ABCD/music/x.flac", "8"), "8");  // volume path with a tag
    CHECK_EQ(trackIdFor("https://radio.example/stream", "8"), "8");  // a non-TIDAL https path falls back to the tag
    CHECK_EQ(trackIdFor({}, "31"), "31");  // no path: the tag
    CHECK(trackIdFor({}, {}) == std::nullopt);  // nothing
}

using Texts = std::vector<std::string>;
using Indices = std::vector<std::optional<std::size_t>>;

static std::optional<std::size_t> at(const Indices &list, std::size_t i) {
    return i < list.size() ? list[i] : std::optional<std::size_t>(9999);
}

TEST(substitution) {
    // TIDAL order: 1 2 3 4; the playlist held local files for 3 and 1.
    Indices r = substitutions(Texts{"1", "2", "3", "4"}, Texts{"3", "1"});
    CHECK_EQ(r.size(), 4);  // one entry per imported item
    CHECK_EQ(at(r, 0), 1);  // track 1 -> local index 1
    CHECK_EQ(at(r, 1), std::nullopt);  // track 2 keeps its import
    CHECK_EQ(at(r, 2), 0);  // track 3 -> local index 0
    CHECK_EQ(at(r, 3), std::nullopt);  // track 4 keeps its import

    r = substitutions(Texts{"1", "1"}, Texts{"1"});
    CHECK(at(r, 0) == 0 && at(r, 1) == 0);  // an id imported twice gets the local file twice

    r = substitutions(Texts{"5"}, Texts{"5", "5"});
    CHECK_EQ(at(r, 0), 0);  // the first local file with an id wins

    r = substitutions(Texts{"9"}, Texts{"3"});
    CHECK_EQ(at(r, 0), std::nullopt);  // a local file no longer on TIDAL replaces nothing

    r = substitutions(Texts{}, Texts{"3"});
    CHECK_EQ(r.size(), 0);  // nothing imported

    r = substitutions(Texts{"1", "2"}, Texts{});
    CHECK(at(r, 0) == std::nullopt && at(r, 1) == std::nullopt);  // no local files: all imports kept

    r = substitutions(Texts{"", "2"}, Texts{"", "2"});
    CHECK_EQ(at(r, 0), std::nullopt);  // an empty imported id never matches
    CHECK_EQ(at(r, 1), 1);  // an empty local id is skipped, indices stay aligned
}
