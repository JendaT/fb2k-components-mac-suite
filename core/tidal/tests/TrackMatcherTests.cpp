//
//  TrackMatcherTests.cpp
//
//  Unit tests for matching local files to TIDAL tracks (jl_tidal_lookup):
//  ISRC normalisation, artist splitting, the search query, result picking
//  by artist/title/length, cache keys, and key notation.
//

#include "tidal/TrackMatcher.h"
#include "common/tests/Check.h"
#include <algorithm>

using namespace jl;
using namespace jl::tidal;

using Texts = std::vector<std::string>;

static Track track(std::string id, std::string title, OptionalText version, Texts artists, int duration) {
    Track t;
    t.id = std::move(id);
    t.title = std::move(title);
    t.version = std::move(version);
    t.artist = artists.front();
    t.allArtists = std::move(artists);
    t.duration = duration;
    return t;
}

// The id of the best match.
static std::string match(const std::vector<Track> &tracks, const Texts &artists, std::string_view title, double seconds) {
    std::vector<const Track *> candidates;
    for (const Track &t : tracks) candidates.push_back(&t);
    const auto best = bestMatch(candidates, artists, title, seconds);
    return best ? tracks[*best].id : "none";
}

static bool has(const Texts &names, std::string_view name) { return std::ranges::find(names, name) != names.end(); }

TEST(isrc) {
    CHECK_EQ(normalizedIsrc("USAB12345678"), "USAB12345678");  // plain ISRC kept
    CHECK_EQ(normalizedIsrc("us-ab1-23-45678"), "USAB12345678");  // hyphens dropped, upper-cased
    CHECK(normalizedIsrc("USAB1234567") == std::nullopt);  // 11 characters is not an ISRC
    CHECK(normalizedIsrc("12AB12345678") == std::nullopt);  // country code must be letters
    CHECK(normalizedIsrc({}) == std::nullopt);  // nothing -> nothing
}

TEST(artistNames) {
    Texts names = artistNames(Texts{"Simon & Garfunkel"});
    CHECK(has(names, "simon & garfunkel"));  // whole value kept, folded
    CHECK(has(names, "simon") && has(names, "garfunkel"));  // split on &

    names = artistNames(Texts{"Björk feat. Thom Yorke", "Extra"});
    CHECK(has(names, "bjork"));  // diacritics folded, split on feat.
    CHECK(has(names, "thom yorke"));  // featured artist split out
    CHECK(has(names, "extra"));  // every tag value used

    names = artistNames(Texts{"Defeated Sanity"});
    CHECK_EQ(names.size(), 1);  // 'feat' inside a word is not a separator
    names = artistNames(Texts{"Junus Orca x Vatta"});
    CHECK(has(names, "vatta"));  // split on a standalone x
}

TEST(searchQuery) {
    CHECK_EQ(searchQuery("Artist", "Song (Original Mix)"), "Artist Song");  // trailing version group left out of the query
    CHECK_EQ(searchQuery("Artist", "Song [Remastered] (Live)"), "Artist Song");  // every trailing group removed
    CHECK_EQ(searchQuery("Artist", "(Intro)"), "Artist (Intro)");  // a title that is all group is kept whole
}

TEST(bestMatch) {
    const Texts artists = artistNames(Texts{"Artist"});
    const std::vector<Track> candidates = {
        track("1", "Song", {}, Texts{"Someone Else"}, 300),      // wrong artist
        track("2", "Song", "Radio Edit", Texts{"Artist"}, 200),  // wrong length
        track("3", "Song", "Original Mix", Texts{"Artist"}, 301),
        track("4", "Song", "Original Mix", Texts{"Artist"}, 300),
    };
    std::string m = match(candidates, artists, "Song (Original Mix)", 300.4);
    CHECK_EQ(m, "4");  // title + version, shared artist, closest length

    m = match(candidates, artists, "song [original mix]", 302);
    CHECK_EQ(m, "3");  // case and bracket style ignored; 1 s beats 2 s

    m = match(candidates, artists, "Song", 300);
    CHECK_EQ(m, "4");  // title alone matches a track that has a version

    m = match(candidates, artists, "Song (Original Mix)", 310);
    CHECK_EQ(m, "none");  // 10 s off is a different recording

    m = match(candidates, artists, "Song (Original Mix)", 0);
    CHECK_EQ(m, "none");  // unknown local length never matches

    m = match(candidates, artists, "Other Song", 300);
    CHECK_EQ(m, "none");  // different title never matches

    const std::vector<Track> collab = {track("9", "Duet", {}, Texts{"Lead", "Guest"}, 240)};
    m = match(collab, artistNames(Texts{"Guest"}), "Duet", 241);
    CHECK_EQ(m, "9");  // any shared credited artist is enough
}

TEST(cacheKey) {
    const Texts artists = artistNames(Texts{"Artist"});
    CHECK_EQ(cacheKey("123", "USAB12345678", artists, "T", 10), "id:123");  // tidal:// track id wins
    CHECK_EQ(cacheKey({}, "us-ab1-23-45678", artists, "T", 10), "isrc:USAB12345678");  // ISRC next, normalised
    CHECK_EQ(cacheKey({}, "junk", artists, "The  Song", 200.6), "search:artist\tthe song\t201");  // malformed ISRC falls through to the search key
    CHECK(cacheKey({}, {}, Texts{}, "T", 10) == std::nullopt);  // no ISRC and no artist -> nothing to match on
    CHECK(cacheKey({}, {}, artists, "T", 0) == std::nullopt);  // no length -> nothing to match on
}

TEST(keyName) {
    CHECK_EQ(keyName("FSharp", "MINOR"), "F#m");  // sharp minor
    CHECK_EQ(keyName("Eb", "MAJOR"), "Eb");  // flat major
    CHECK_EQ(keyName("D", "DORIAN"), "D Dorian");  // mode spelled out
    CHECK_EQ(keyName("A", "HARMONIC_MINOR"), "A Harmonic Minor");  // multi-word mode
    CHECK_EQ(keyName("C", {}), "C");  // unknown scale -> tonic only
    CHECK_EQ(keyName("UNKNOWN", "MINOR"), "");  // unknown key -> empty
    CHECK_EQ(keyName({}, {}), "");  // nothing -> empty
}
