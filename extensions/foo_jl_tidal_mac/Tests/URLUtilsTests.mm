//
//  URLUtilsTests.mm
//  foo_jl_tidal_mac
//
//  Unit tests for tidal:// and tidal.com URL parsing and generation.
//

#import <Foundation/Foundation.h>
#import "../src/Core/URLUtils.h"
#include "TestHarness.h"

using namespace tidal;

static void testParseTidalScheme(void) {
    auto r = parseURL("tidal://track/123456");
    CHECK(r.has_value(), "tidal://track parses");
    CHECK(r->type == TidalContentType::Track, "type is Track");
    CHECK(r->id == "123456", "id extracted, got %s", r->id.c_str());

    r = parseURL("tidal://album/987");
    CHECK(r.has_value() && r->type == TidalContentType::Album && r->id == "987", "tidal://album parses");

    r = parseURL("tidal://playlist/abc-def-123");
    CHECK(r.has_value() && r->type == TidalContentType::Playlist && r->id == "abc-def-123",
          "tidal://playlist with UUID parses");

    r = parseURL("tidal://artist/42");
    CHECK(r.has_value() && r->type == TidalContentType::Artist && r->id == "42", "tidal://artist parses");

    CHECK(!parseURL("tidal://track/").has_value(), "missing id rejected");
    CHECK(!parseURL("tidal://bogus/1").has_value(), "unknown content type rejected");
    CHECK(!parseURL("").has_value(), "empty string rejected");
    CHECK(!parseURL("not a url").has_value(), "garbage rejected");
}

static void testParseWebURLs(void) {
    auto r = parseURL("https://tidal.com/browse/track/123456");
    CHECK(r.has_value() && r->type == TidalContentType::Track && r->id == "123456",
          "tidal.com/browse/track parses");

    r = parseURL("https://listen.tidal.com/track/777");
    CHECK(r.has_value() && r->type == TidalContentType::Track && r->id == "777",
          "listen.tidal.com/track parses");

    r = parseURL("https://tidal.com/album/55");
    CHECK(r.has_value() && r->type == TidalContentType::Album && r->id == "55",
          "tidal.com/album parses");

    CHECK(!parseURL("https://example.com/track/1").has_value(), "non-tidal host rejected");
    CHECK(!parseURL("https://tidal.com/browse").has_value(), "no content segment rejected");
}

static void testRoundTrip(void) {
    CHECK(makeTrackURL("123") == "tidal://track/123", "makeTrackURL");

    auto r = parseURL(makeTrackURL("456"));
    CHECK(r.has_value() && r->id == "456", "makeTrackURL round-trips through parseURL");

    TidalURL u;
    u.type = TidalContentType::Album;
    u.id = "99";
    CHECK(toExternalURL(u) == "https://tidal.com/browse/album/99", "toExternalURL album");

    TidalURL unknown;
    unknown.type = TidalContentType::Unknown;
    unknown.originalURL = "whatever";
    CHECK(toExternalURL(unknown) == "whatever", "unknown type returns original");
}

static void testIDValidation(void) {
    // Valid IDs of each type
    auto r = parseURL("tidal://track/123456");
    CHECK(r.has_value() && r->id == "123456", "numeric track ID accepted");
    r = parseURL("tidal://album/42");
    CHECK(r.has_value() && r->id == "42", "numeric album ID accepted");
    r = parseURL("tidal://artist/7");
    CHECK(r.has_value() && r->id == "7", "numeric artist ID accepted");
    r = parseURL("tidal://playlist/0dc1590b-3f97-49b5-ac34-8bec1f2a5b6e");
    CHECK(r.has_value() && r->id == "0dc1590b-3f97-49b5-ac34-8bec1f2a5b6e",
          "UUID playlist ID accepted");

    // Encoded-slash path traversal: NSURL percent-decodes the path, so the
    // ID would contain "/" and ".." and be spliced into an API URL.
    CHECK(!parseURL("tidal://track/1%2F..%2F..%2Fusers%2Fme").has_value(),
          "encoded-slash traversal in track ID rejected");
    CHECK(!parseURL("tidal://playlist/x%2F..%2Fetc").has_value(),
          "encoded-slash traversal in playlist ID rejected");

    // Query/param injection attempts
    CHECK(!parseURL("tidal://track/123%3Fquality%3DLOW").has_value(),
          "encoded query injection in track ID rejected");
    CHECK(!parseURL("tidal://track/123abc").has_value(),
          "non-numeric track ID rejected");
    CHECK(!parseURL("tidal://album/12%2034").has_value(),
          "album ID with encoded space rejected");
    CHECK(!parseURL("tidal://playlist/abc_def!").has_value(),
          "playlist ID with invalid charset rejected");
    CHECK(!parseURL("tidal://artist/../1").has_value(),
          "dot-dot artist ID rejected");
    // For web URLs the decoded "/" splits the path component, so only the
    // clean numeric segment survives — nothing after the slash leaks in.
    r = parseURL("https://tidal.com/browse/track/123%2F456");
    CHECK(!r.has_value() || r->id == "123",
          "web URL with encoded slash cannot smuggle extra path into the ID");
}

static void testIsTidalURL(void) {
    CHECK(isTidalURL("tidal://track/1"), "tidal:// scheme");
    CHECK(isTidalURL("https://tidal.com/track/1"), "tidal.com host");
    CHECK(isTidalURL("https://www.tidal.com/x"), "www.tidal.com host");
    CHECK(isTidalURL("https://listen.tidal.com/x"), "listen.tidal.com host");
    CHECK(!isTidalURL("https://lgf.audio.tidal.com/seg.mp4"), "CDN host is NOT a tidal URL");
    CHECK(!isTidalURL("https://example.com/"), "other host rejected");
    CHECK(!isTidalURL("/Users/x/music.flac"), "local path rejected");
    CHECK(!isTidalURL(""), "empty rejected");
    CHECK(!isTidalURL(nullptr), "null rejected");
}

static void testQualityPin(void) {
    auto r = parseURL("tidal://track/123456");
    CHECK(r.has_value() && !r->quality.has_value(), "no q= means no pin");

    r = parseURL("tidal://track/123456?q=LOSSLESS");
    CHECK(r.has_value(), "pinned URL parses");
    CHECK(r->id == "123456", "pin does not disturb the id, got %s", r->id.c_str());
    CHECK(r->quality.has_value() && *r->quality == JLTidalQualityLossless, "LOSSLESS pin read");

    r = parseURL("tidal://track/1?q=HI_RES_LOSSLESS");
    CHECK(r.has_value() && r->quality.has_value() && *r->quality == JLTidalQualityHiResLossless,
          "HI_RES_LOSSLESS pin read");

    r = parseURL("tidal://track/1?q=LOW");
    CHECK(r.has_value() && r->quality.has_value() && *r->quality == JLTidalQualityLow, "LOW pin read");

    // An unusable pin must cost the entry its pin, not its playability.
    r = parseURL("tidal://track/123456?q=BOGUS");
    CHECK(r.has_value() && r->id == "123456", "unknown q= still yields a playable track");
    CHECK(!r->quality.has_value(), "unknown q= yields no pin");

    r = parseURL("tidal://track/123456?q=lossless");
    CHECK(r.has_value() && !r->quality.has_value(), "q= is case-sensitive, lowercase ignored");

    r = parseURL("tidal://track/123456?other=1");
    CHECK(r.has_value() && !r->quality.has_value(), "unrelated query param ignored");

    // The pin must never widen what counts as a valid ID.
    CHECK(!parseURL("tidal://track/12x?q=LOSSLESS").has_value(),
          "invalid id still rejected when pinned");

    CHECK(makeTrackURL("555", JLTidalQualityHiRes) == "tidal://track/555?q=HI_RES",
          "makeTrackURL emits the pin");

    auto round = parseURL(makeTrackURL("555", JLTidalQualityHigh));
    CHECK(round.has_value() && round->id == "555" &&
          round->quality.has_value() && *round->quality == JLTidalQualityHigh,
          "pinned URL round-trips");
}

// Only a track is playable. Album/playlist/artist URLs are Tidal URLs but must
// not be claimed by the input, or they enter a playlist and die at play time.
static void testPlayableTrackPredicate(void) {
    CHECK(isPlayableTidalTrackURL("tidal://track/123456"), "internal track URL is playable");
    CHECK(isPlayableTidalTrackURL("tidal://track/123456?q=LOSSLESS"), "pinned track is playable");
    CHECK(isPlayableTidalTrackURL("https://tidal.com/browse/track/123456"), "web track URL is playable");
    CHECK(isPlayableTidalTrackURL("https://listen.tidal.com/track/777"), "listen track URL is playable");

    CHECK(!isPlayableTidalTrackURL("tidal://album/987"), "album URL is not playable");
    CHECK(!isPlayableTidalTrackURL("tidal://playlist/abc-def"), "playlist URL is not playable");
    CHECK(!isPlayableTidalTrackURL("tidal://artist/42"), "artist URL is not playable");
    CHECK(!isPlayableTidalTrackURL("tidal://track/12x"), "invalid id is not playable");
    CHECK(!isPlayableTidalTrackURL("https://example.com/track/1"), "non-tidal host is not playable");
    CHECK(!isPlayableTidalTrackURL("/Users/x/music.flac"), "local path is not playable");
    CHECK(!isPlayableTidalTrackURL(""), "empty is not playable");
    CHECK(!isPlayableTidalTrackURL(nullptr), "null is not playable");
}

// Share links are the public https form, the same for every spelling of a
// track, so a playlist entry and a browser row produce the same string.
static void testShareLinks(void) {
    CHECK(makeTrackShareURL("123456") == "https://tidal.com/browse/track/123456",
          "makeTrackShareURL builds the tidal.com browse link");

    auto r = parseURL(makeTrackShareURL("777"));
    CHECK(r.has_value() && r->type == TidalContentType::Track && r->id == "777",
          "share link parses back to the same track");

    std::vector<std::string> links = trackShareURLsForPaths({
        "tidal://track/1",
        "/Users/x/music.flac",
        "tidal://track/2?q=LOSSLESS",
        "https://listen.tidal.com/track/3",
        "tidal://album/987",
        "https://tidal.com/browse/track/1",
        "tidal://track/12x",
        "https://example.com/track/4",
        "tidal://track/2",
    });
    CHECK(links.size() == 3, "only distinct TIDAL tracks kept, got %zu", links.size());
    if (links.size() == 3) {
        CHECK(links[0] == "https://tidal.com/browse/track/1", "internal URL -> share link, got %s",
              links[0].c_str());
        CHECK(links[1] == "https://tidal.com/browse/track/2", "pin dropped from share link, got %s",
              links[1].c_str());
        CHECK(links[2] == "https://tidal.com/browse/track/3", "listen URL -> share link, got %s",
              links[2].c_str());
    }

    CHECK(trackShareURLsForPaths({}).empty(), "empty selection yields no links");
    CHECK(trackShareURLsForPaths({"/Users/x/a.flac", "tidal://playlist/abc-def"}).empty(),
          "selection without TIDAL tracks yields no links");
}

int main(void) {
    @autoreleasepool {
        testParseTidalScheme();
        testParseWebURLs();
        testRoundTrip();
        testIDValidation();
        testIsTidalURL();
        testQualityPin();
        testPlayableTrackPredicate();
        testShareLinks();
    }
    return testHarnessFinish("URLUtils");
}
