#include "../../../shared/Tests/TestHarness.h"
#include "../src/Core/BrandLinkCore.h"

using namespace brandlink;

int main() {
    g_context = "isValidSlug";
    CHECK(isValidSlug("some-artist_01"), "letters digits dash underscore");
    CHECK(!isValidSlug(""), "empty");
    CHECK(!isValidSlug("a b"), "space");
    CHECK(!isValidSlug("a/b"), "slash");
    CHECK(!isValidSlug("a.b"), "dot");
    CHECK(!isValidSlug("a?x=1"), "query");
    CHECK(!isValidSlug("caf\xC3\xA9"), "non ascii");
    CHECK(!isValidSlug(std::string(101, 'a')), "too long");

    g_context = "soundCloudProfileUrl";
    CHECK(soundCloudProfileUrl("some-artist") == "https://soundcloud.com/some-artist", "builds url");
    CHECK(soundCloudProfileUrl("../evil").empty(), "bad slug gives nothing");
    CHECK(soundCloudProfileUrl("").empty(), "empty slug gives nothing");

    g_context = "isOpenableHttps";
    CHECK(isOpenableHttps("https://example.bandcamp.com/album/x"), "plain https");
    CHECK(!isOpenableHttps("http://example.bandcamp.com"), "http refused");
    CHECK(!isOpenableHttps("javascript:alert(1)"), "script refused");
    CHECK(!isOpenableHttps("file:///etc/passwd"), "file refused");
    CHECK(!isOpenableHttps("https://"), "no host");
    CHECK(!isOpenableHttps(""), "empty");
    CHECK(!isOpenableHttps("https://a b.com"), "space");
    CHECK(!isOpenableHttps("https://a.com/\n"), "control char");
    CHECK(!isOpenableHttps("HTTPS://a.com"), "only lowercase scheme");

    g_context = "sellerUrlFor";
    std::vector<SellerEntry> list = {
        {"otherlabel", "https://other.bandcamp.com"},
        {"quietlabel", ""},
        {"quietlabel", "http://insecure.example"},
        {"quietlabel", "https://quiet.bandcamp.com"},
    };
    CHECK(sellerUrlFor("quietlabel", list) == "https://quiet.bandcamp.com", "skips empty and http entries");
    CHECK(sellerUrlFor("otherlabel", list) == "https://other.bandcamp.com", "other seller");
    CHECK(sellerUrlFor("nobody", list).empty(), "no match");
    CHECK(sellerUrlFor("", list).empty(), "empty key never matches");
    CHECK(sellerUrlFor("x", {}).empty(), "empty list");
    TEST_MAIN_END();
}
