#include "album_art/TidalRows.h"
#include "common/tests/Check.h"

using namespace jl;
using namespace jl::album_art;

namespace {

const std::string kImage = "https://resources.tidal.com/images/0a1B2c3d/4e5f/6789/abcd/ef0123456789";
TidalRow row(std::string detail, std::string artwork = kImage + "/320x320.jpg") { return {"42", "Album", "Artist", std::move(detail), std::move(artwork)}; }

TEST(aRow) {
    const auto a = tidalRowArtwork(row("1979 \xC2\xB7 26 tracks"));
    CHECK(a.has_value());
    if (!a) return;
    CHECK_EQ(a->sourceId, "tidal");
    CHECK_EQ(a->sourceName, "TIDAL");
    CHECK((a->claim == AlbumClaim{.id = "42", .artist = "Artist", .album = "Album", .year = 1979, .trackCount = 26}));
    CHECK((a->largerUrls == std::vector{kImage + "/origin.jpg", kImage + "/1280x1280.jpg"}));
    CHECK_EQ(a->fullUrl.value_or(""), kImage + "/640x640.jpg");
    CHECK_EQ(a->thumbnailUrl.value_or(""), kImage + "/320x320.jpg");
    CHECK(a->type == RemoteType::Front);
}

TEST(details) {
    const auto read = [](std::string detail) {
        const auto a = tidalRowArtwork(row(std::move(detail)));
        return a ? std::to_string(a->claim.year) + "/" + std::to_string(a->claim.trackCount) : "none";
    };
    CHECK_EQ(read("1979"), "1979/0");
    CHECK_EQ(read("1 track"), "0/1");
    CHECK_EQ(read("0987 \xC2\xB7 3 tracks"), "987/3");
    for (const char* odd : {"", " \xC2\xB7 ", "26", "soon", "1979-11", "26 songs", "-3 tracks", "2x tracks", "tracks", "99999999999999999999 tracks"}) CHECK_EQ(read(odd), "0/0");
}

TEST(addresses) {
    const auto full = [](std::string artwork) {
        const auto a = tidalRowArtwork(row("", std::move(artwork)));
        return !a ? "none" : a->fullUrl.value_or("-") + (a->largerUrls.empty() ? "" : " and larger") + (a->fullUrl == a->thumbnailUrl ? " alone" : "");
    };
    CHECK_EQ(full(kImage + "/320x320.jpg"), kImage + "/640x640.jpg and larger");
    CHECK_EQ(full(kImage + "/750x750.jpg"), kImage + "/750x750.jpg alone");
    CHECK_EQ(full("https://resources.tidal.com/images/..%2Fx/320x320.jpg"), "https://resources.tidal.com/images/..%2Fx/320x320.jpg alone");
    for (const char* foreign : {"", "0a1b2c3d", "http://resources.tidal.com/images/ab/320x320.jpg", "https://resources.tidal.com.example/images/ab/320x320.jpg",
                                "https://img.example/images/ab/320x320.jpg"}) CHECK_EQ(full(foreign), "none");
}

TEST(howItEnded) {
    const auto code = [](jl_source_status status) { const auto e = tidalFailure(status, ""); return e ? static_cast<int>(e->code) : 0; };
    CHECK_EQ(code(jl_source_ok), 0);
    CHECK_EQ(code(jl_source_signed_out), 1007);
    CHECK_EQ(code(jl_source_offline), 1001);
    CHECK_EQ(code(jl_source_rate_limited), 1004);
    CHECK_EQ(code(jl_source_timeout), 1002);
    for (const auto status : {jl_source_cancelled, jl_source_failed, jl_source_query_error, static_cast<jl_source_status>(99)}) CHECK_EQ(code(status), 1003);
    CHECK_EQ(tidalFailure(jl_source_failed, "Its own words").value_or(SourceError{}).message, "Its own words");
    CHECK(!tidalFailure(jl_source_failed, "").value_or(SourceError{}).message.empty());
}

TEST(states) {
    CHECK(tidalState({}, false) == TidalState::NotInstalled);
    CHECK(tidalState({}, true) == TidalState::DeveloperAccount);
    CHECK(tidalState(jl_state_signed_out, true) == TidalState::SignedOut);
    CHECK(tidalState(jl_state_needs_setup, false) == TidalState::SignedOut);
    CHECK(tidalState(jl_state_offline, false) == TidalState::Offline);
    for (const auto state : {jl_state_ready, jl_state_loading, static_cast<jl_source_state>(99)}) CHECK(tidalState(state, true) == TidalState::Ready);
}

}  // namespace
