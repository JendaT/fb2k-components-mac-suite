//
//  LocalTrackIndexTests.mm
//  foo_plorg_mac
//
//  Unit tests for LocalTrackIndex (the local file for a TIDAL track). Compiled
//  standalone; gating phase of Scripts/build.sh.
//

#import <Foundation/Foundation.h>
#include "../src/Core/LocalTrackIndex.h"

#include <cstdio>
#include <string>
#include <vector>

using namespace plorg_link;

static int g_failures = 0;
static int g_checks = 0;
static std::string g_context;

#define CHECK(cond, what)                                                        \
    do {                                                                         \
        g_checks++;                                                              \
        if (!(cond)) {                                                           \
            g_failures++;                                                        \
            printf("FAIL [%s] %s\n", g_context.c_str(), what);                   \
        }                                                                        \
    } while (0)

static TrackFacts facts(const char *location, const char *artist, const char *title, double seconds,
                        const char *isrc = "", const char *tidalId = "") {
    TrackFacts f;
    f.location = location;
    f.artist = artist;
    f.title = title;
    f.seconds = seconds;
    f.isrc = isrc;
    f.tidalId = tidalId;
    return f;
}

static const char *kindName(TrackMatchKind kind) {
    switch (kind) {
        case TrackMatchKind::None: return "None";
        case TrackMatchKind::TidalId: return "TidalId";
        case TrackMatchKind::Isrc: return "Isrc";
        case TrackMatchKind::Search: return "Search";
    }
    return "?";
}

// location "" = None expected.
static void expect(const LocalTrackIndex &index, const TrackFacts &query, TrackMatchKind kind,
                   const char *location, const char *what) {
    g_checks++;
    std::string got = "untouched";
    TrackMatchKind gotKind = index.find(query, got);
    std::string want = kind == TrackMatchKind::None ? "untouched" : location;
    if (gotKind == kind && got == want) return;
    g_failures++;
    printf("FAIL [%s] %s: got %s %s, expected %s %s\n", g_context.c_str(), what, kindName(gotKind),
           got.c_str(), kindName(kind), want.c_str());
}

static void expectNone(const LocalTrackIndex &index, const TrackFacts &query, const char *what) {
    expect(index, query, TrackMatchKind::None, "", what);
}

static LocalTrackIndex indexOf(const std::vector<TrackFacts> &tracks) {
    LocalTrackIndex index;
    for (const TrackFacts &t : tracks) index.add(t);
    return index;
}

static const TrackMatchKind Search = TrackMatchKind::Search;

static void testIds(void) {
    g_context = "TIDAL id and ISRC";
    LocalTrackIndex index = indexOf({
        facts("/one.flac", "Artist", "Song", 300, "USAB12345678", "1001"),
        facts("/two.flac", "Artist", "Song", 300, "usab1-23-45679", "1002"),
        facts("/three.flac", "Artist", "Other", 200, "junk", ""),
    });
    CHECK(index.size() == 3, "size");
    expect(index, facts("", "Nobody", "Nothing", 0, "", "1002"), TrackMatchKind::TidalId, "/two.flac", "TIDAL id alone");
    expect(index, facts("", "", "", 0, "", " 1001 "), TrackMatchKind::TidalId, "/one.flac", "with spaces around it");
    expect(index, facts("", "Nobody", "Nothing", 0, "us-ab1-23-45678"), TrackMatchKind::Isrc, "/one.flac", "ISRC alone, any spelling");
    expect(index, facts("", "", "", 0, "USAB12345679", "1001"), TrackMatchKind::TidalId, "/one.flac", "TIDAL id before ISRC");
    expect(index, facts("", "Artist", "Other", 200, "USAB12345679"), TrackMatchKind::Isrc, "/two.flac", "ISRC before search");
    expect(index, facts("", "Artist", "Other", 200, "GBXX00000000", "9"), Search, "/three.flac", "unknown id and ISRC: search");
    expectNone(index, facts("", "", "", 0, "junk"), "a malformed ISRC matches nothing");
    expectNone(index, facts("", "", "", 0, "12AB12345678"), "nor one without a country");
    expectNone(index, facts("", "", "", 0), "nothing to go by");
    expectNone(LocalTrackIndex(), facts("", "Artist", "Song", 300, "USAB12345678", "1001"), "empty index");

    g_context = "several with one ISRC";
    index = indexOf({
        facts("/album.flac", "Artist", "Song", 300, "USAB12345678"),
        facts("/edit.flac", "Artist", "Song", 200, "USAB12345678"),
        facts("/copy.flac", "Artist", "Song", 300.1, "USAB12345679"),
        facts("/again.flac", "Artist", "Song", 300, "USAB12345679"),
    });
    expect(index, facts("", "", "", 201, "USAB12345678"), TrackMatchKind::Isrc, "/edit.flac", "the closest in length");
    expectNone(index, facts("", "", "", 0, "USAB12345678"), "length unknown: unclear");
    expectNone(index, facts("", "Artist", "Song", 300, "USAB12345679"), "equally good: unclear");
}

static void testArtists(void) {
    g_context = "artists";
    LocalTrackIndex index = indexOf({
        facts("/duo.flac", "Alder & Birch", "One", 100),
        facts("/feat.flac", "M\u00F6ss feat. Ann Other", "Two", 100),
        facts("/multi.flac", "First; Second", "Three", 100),
        facts("/word.flac", "Defeated Crowd", "Four", 100),
        facts("/letters.flac", "Xylo Max", "Nine", 100),
        facts("/x.flac", "Quill x Vane", "Five", 100),
        facts("/slash.flac", "NO/ON", "Six", 100),
        facts("/vs.flac", "Left vs. Right ft. Middle", "Seven", 100),
        facts("/none.flac", "", "Eight", 100),
    });
    expect(index, facts("", "ALDER & BIRCH", "One", 100), Search, "/duo.flac", "whole name");
    expect(index, facts("", "Birch", "One", 100), Search, "/duo.flac", "one of them");
    expect(index, facts("", "moss", "Two", 100), Search, "/feat.flac", "diacritics folded");
    expect(index, facts("", "Mo\u0308ss", "Two", 100), Search, "/feat.flac", "in either Unicode form");
    expect(index, facts("", "Ann Other", "Two", 100), Search, "/feat.flac", "featured artist");
    expect(index, facts("", "Someone, Second", "Three", 100), Search, "/multi.flac", "one shared name is enough");
    expectNone(index, facts("", "ed Crowd", "Four", 100), "\"feat\" inside a word is no separator");
    expectNone(index, facts("", "Ylo Max", "Nine", 100), "nor an x at the start of one");
    expectNone(index, facts("", "Xylo Ma", "Nine", 100), "or at the end");
    expect(index, facts("", "Vane", "Five", 100), Search, "/x.flac", "a standalone x is one");
    expect(index, facts("", "no/on", "Six", 100), Search, "/slash.flac", "name with a separator in it");
    expect(index, facts("", "Right", "Seven", 100), Search, "/vs.flac", "vs.");
    expect(index, facts("", "Middle", "Seven", 100), Search, "/vs.flac", "ft.");
    expectNone(index, facts("", "Someone Else", "One", 100), "another artist");
    expectNone(index, facts("", "", "Eight", 100), "no artist");
    expectNone(index, facts("", "&", "One", 100), "nothing but a separator");
}

static void testTitles(void) {
    g_context = "titles";
    LocalTrackIndex index = indexOf({
        facts("/plain.flac", "Artist", "Song", 300),
        facts("/mix.flac", "Artist", "Track  [Original Mix]", 300),
        facts("/quote.flac", "Artist", "Don\u2019t Stop", 300),
        facts("/accent.flac", "Artist", "\u00C9t\u00E9", 300),
        facts("/group.flac", "Artist", "(Intro)", 300),
    });
    expect(index, facts("", "Artist", " SONG ", 300), Search, "/plain.flac", "case and spaces");
    expect(index, facts("", "Artist", "Song (Radio Edit)", 300), Search, "/plain.flac", "the version left out");
    expect(index, facts("", "Artist", "track (original mix)", 300), Search, "/mix.flac", "the version, other brackets");
    expectNone(index, facts("", "Artist", "Track", 300), "a local version the track does not have");
    expectNone(index, facts("", "Artist", "Track (Live)", 300), "another version");
    expect(index, facts("", "Artist", "Don't Stop", 300), Search, "/quote.flac", "typographic quote");
    expect(index, facts("", "Artist", "ete", 300), Search, "/accent.flac", "accents");
    expect(index, facts("", "Artist", "(intro)", 300), Search, "/group.flac", "a title that is all brackets");
    expectNone(index, facts("", "Artist", "Other Song", 300), "another title");
    expectNone(index, facts("", "Artist", "", 300), "no title");

    // The version counts when there is a choice.
    index = indexOf({
        facts("/plain.flac", "Artist", "Song", 300),
        facts("/live.flac", "Artist", "Song (Live)", 301),
    });
    expect(index, facts("", "Artist", "Song (Live)", 300), Search, "/live.flac", "the same version, though less close");
    expect(index, facts("", "Artist", "Song", 300), Search, "/plain.flac", "no version");
}

static void testLengths(void) {
    g_context = "lengths";
    LocalTrackIndex index = indexOf({
        facts("/a.flac", "Artist", "Song", 300),
        facts("/unknown.flac", "Artist", "Dateless", 0),
    });
    for (double seconds : {298.0, 299.0, 300.4, 302.0}) {
        expect(index, facts("", "Artist", "Song", seconds), Search, "/a.flac", "within 2 s");
    }
    for (double seconds : {297.9, 302.1, 310.0, 0.0, -5.0}) {
        expectNone(index, facts("", "Artist", "Song", seconds), "further away, or unknown");
    }
    expectNone(index, facts("", "Artist", "Dateless", 100), "local length unknown");

    // Every length, wherever the hash slots begin.
    for (int tenths = 10; tenths < 200; tenths++) {
        LocalTrackIndex one = indexOf({facts("/a.flac", "Artist", "Song", tenths / 10.0)});
        for (int off : {-19, -10, 0, 10, 19}) {
            double seconds = (tenths + off) / 10.0;
            if (seconds <= 0) continue;
            expect(one, facts("", "Artist", "Song", seconds), Search, "/a.flac", "any length");
        }
    }

    index = indexOf({
        facts("/far.flac", "Artist", "Song", 301.5),
        facts("/near.flac", "Artist", "Song", 300.2),
        facts("/other.flac", "Someone Else", "Song", 300),
    });
    expect(index, facts("", "Artist", "Song", 300), Search, "/near.flac", "the closest");
    expectNone(index, facts("", "Artist", "Song", 300.9), "as far as the other one: unclear");

    index = indexOf({
        facts("/a.flac", "Artist", "Song", 300),
        facts("/a.mp3", "Artist", "Song", 300.04),
    });
    expectNone(index, facts("", "Artist", "Song", 300), "two copies: unclear");
    index = indexOf({
        facts("/a.flac", "Artist", "Song", 300),
        facts("/a.flac", "Artist", "Song", 300),
    });
    expect(index, facts("", "Artist", "Song", 300), Search, "/a.flac", "one file listed twice");
}

static void testLarge(void) {
    g_context = "large library";
    const int count = 140000;
    LocalTrackIndex index;
    NSDate *start = [NSDate date];
    for (int i = 0; i < count; i++) {
        // Every fourth one has the same title.
        std::string n = std::to_string(i);
        TrackFacts f = facts("", "", "", 100 + i % 20);
        f.location = "/music/" + n + ".flac";
        f.artist = "Artist " + n + " feat. Guest " + n;
        f.title = i % 4 == 0 ? "Intro" : i % 4 == 1 ? "T\u00EFtle " + n : "Title " + n + " (Original Mix)";
        if (i % 3 == 0) f.tidalId = std::to_string(1000000 + i);
        index.add(f);
    }
    double adding = -start.timeIntervalSinceNow;
    CHECK(index.size() == (size_t)count, "size");

    start = [NSDate date];
    const int finds = 1000;
    for (int k = 0; k < finds; k++) {
        int i = k * 137 + 1;
        std::string n = std::to_string(i), location = "/music/" + n + ".flac";
        TrackFacts f = facts("", "", "", 100 + i % 20);
        f.artist = "Guest " + n;
        f.title = i % 4 == 0 ? "Intro" : i % 4 == 1 ? "T\u00EFtle " + n : "Title " + n + " (Original Mix)";
        expect(index, f, Search, location.c_str(), "found");
    }
    double finding = -start.timeIntervalSinceNow;
    printf("LocalTrackIndex: %d tracks added in %.0f ms, %.3f ms per find\n", count, adding * 1000,
           finding * 1000 / finds);
}

int main(void) {
    @autoreleasepool {
        testIds();
        testArtists();
        testTitles();
        testLengths();
        testLarge();
        printf("LocalTrackIndex tests: %d checks, %d failures\n", g_checks, g_failures);
        return g_failures > 0 ? 1 : 0;
    }
}
