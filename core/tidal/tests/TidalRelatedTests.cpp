// The ids for what is related to a track: made, taken apart, and refused when anything but digits stands where TIDAL's id
// belongs. And which of them a track gets, known or not.
#include "tidal/TidalRelated.h"
#include "common/tests/Check.h"

using namespace jl;
using namespace jl::tidal;

TEST(numericIds) {
    CHECK(isNumericId("0") && isNumericId("123456789"));
    for (const char* bad : {"", "12a", " 1", "1 ", "-1", "1/2", "1.5", "\xD9\xA1\xD9\xA2"}) CHECK(!isNumericId(bad));
}

TEST(radioIds) {
    CHECK_EQ(radioId("123"), "radio:track:123");
    CHECK(trackIdOfRadioId("radio:track:123") == "123");
    for (const char* bad : {"", "123", "radio:track:", "radio:track:12a", "radio:track:1/../2", "radio:artist:1", "radio:1",
                            "RADIO:TRACK:1", " radio:track:1"}) {
        CHECK(!trackIdOfRadioId(bad));
    }
}

TEST(ofTrackIds) {
    CHECK_EQ(ofTrackId("123"), "of-track:123");
    CHECK(trackIdOfOfTrackId("of-track:123") == "123");
    CHECK(isOfTrackId("of-track:12a") && !trackIdOfOfTrackId("of-track:12a"));
    CHECK(isOfTrackId("of-track:") && !trackIdOfOfTrackId("of-track:"));
    CHECK(!isOfTrackId("123") && !isOfTrackId("") && !trackIdOfOfTrackId("123"));
    CHECK(!trackIdOfRadioId("of-track:123") && !trackIdOfOfTrackId("radio:track:123"));
}

// "<kind>/<id>", or "" for no answer.
static std::string answer(int relation, const std::string& location, const Shared<Track>& known) {
    const auto ref = relatedRef(static_cast<ts_relation>(relation), location, [&](const std::string& id) {
        CHECK_EQ(id, "123");
        return known;
    });
    return ref ? std::to_string(static_cast<int>(ref->kind)) + "/" + ref->id : std::string();
}

TEST(related) {
    const std::string location = "tidal://track/123";
    const auto track = [](OptionalText artistId, OptionalText albumId) {
        return std::make_shared<const Track>(Track{.id = "123", .title = "Song", .artistId = std::move(artistId), .albumId = std::move(albumId)});
    };
    const Shared<Track> full = track("7", "77"), bare = track(std::nullopt, std::nullopt), odd = track("7/x", std::nullopt);

    CHECK_EQ(answer(ts_relation_radio, location, full), "4/radio:track:123");
    CHECK_EQ(answer(ts_relation_radio, location, nullptr), "4/radio:track:123");
    CHECK_EQ(answer(ts_relation_album, location, full), "1/77");
    CHECK_EQ(answer(ts_relation_artist, location, full), "2/7");
    CHECK_EQ(answer(ts_relation_album, location, nullptr), "1/of-track:123");
    CHECK_EQ(answer(ts_relation_artist, location, nullptr), "2/of-track:123");
    CHECK_EQ(answer(ts_relation_album, location, bare), "1/of-track:123");
    CHECK_EQ(answer(ts_relation_artist, location, bare), "2/of-track:123");
    CHECK_EQ(answer(ts_relation_artist, location, odd), "2/of-track:123");
    CHECK_EQ(answer(ts_relation_album, "tidal://track/123?q=LOSSLESS", full), "1/77");
    CHECK_EQ(answer(3, location, full), "");
    for (const char* other : {"", "tidal://", "tidal://track/", "tidal://track/12a", "tidal://album/123", "tidal://artist/123",
                              "https://tidal.com/browse/track/123", "file:///123.flac", "soundcloud://track/123", "123"}) {
        CHECK(answer(ts_relation_radio, other, nullptr).empty() && answer(ts_relation_album, other, nullptr).empty());
    }
}
