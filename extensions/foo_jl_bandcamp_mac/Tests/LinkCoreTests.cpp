#include "TestHarness.h"
#include "../src/Core/LinkCore.h"

using namespace bclink;

int main() {
    g_context = "paths";
    CHECK(trackPath("t:123") == "bandcamp://track/123", "track path");
    CHECK(trackPath("t:12/3").empty(), "slash rejected");
    CHECK(trackPath("t:").empty(), "empty id");
    CHECK(trackPath("a:123").empty(), "other kind");
    CHECK(trackPath("123").empty(), "no prefix");
    CHECK(songIdFromPath("bandcamp://track/123") == "t:123", "song id");
    CHECK(songIdFromPath("bandcamp://track/").empty(), "empty path id");
    CHECK(songIdFromPath("bandcamp://track/1/2").empty(), "slash in path id");
    CHECK(songIdFromPath("file:///x").empty(), "other scheme");

    g_context = "redirectAllowed";
    CHECK(redirectAllowed("https://t4.bcbits.com/x"), "subdomain");
    CHECK(redirectAllowed("https://bcbits.com/x"), "apex");
    CHECK(redirectAllowed("https://T4.BCBits.com/x?a=b"), "case-insensitive");
    CHECK(!redirectAllowed("http://t4.bcbits.com/x"), "http");
    CHECK(!redirectAllowed("https://evilbcbits.com/"), "suffix without dot");
    CHECK(!redirectAllowed("https://bcbits.com.evil.com/"), "prefix host");
    CHECK(!redirectAllowed("https://bcbits.com@evil.com/"), "userinfo");
    CHECK(!redirectAllowed("https://evil.com/bcbits.com"), "path");
    CHECK(!redirectAllowed("https://evil.com?.bcbits.com"), "query");
    CHECK(!redirectAllowed(""), "empty");

    g_context = "expiry";
    CHECK_EQ(linkExpiry("https://t4.bcbits.com/stream?ts=1700000000&x=1"), 1700000000LL, "ts first");
    CHECK_EQ(linkExpiry("https://t4.bcbits.com/stream?x=1&ts=42"), 42, "ts later");
    CHECK_EQ(linkExpiry("https://t4.bcbits.com/stream?x=1"), 0, "absent");
    CHECK_EQ(linkExpiry("https://t4.bcbits.com/stream?pts=5"), 0, "other key");
    CHECK_EQ(linkExpiry("https://t4.bcbits.com/stream?ts=abc"), 0, "not a number");
    CHECK_EQ(linkExpiry("https://t4.bcbits.com/stream"), 0, "no query");

    g_context = "renewal";
    CHECK(!linkNeedsRenewal(1000, 399), "601 s left");
    CHECK(linkNeedsRenewal(1000, 400), "600 s left");
    CHECK(linkNeedsRenewal(1000, 2000), "expired");
    CHECK(!linkNeedsRenewal(0, 5), "no expiry");

    g_context = "public song link (wishlist)";
    // The link kept is the bcbits address the redirect points to; its ts is an expiry about a day ahead.
    {
        const std::string loc = "https://t4.bcbits.com/stream/abc/mp3-128/1?p=0&ts=1800086400&t=x&token=1800086400_y";
        CHECK(redirectAllowed(loc), "location accepted");
        CHECK_EQ(linkExpiry(loc), 1800086400LL, "expiry is the location's ts");
        CHECK(!linkNeedsRenewal(linkExpiry(loc), 1800000000LL), "a day ahead: not renewed per block");
        CHECK(linkNeedsRenewal(linkExpiry(loc), 1800086000LL), "ten minutes left: renewed");
        // The stream_redirect link's own ts is when it was made, never an expiry: it is not kept.
        CHECK(linkNeedsRenewal(linkExpiry("https://bandcamp.com/stream_redirect?enc=a&track_id=1&ts=1800000000&t=x"), 1800000100LL),
              "a made-at ts would count as expired (so it must never be stored)");
        CHECK(!linkNeedsRenewal(linkExpiry("https://t4.bcbits.com/stream/abc/mp3-128/1?p=0&t=x"), 1800000000LL),
              "no ts: never renewed by time, the 403/404/410 renewal covers it");
    }

    g_context = "public details url";
    CHECK(publicDetailsUrl("a:12") == "https://bandcamp.com/api/mobile/24/tralbum_details?band_id=1&tralbum_type=a&tralbum_id=12", "album");
    CHECK(publicDetailsUrl("t:34") == "https://bandcamp.com/api/mobile/24/tralbum_details?band_id=1&tralbum_type=t&tralbum_id=34", "track");
    CHECK(publicDetailsUrl("x:12").empty() && publicDetailsUrl("12").empty() && publicDetailsUrl("a12").empty(), "other prefixes");
    CHECK(publicDetailsUrl("a:").empty() && publicDetailsUrl("t:1x").empty() && publicDetailsUrl("a:1&b=2").empty() && publicDetailsUrl("").empty(), "non-digits");

    g_context = "stream keys";
    CHECK(publicKey("t:12") == "w:12" && publicKey("w:12").empty() && publicKey("a:12").empty() && publicKey("t:1x").empty() && publicKey("").empty(), "public key of a song id");
    CHECK(songIdFromPublicKey("w:12") == "t:12", "song id of a public key");
    CHECK(songIdFromPublicKey("t:12").empty() && songIdFromPublicKey("w:").empty() && songIdFromPublicKey("w:1x").empty() && songIdFromPublicKey("").empty(), "only a well-formed w: key");
    CHECK(isLoginKey("t:12") && !isLoginKey("w:12") && !isLoginKey("t:") && !isLoginKey("t:1x") && !isLoginKey(""), "the login only for a t: key");

    TEST_MAIN_END();
}
