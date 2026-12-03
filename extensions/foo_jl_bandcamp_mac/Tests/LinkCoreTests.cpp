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

    TEST_MAIN_END();
}
