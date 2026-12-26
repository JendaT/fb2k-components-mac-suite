// Models, sign-in state and errors mapped to the source provider's shapes: view fields per kind, the quality badge and its note,
// artwork addresses, state, status, totals and resolve messages, and the API's numbers.
#include "tidal/TidalSourceMapping.h"
#include "tidal/ReleaseDate.h"
#include "common/tests/Check.h"

using namespace jl;
using namespace jl::tidal;

namespace {

using Tags = std::vector<std::string>;
const std::string kDot = " \xC2\xB7 ";

Track track() {
    return {.id = "123", .title = "Song", .artist = "Artist", .album = "Album", .albumId = "77", .duration = 245, .coverId = "ab12-cd34",
            .isExplicit = true, .audioQuality = "LOSSLESS", .isrc = "USABC1234567", .releaseDate = parseReleaseDate("2024-01-01")};
}

Track withTags(Tags tags, const char* quality = "LOSSLESS") {
    Track t = track();
    t.audioQuality = quality;
    t.mediaTags = std::move(tags);
    return t;
}

TidalSourceStatus status(ErrorCode code, bool hasSession = true, TidalRefresh refresh = TidalRefresh::ok, bool timedOut = false) {
    return sourceStatus(Failure{code, "the message", timedOut}, hasSession, refresh);
}

}

TEST(numbers) {
    CHECK_EQ(int(ts_kind_track), 0);
    CHECK_EQ(int(ts_kind_playlist), 3);
    CHECK_EQ(int(ts_kind_query), 5);
    CHECK_EQ(int(ts_state_signed_out), 1);
    CHECK_EQ(int(ts_status_cancelled), 1);
    CHECK_EQ(int(ts_status_signed_out), 4);
    CHECK_EQ(int(ts_status_offline), 5);
    CHECK_EQ(int(ts_status_rate_limited), 6);
    CHECK_EQ(int(ts_status_timeout), 7);
}

TEST(trackView) {
    Track live = track();
    live.version = "Live";
    const TidalEntityView v = entityViewForTrack(live);
    CHECK(v.kind == ts_kind_track);
    CHECK_EQ(v.id, "123");
    CHECK_EQ(v.location, "tidal://track/123");
    CHECK_EQ(v.subsong, 0u);
    CHECK_EQ(v.title, "Song (Live)");
    CHECK_EQ(v.subtitle, "Artist");
    CHECK_EQ(v.detail, "Album" + kDot + "2024");
    CHECK_EQ(v.duration, 245.0);
    CHECK_EQ(v.isrc, "USABC1234567");
    CHECK_EQ(v.artwork, "https://resources.tidal.com/images/ab12/cd34/320x320.jpg");
    CHECK(v.isExplicit);
    CHECK(!v.isUnavailable);
    CHECK(v.badge.empty());

    Track gone = track();
    gone.allowStreaming = false;
    CHECK(entityViewForTrack(gone).isUnavailable);
    gone.allowStreaming = true;
    gone.streamReady = false;
    CHECK(entityViewForTrack(gone).isUnavailable);

    const TidalEntityView bare = entityViewForTrack(Track{.id = "9", .title = "Unknown Title"});
    CHECK_EQ(bare.title, "Unknown Title");
    CHECK(bare.subtitle.empty() && bare.detail.empty() && bare.artwork.empty() && bare.isrc.empty());
    CHECK(!bare.isExplicit);
    CHECK_EQ(entityViewForTrack(Track{.id = "9", .album = "Only Album"}).detail, "Only Album");
    CHECK_EQ(entityViewForTrack(Track{.id = "9", .releaseDate = parseReleaseDate("0476-09-04")}).detail, "0476");
}

TEST(badges) {
    CHECK_EQ(qualityBadge("LOSSLESS", Tags{"LOSSLESS", "DOLBY_ATMOS"}), "ATMOS");
    CHECK_EQ(qualityBadge("HI_RES_LOSSLESS", Tags{"DOLBY_ATMOS", "HIRES_LOSSLESS"}), "ATMOS");
    CHECK_EQ(qualityBadge("LOSSLESS", Tags{"LOSSLESS", "HIRES_LOSSLESS"}), "HI-RES");
    CHECK_EQ(qualityBadge("HI_RES", {}), "HI-RES");
    CHECK_EQ(qualityBadge("HI_RES_LOSSLESS", {}), "HI-RES");
    CHECK_EQ(qualityBadge("HI_RES_LOSSLESS", Tags{"LOSSLESS"}), "HI-RES");
    CHECK_EQ(qualityBadge("HI_RES_LOSSLESS", Tags{}), "");
    CHECK_EQ(qualityBadge("LOSSLESS", {}), "");
    CHECK_EQ(qualityBadge("HIGH", {}), "");
    CHECK_EQ(qualityBadge({}, {}), "");
    CHECK_EQ(entityViewForTrack(withTags({"LOSSLESS", "HIRES_LOSSLESS"})).badge, "HI-RES");
}

TEST(badgeNotes) {
    const std::string stereo = "Dolby Atmos mix on TIDAL. Plays here in stereo.";
    const std::string stereoHiRes = "Dolby Atmos mix on TIDAL. Plays here in stereo, Hi-Res.";
    CHECK_EQ(qualityBadgeNote("LOSSLESS", Tags{"LOSSLESS", "DOLBY_ATMOS"}), stereo);
    CHECK_EQ(qualityBadgeNote("HI_RES_LOSSLESS", Tags{"DOLBY_ATMOS", "HIRES_LOSSLESS"}), stereoHiRes);
    CHECK_EQ(qualityBadgeNote("LOSSLESS", Tags{"LOSSLESS", "HIRES_LOSSLESS", "DOLBY_ATMOS"}), stereoHiRes);
    CHECK_EQ(qualityBadgeNote("HI_RES_LOSSLESS", Tags{"DOLBY_ATMOS"}), stereo);
    CHECK_EQ(qualityBadgeNote("HI_RES_LOSSLESS", Tags{"LOSSLESS", "HIRES_LOSSLESS"}), "");
    CHECK_EQ(qualityBadgeNote("HI_RES", {}), "");
    CHECK_EQ(qualityBadgeNote("LOSSLESS", {}), "");
    CHECK_EQ(qualityBadgeNote({}, {}), "");

    const TidalEntityView atmos = entityViewForTrack(withTags({"LOSSLESS", "DOLBY_ATMOS"}));
    CHECK_EQ(atmos.badge, "ATMOS");
    CHECK_EQ(atmos.badgeNote, stereo);
    const TidalEntityView atmosHiRes = entityViewForTrack(withTags({"LOSSLESS", "HIRES_LOSSLESS", "DOLBY_ATMOS"}, "HI_RES_LOSSLESS"));
    CHECK_EQ(atmosHiRes.badge, "ATMOS");
    CHECK_EQ(atmosHiRes.badgeNote, stereoHiRes);
    const TidalEntityView hiRes = entityViewForTrack(withTags({"LOSSLESS", "HIRES_LOSSLESS"}));
    CHECK(hiRes.badge == "HI-RES" && hiRes.badgeNote.empty());
    CHECK(entityViewForTrack(track()).badgeNote.empty());
    CHECK(entityViewForAlbum(Album{.id = "55", .audioQuality = "HI_RES_LOSSLESS"}).badgeNote.empty());
}

TEST(otherViews) {
    const TidalEntityView a = entityViewForAlbum({.id = "55", .title = "Record", .artist = "Band", .coverId = "ff00-11aa", .numberOfTracks = 12,
                                                  .duration = 3000, .audioQuality = "HI_RES_LOSSLESS", .releaseDate = parseReleaseDate("1999-12-31")});
    CHECK(a.kind == ts_kind_album);
    CHECK_EQ(a.id, "55");
    CHECK(a.location.empty());
    CHECK(a.title == "Record" && a.subtitle == "Band");
    CHECK_EQ(a.detail, "1999" + kDot + "12 tracks");
    CHECK_EQ(a.duration, 3000.0);
    CHECK_EQ(a.badge, "HI-RES");
    CHECK_EQ(a.artwork, "https://resources.tidal.com/images/ff00/11aa/320x320.jpg");
    CHECK_EQ(entityViewForAlbum(Album{.id = "56", .numberOfTracks = 1}).detail, "1 track");

    const TidalEntityView ar = entityViewForArtist({.id = "7", .name = "Singer", .pictureId = "0a0b-0c0d"});
    CHECK(ar.kind == ts_kind_artist);
    CHECK(ar.id == "7" && ar.title == "Singer");
    CHECK(ar.subtitle.empty() && ar.detail.empty() && ar.location.empty());
    CHECK_EQ(ar.artwork, "https://resources.tidal.com/images/0a0b/0c0d/320x320.jpg");

    const TidalEntityView p = entityViewForPlaylist({.uuid = "9f1e-22", .title = "Mix", .numberOfTracks = 40, .duration = 9000, .coverId = "aaaa-bbbb"});
    CHECK(p.kind == ts_kind_playlist);
    CHECK(p.id == "9f1e-22" && p.title == "Mix");
    CHECK_EQ(p.detail, "40 tracks");
    CHECK_EQ(p.duration, 9000.0);
    CHECK_EQ(p.artwork, "https://resources.tidal.com/images/aaaa/bbbb/320x320.jpg");
}

TEST(artworkAddresses) {
    CHECK(artworkUrl(std::nullopt).empty());
    for (const char* bad : {"", "../etc/passwd", "ab12?x=1"}) CHECK(artworkUrl(bad).empty());
    CHECK(!artworkUrl("AB12-cd34").empty());
    CHECK(artworkUrl("abc-xyz9").empty());
}

TEST(coverAddresses) {
    CHECK_EQ(coverUrl("AB12-cd34", 640), "https://resources.tidal.com/images/AB12/cd34/640x640.jpg");
    CHECK_EQ(coverUrl("abc-xyz9", 80), "https://resources.tidal.com/images/abc/xyz9/80x80.jpg");
    CHECK_EQ(coverUrl("\xC3\xA9-1", 640), "https://resources.tidal.com/images/%C3%A9/1/640x640.jpg");
    for (const char* bad : {"", "../etc/passwd", "ab12?x=1", "a b", "a_b", "a\xE2\x80\x93" "b"}) CHECK(coverUrl(bad, 640).empty());
}

TEST(state) {
    CHECK(sourceState(false, TidalRefresh::ok) == ts_state_signed_out);
    CHECK(sourceState(false, TidalRefresh::failed) == ts_state_signed_out);
    CHECK(sourceState(true, TidalRefresh::ok) == ts_state_ready);
    CHECK(sourceState(true, TidalRefresh::failed) == ts_state_ready);
    CHECK(sourceState(true, TidalRefresh::rejected) == ts_state_signed_out);
}

TEST(statusOfEachError) {
    const std::pair<ErrorCode, ts_status> rows[] = {
        {ErrorCode::NotAuthenticated, ts_status_failed}, {ErrorCode::TokenRefreshFailed, ts_status_offline},
        {ErrorCode::InvalidGrant, ts_status_signed_out}, {ErrorCode::NetworkFailure, ts_status_offline},
        {ErrorCode::RateLimited, ts_status_rate_limited}, {ErrorCode::Cancelled, ts_status_cancelled},
        {ErrorCode::InvalidResponse, ts_status_failed}, {ErrorCode::ServerError, ts_status_failed},
        {ErrorCode::TrackNotFound, ts_status_failed}, {ErrorCode::SubscriptionRequired, ts_status_failed},
        {ErrorCode::AccessDenied, ts_status_failed}, {ErrorCode::Internal, ts_status_failed},
        {ErrorCode::DeviceCodeExpired, ts_status_failed}};
    for (const auto& [code, expected] : rows) {
        const TidalSourceStatus s = status(code);
        CHECK_EQ(int(s.status), int(expected));
        CHECK_EQ(s.message, code == ErrorCode::Cancelled ? "" : "the message");
        CHECK_EQ(s.shown.empty(), code != ErrorCode::NotAuthenticated);
    }
    // In its own words
    CHECK(status(ErrorCode::NoRadio).status == ts_status_failed && status(ErrorCode::NoRadio).shown == "the message");

    const TidalSourceStatus none = sourceStatus(std::nullopt, true, TidalRefresh::ok);
    CHECK(none.status == ts_status_ok);
    CHECK(none.message.empty() && none.shown.empty());
    const TidalSourceStatus foreign = sourceStatus(Failure{.message = "foreign"}, true, TidalRefresh::ok);
    CHECK(foreign.status == ts_status_failed);
    CHECK_EQ(foreign.message, "foreign");
}

TEST(timeouts) {
    const TidalSourceStatus t = status(ErrorCode::NetworkFailure, true, TidalRefresh::ok, true);
    CHECK(t.status == ts_status_timeout);
    CHECK(t.message == "the message" && t.shown.empty());
    // Whatever the sign-in state: the request itself never got an answer.
    CHECK(status(ErrorCode::NetworkFailure, true, TidalRefresh::rejected, true).status == ts_status_timeout);
    CHECK(status(ErrorCode::ServerError, true, TidalRefresh::ok, true).status == ts_status_failed);
}

// Why a sign-in error happened decides what the user is told.
TEST(signInErrors) {
    struct Row { ErrorCode code; bool hasSession; TidalRefresh refresh; ts_status status; const char* shown = ""; };
    const Row rows[] = {
        {ErrorCode::NotAuthenticated, false, TidalRefresh::ok, ts_status_signed_out},
        {ErrorCode::NotAuthenticated, false, TidalRefresh::failed, ts_status_signed_out},
        {ErrorCode::NotAuthenticated, true, TidalRefresh::rejected, ts_status_signed_out},
        {ErrorCode::NotAuthenticated, true, TidalRefresh::failed, ts_status_offline},
        {ErrorCode::NotAuthenticated, true, TidalRefresh::ok, ts_status_failed, "TIDAL refused the sign-in"},
        {ErrorCode::TokenRefreshFailed, false, TidalRefresh::failed, ts_status_signed_out},
        {ErrorCode::TokenRefreshFailed, true, TidalRefresh::rejected, ts_status_signed_out},
        {ErrorCode::TokenRefreshFailed, true, TidalRefresh::failed, ts_status_offline},
        {ErrorCode::TokenRefreshFailed, true, TidalRefresh::ok, ts_status_offline},
        {ErrorCode::InvalidGrant, true, TidalRefresh::ok, ts_status_signed_out},
        {ErrorCode::InvalidGrant, true, TidalRefresh::failed, ts_status_signed_out},
        {ErrorCode::NetworkFailure, true, TidalRefresh::rejected, ts_status_offline}};
    for (const Row& row : rows) {
        const TidalSourceStatus s = status(row.code, row.hasSession, row.refresh);
        CHECK_EQ(int(s.status), int(row.status));
        CHECK_EQ(s.shown, row.shown);
    }
}

TEST(totals) {
    CHECK_EQ(sourceTotal(-1, 0), ts_total_unknown);
    CHECK_EQ(sourceTotal(-1, 10), ts_total_unknown);
    CHECK_EQ(sourceTotal(9, 10), ts_total_unknown);
    CHECK_EQ(sourceTotal(0, 1), ts_total_unknown);
    CHECK_EQ(sourceTotal(300, 10), ts_total_unknown);
    CHECK_EQ(sourceTotal(0, 0), 0u);
    CHECK_EQ(sourceTotal(10, 10), 10u);
    CHECK_EQ(sourceTotal(299, 10), 299u);
    CHECK_EQ(sourceTotal(301, 10), 301u);
    CHECK_EQ(sourceTotal(1204, 10), 1204u);
    CHECK_EQ(sourceTotal(std::int64_t(UINT32_MAX) + 5, 10), ts_total_unknown);
}

TEST(resolveMessages) {
    CHECK_EQ(resolveMessage(ts_status_signed_out), "Sign in to TIDAL in Preferences");
    CHECK_EQ(resolveMessage(ts_status_offline), "TIDAL is offline");
    CHECK_EQ(resolveMessage(ts_status_rate_limited), "TIDAL is busy. Try again in a moment.");
    CHECK_EQ(resolveMessage(ts_status_timeout), "TIDAL isn't answering");
    CHECK(resolveMessage(ts_status_failed).empty());
    CHECK(resolveMessage(ts_status_ok).empty() && resolveMessage(ts_status_cancelled).empty());
}
