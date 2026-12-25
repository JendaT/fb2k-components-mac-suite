//
//  URLUtilsTests.cpp
//
//  Unit tests for tidal:// and tidal.com URL parsing and generation.
//

#include "tidal/URLUtils.h"
#include "common/tests/Check.h"

using namespace jl::tidal;

TEST(parseTidalScheme) {
    auto r = parseUrl("tidal://track/123456");
    CHECK(r.has_value());  // tidal://track parses
    CHECK(r->type == ContentType::Track);  // type is Track
    CHECK(r->id == "123456");  // id extracted

    r = parseUrl("tidal://album/987");
    CHECK(r.has_value() && r->type == ContentType::Album && r->id == "987");  // tidal://album parses

    r = parseUrl("tidal://playlist/abc-def-123");
    CHECK(r.has_value() && r->type == ContentType::Playlist && r->id == "abc-def-123");  // tidal://playlist with UUID parses

    r = parseUrl("tidal://artist/42");
    CHECK(r.has_value() && r->type == ContentType::Artist && r->id == "42");  // tidal://artist parses

    CHECK(!parseUrl("tidal://track/").has_value());  // missing id rejected
    CHECK(!parseUrl("tidal://bogus/1").has_value());  // unknown content type rejected
    CHECK(!parseUrl("").has_value());  // empty string rejected
    CHECK(!parseUrl("not a url").has_value());  // garbage rejected
}

TEST(parseWebURLs) {
    auto r = parseUrl("https://tidal.com/browse/track/123456");
    CHECK(r.has_value() && r->type == ContentType::Track && r->id == "123456");  // tidal.com/browse/track parses

    r = parseUrl("https://listen.tidal.com/track/777");
    CHECK(r.has_value() && r->type == ContentType::Track && r->id == "777");  // listen.tidal.com/track parses

    r = parseUrl("https://tidal.com/album/55");
    CHECK(r.has_value() && r->type == ContentType::Album && r->id == "55");  // tidal.com/album parses

    CHECK(!parseUrl("https://example.com/track/1").has_value());  // non-tidal host rejected
    CHECK(!parseUrl("https://tidal.com/browse").has_value());  // no content segment rejected
}

TEST(roundTrip) {
    CHECK(trackUrl("123") == "tidal://track/123");  // makeTrackURL

    auto r = parseUrl(trackUrl("456"));
    CHECK(r.has_value() && r->id == "456");  // makeTrackURL round-trips through parseURL

    TidalUrl u;
    u.type = ContentType::Album;
    u.id = "99";
    CHECK(externalUrl(u) == "https://tidal.com/browse/album/99");  // toExternalURL album

    u.type = ContentType::Playlist;
    u.id = "0a1b-2c3d";
    CHECK(externalUrl(u) == "https://tidal.com/browse/playlist/0a1b-2c3d");
    u.type = ContentType::Artist;
    u.id = "42";
    CHECK(externalUrl(u) == "https://tidal.com/browse/artist/42");

    TidalUrl unknown;
    unknown.type = ContentType::Unknown;
    unknown.originalUrl = "whatever";
    CHECK(externalUrl(unknown) == "whatever");  // unknown type returns original
}

TEST(idValidation) {
    // Valid IDs of each type
    auto r = parseUrl("tidal://track/123456");
    CHECK(r.has_value() && r->id == "123456");  // numeric track ID accepted
    r = parseUrl("tidal://album/42");
    CHECK(r.has_value() && r->id == "42");  // numeric album ID accepted
    r = parseUrl("tidal://artist/7");
    CHECK(r.has_value() && r->id == "7");  // numeric artist ID accepted
    r = parseUrl("tidal://playlist/0dc1590b-3f97-49b5-ac34-8bec1f2a5b6e");
    CHECK(r.has_value() && r->id == "0dc1590b-3f97-49b5-ac34-8bec1f2a5b6e");  // UUID playlist ID accepted

    // Encoded-slash path traversal: the parser percent-decodes the path, so the
    // ID would contain "/" and ".." and be spliced into an API URL.
    CHECK(!parseUrl("tidal://track/1%2F..%2F..%2Fusers%2Fme").has_value());  // encoded-slash traversal in track ID rejected
    CHECK(!parseUrl("tidal://playlist/x%2F..%2Fetc").has_value());  // encoded-slash traversal in playlist ID rejected

    // Query/param injection attempts
    CHECK(!parseUrl("tidal://track/123%3Fquality%3DLOW").has_value());  // encoded query injection in track ID rejected
    CHECK(!parseUrl("tidal://track/123abc").has_value());  // non-numeric track ID rejected
    CHECK(!parseUrl("tidal://album/12%2034").has_value());  // album ID with encoded space rejected
    CHECK(!parseUrl("tidal://playlist/abc_def!").has_value());  // playlist ID with invalid charset rejected
    CHECK(!parseUrl("tidal://artist/../1").has_value());  // dot-dot artist ID rejected
    // For web URLs the decoded "/" splits the path component, so only the
    // clean numeric segment survives — nothing after the slash leaks in.
    r = parseUrl("https://tidal.com/browse/track/123%2F456");
    CHECK(!r.has_value() || r->id == "123");  // web URL with encoded slash cannot smuggle extra path into the ID
}

TEST(isTidalURL) {
    CHECK(isTidalUrl("tidal://track/1"));  // tidal:// scheme
    CHECK(isTidalUrl("https://tidal.com/track/1"));  // tidal.com host
    CHECK(isTidalUrl("https://www.tidal.com/x"));  // www.tidal.com host
    CHECK(isTidalUrl("https://listen.tidal.com/x"));  // listen.tidal.com host
    CHECK(!isTidalUrl("https://lgf.audio.tidal.com/seg.mp4"));  // CDN host is NOT a tidal URL
    CHECK(!isTidalUrl("https://example.com/"));  // other host rejected
    CHECK(!isTidalUrl("/Users/x/music.flac"));  // local path rejected
    CHECK(!isTidalUrl(""));  // empty rejected
}

TEST(qualityPin) {
    auto r = parseUrl("tidal://track/123456");
    CHECK(r.has_value() && !r->quality.has_value());  // no q= means no pin

    r = parseUrl("tidal://track/123456?q=LOSSLESS");
    CHECK(r.has_value());  // pinned URL parses
    CHECK(r->id == "123456");  // pin does not disturb the id
    CHECK(r->quality.has_value() && *r->quality == Quality::Lossless);  // LOSSLESS pin read

    r = parseUrl("tidal://track/1?q=HI_RES_LOSSLESS");
    CHECK(r.has_value() && r->quality.has_value() && *r->quality == Quality::HiResLossless);  // HI_RES_LOSSLESS pin read

    r = parseUrl("tidal://track/1?q=LOW");
    CHECK(r.has_value() && r->quality.has_value() && *r->quality == Quality::Low);  // LOW pin read

    // An unusable pin must cost the entry its pin, not its playability.
    r = parseUrl("tidal://track/123456?q=BOGUS");
    CHECK(r.has_value() && r->id == "123456");  // unknown q= still yields a playable track
    CHECK(!r->quality.has_value());  // unknown q= yields no pin

    r = parseUrl("tidal://track/123456?q=lossless");
    CHECK(r.has_value() && !r->quality.has_value());  // q= is case-sensitive, lowercase ignored

    r = parseUrl("tidal://track/123456?other=1");
    CHECK(r.has_value() && !r->quality.has_value());  // unrelated query param ignored

    // The pin must never widen what counts as a valid ID.
    CHECK(!parseUrl("tidal://track/12x?q=LOSSLESS").has_value());  // invalid id still rejected when pinned

    CHECK(trackUrl("555", Quality::HiRes) == "tidal://track/555?q=HI_RES");  // makeTrackURL emits the pin

    auto round = parseUrl(trackUrl("555", Quality::High));
    CHECK(round.has_value() && round->id == "555" && round->quality.has_value() && *round->quality == Quality::High);  // pinned URL round-trips
}

// Only a track is playable. Album/playlist/artist URLs are Tidal URLs but must
// not be claimed by the input, or they enter a playlist and die at play time.
TEST(playableTrackPredicate) {
    CHECK(isPlayableTrackUrl("tidal://track/123456"));  // internal track URL is playable
    CHECK(isPlayableTrackUrl("tidal://track/123456?q=LOSSLESS"));  // pinned track is playable
    CHECK(isPlayableTrackUrl("https://tidal.com/browse/track/123456"));  // web track URL is playable
    CHECK(isPlayableTrackUrl("https://listen.tidal.com/track/777"));  // listen track URL is playable

    CHECK(!isPlayableTrackUrl("tidal://album/987"));  // album URL is not playable
    CHECK(!isPlayableTrackUrl("tidal://playlist/abc-def"));  // playlist URL is not playable
    CHECK(!isPlayableTrackUrl("tidal://artist/42"));  // artist URL is not playable
    CHECK(!isPlayableTrackUrl("tidal://track/12x"));  // invalid id is not playable
    CHECK(!isPlayableTrackUrl("https://example.com/track/1"));  // non-tidal host is not playable
    CHECK(!isPlayableTrackUrl("/Users/x/music.flac"));  // local path is not playable
    CHECK(!isPlayableTrackUrl(""));  // empty is not playable
}

// Share links are the public https form, the same for every spelling of a
// track, so a playlist entry and a browser row produce the same string.
TEST(shareLinks) {
    CHECK(trackShareUrl("123456") == "https://tidal.com/browse/track/123456");  // makeTrackShareURL builds the tidal.com browse link

    auto r = parseUrl(trackShareUrl("777"));
    CHECK(r.has_value() && r->type == ContentType::Track && r->id == "777");  // share link parses back to the same track

    std::vector<std::string> links = trackShareUrls(std::vector<std::string>{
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
    CHECK(links.size() == 3);  // only distinct TIDAL tracks kept
    if (links.size() == 3) {
        CHECK(links[0] == "https://tidal.com/browse/track/1");  // internal URL -> share link
        CHECK(links[1] == "https://tidal.com/browse/track/2");  // pin dropped from share link
        CHECK(links[2] == "https://tidal.com/browse/track/3");  // listen URL -> share link
    }

    CHECK(trackShareUrls({}).empty());  // empty selection yields no links
    CHECK(trackShareUrls(std::vector<std::string>{"/Users/x/a.flac", "tidal://playlist/abc-def"}).empty());  // selection without TIDAL tracks yields no links
}

TEST(loggedParts) {
    struct { const char *url, *host, *fileName; } cases[] = {
        {"https://cdn.example/s/0.mp4?token=a/b=", "cdn.example", "0.mp4"},
        {"https://user:secret@cdn.example:8443/s/a%20b.mp4#c/d", "cdn.example", "a b.mp4"},
        {"https://cdn.example/s/", "cdn.example", "s"},
        {"https://cdn.example//s//?token=x/y", "cdn.example", "s"},
        {"https://cdn.example/a%2F/", "cdn.example", "a"},
        {"https://cdn.example///", "cdn.example", "?"},
        {"https://[::1]:8443/0.mp4", "[::1]", "0.mp4"},
        {"https://cdn.example/$Number$.mp4?token=x y", "cdn.example", "$Number$.mp4"},
        {"https://cdn.example/?token=x/y", "cdn.example", "?"},
        {"https://cdn.example?token=x/y", "cdn.example", "?"},
        {"https://cdn.example/%FF?token=x/y", "cdn.example", "?"},
        {"https://?token=x/y", "?", "?"},
        {"0.mp4?token=x/y", "?", "0.mp4"},
        {"", "?", "?"},
    };
    for (const auto &c : cases) {
        CHECK_EQ(loggedHost(c.url), c.host);
        CHECK_EQ(loggedFileName(c.url), c.fileName);
    }
}
