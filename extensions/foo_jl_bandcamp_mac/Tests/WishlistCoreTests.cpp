#include "TestHarness.h"
#include "../src/Core/WishlistCore.h"

using namespace bcwish;

int main() {
    g_context = "profile name";
    CHECK(profileName("someone") == "someone", "plain name");
    CHECK(profileName("  some-one_2 \n") == "some-one_2", "spaces around");
    CHECK(profileName("bandcamp.com/someone") == "someone", "host and name");
    CHECK(profileName("BandCamp.com/Someone") == "Someone", "host in any case, name kept");
    CHECK(profileName("www.bandcamp.com/someone") == "someone", "www");
    CHECK(profileName("https://bandcamp.com/someone") == "someone", "https");
    CHECK(profileName("http://bandcamp.com/someone/") == "someone", "http, trailing slash");
    CHECK(profileName("https://bandcamp.com/someone/wishlist?x=y#z") == "someone", "full wishlist link");
    CHECK(profileName("someone?x=y") == "someone", "query on the bare name");
    CHECK(profileName("someone/wishlist") == "someone", "path on the bare name");
    CHECK(profileName("").empty() && profileName("   ").empty(), "empty");
    CHECK(profileName("bandcamp.com").empty() && profileName("bandcamp.com/").empty(), "host only");
    CHECK(profileName("bandcamp.comx/name").empty(), "host lookalike");
    CHECK(profileName("https://evil.com/someone").empty(), "other host");
    CHECK(profileName("evil.com/someone").empty(), "other host without scheme");
    CHECK(profileName("artist.bandcamp.com").empty(), "artist subdomain");
    CHECK(profileName("https://artist.bandcamp.com/album/x").empty(), "artist page");
    CHECK(profileName("some one").empty(), "inner space");
    CHECK(profileName("some%20one").empty() && profileName("so<me").empty() && profileName("so\"me").empty(), "other characters");
    CHECK(profileName("bandcamp.com/some.one").empty(), "dot");
    CHECK(profileName(std::string(101, 'a')).empty(), "too long");
    CHECK(profileName(std::string(100, 'a')) == std::string(100, 'a'), "longest");

    g_context = "profile page";
    CHECK(profilePageUrl("someone") == "https://bandcamp.com/someone", "page url");
    CHECK(profilePageUrl("").empty() && profilePageUrl("a/b").empty() && profilePageUrl("bandcamp.com/a").empty(), "only a bare name");

    g_context = "list call";
    CHECK(firstToken(1700000000) == "1700000000::a::", "first token");
    CHECK(tokenValid("1355408300:2794636608:a::") && tokenValid("1700000000::a::"), "tokens");
    CHECK(!tokenValid("") && !tokenValid("1\",\"x\":\"") && !tokenValid("1 2") && !tokenValid(std::string(65, '1')), "bad tokens");
    CHECK(itemsBody("42", "1700000000::a::", 100) == "{\"fan_id\":42,\"older_than_token\":\"1700000000::a::\",\"count\":100}", "body");
    CHECK(itemsBody("4x", "1::a::", 100).empty() && itemsBody("", "1::a::", 100).empty(), "bad fan id");
    CHECK(itemsBody("42", "\"", 100).empty(), "bad token in body");
    CHECK(itemsBody("42", "1::a::", 0).empty() && itemsBody("42", "1::a::", 101).empty(), "count range");

    g_context = "public stream link";
    CHECK(publicStreamLinkAllowed("https://bandcamp.com/stream_redirect?enc=a&track_id=1&ts=2&t=x"), "the link");
    CHECK(publicStreamLinkAllowed("https://Bandcamp.com/stream_redirect?x=1"), "host case");
    CHECK(!publicStreamLinkAllowed("http://bandcamp.com/stream_redirect?x=1"), "http");
    CHECK(!publicStreamLinkAllowed("https://bandcamp.com/stream_redirect2?x=1"), "path continues");
    CHECK(!publicStreamLinkAllowed("https://bandcamp.com/stream_redirect/x?x=1"), "path deeper");
    CHECK(!publicStreamLinkAllowed("https://bandcamp.com/other?x=/stream_redirect"), "path only in query");
    CHECK(!publicStreamLinkAllowed("https://x.bandcamp.com/stream_redirect?x=1"), "subdomain");
    CHECK(!publicStreamLinkAllowed("https://bandcamp.com.evil.com/stream_redirect?x=1"), "host prefix");
    CHECK(!publicStreamLinkAllowed("https://bandcamp.com@evil.com/stream_redirect?x=1"), "userinfo");
    CHECK(!publicStreamLinkAllowed("https://bandcamp.com:8443/stream_redirect?x=1"), "port");
    CHECK(!publicStreamLinkAllowed("https://t4.bcbits.com/stream_redirect?x=1"), "other host");
    CHECK(!publicStreamLinkAllowed("https://bandcamp.com") && !publicStreamLinkAllowed(""), "no path, empty");
    CHECK(publicStreamLinkAllowed("https://bandcamp.com/stream_redirect"), "no query still the same path");

    g_context = "cover";
    CHECK(coverUrl("123") == "https://f4.bcbits.com/img/a123_10.jpg", "cover");
    CHECK(coverUrl("").empty() && coverUrl("1/2").empty() && coverUrl("a1").empty() && coverUrl(std::string(21, '1')).empty(), "bad ids");

    g_context = "empty list";
    CHECK(listMayReplace(3, 3), "a list");
    CHECK(listMayReplace(3, -1), "a list when the page did not say");
    CHECK(listMayReplace(0, 0), "empty list, page says 0");
    CHECK(!listMayReplace(0, 5), "empty list, page says 5");
    CHECK(!listMayReplace(0, -1), "empty list, page silent");

    g_context = "profile input";
    CHECK(classifyProfileInput("") == ProfileInput::Clear && classifyProfileInput(" \n ") == ProfileInput::Clear, "empty clears");
    CHECK(classifyProfileInput("someone") == ProfileInput::Set && classifyProfileInput(" bandcamp.com/someone ") == ProfileInput::Set, "name sets");
    CHECK(classifyProfileInput("some one") == ProfileInput::Invalid && classifyProfileInput("evil.com/x") == ProfileInput::Invalid &&
          classifyProfileInput("bandcamp.com") == ProfileInput::Invalid && classifyProfileInput("p@ss!") == ProfileInput::Invalid, "a typo changes nothing");
    CHECK(typedIsSecret("hunter2", "hunter2") && typedIsSecret("  hunter2 ", "hunter2") && typedIsSecret("hunter2", " hunter2 "), "secret typed");
    CHECK(!typedIsSecret("someone", "hunter2") && !typedIsSecret("", "") && !typedIsSecret("someone", "") && !typedIsSecret("", "x"), "not the secret");

    g_context = "end of the list";
    CHECK(afterListPage(false, 100, 100, 500) == ListStep::Done && afterListPage(false, 0, 0, -1) == ListStep::Done, "no more: done");
    CHECK(afterListPage(true, 100, 100, 500) == ListStep::Next, "more with items: next page");
    CHECK(afterListPage(true, 0, 500, 500) == ListStep::Done && afterListPage(true, 0, 600, 500) == ListStep::Done, "empty page, count reached: done");
    CHECK(afterListPage(true, 0, 300, 500) == ListStep::Failed, "empty page, count not reached: failed");
    CHECK(afterListPage(true, 0, 300, -1) == ListStep::Failed && afterListPage(true, 0, 0, -1) == ListStep::Failed, "empty page, count unknown: failed");
    CHECK(afterListPage(true, 0, 0, 0) == ListStep::Done, "empty wishlist");

    g_context = "refetch";
    CHECK(needsRefetch(12, 10, false), "pre-order grew");
    CHECK(!needsRefetch(12, 10, true), "once per session");
    CHECK(!needsRefetch(10, 10, false) && !needsRefetch(8, 10, false), "same or fewer");
    CHECK(!needsRefetch(-1, 0, false) && !needsRefetch(0, 0, false), "unknown or none");

    g_context = "refusal";
    CHECK(!refusalExpired(100, 100) && !refusalExpired(100, 699.9) && refusalExpired(100, 700), "gives up after ten minutes");

    g_context = "failures in a row";
    {
        int run = 0;
        for (int i = 0; i < 4; i++) run = nextFailureRun(run, true);
        CHECK(!tooManyFailures(run), "four are tolerated");
        run = nextFailureRun(run, false);
        CHECK(run == 0, "a success starts over");
        for (int i = 0; i < 5; i++) run = nextFailureRun(run, true);
        CHECK(tooManyFailures(run), "five in a row stop");
    }

    TEST_MAIN_END();
}
