//
//  LibraryLayoutTests.mm
//  foo_jl_tidal_mac
//
//  Unit tests for the music.hq path/naming logic: sanitization, release
//  folder naming, slot decisions (artist folder / [Releases] / [Compilations]),
//  track file names, collection scanning, ffmpeg remux arguments.
//

#import <Foundation/Foundation.h>
#import "../src/Core/LibraryLayout.h"
#include "TestHarness.h"

typedef JLTidalLibraryLayout Layout;

static NSDate *dateFromYMD(NSString *ymd) {
    NSDateFormatter *fmt = [[NSDateFormatter alloc] init];
    fmt.dateFormat = @"yyyy-MM-dd";
    fmt.timeZone = [NSTimeZone timeZoneForSecondsFromGMT:0];
    fmt.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
    return [fmt dateFromString:ymd];
}

static void testSanitize(void) {
    CHECK_STREQ([Layout sanitizeComponent:@"AC/DC"], @"AC-DC", "slash replaced");
    CHECK_STREQ([Layout sanitizeComponent:@"Re:Creation"], @"Re-Creation", "colon replaced");
    CHECK_STREQ([Layout sanitizeComponent:@"What?"], @"What-", "question mark replaced");
    CHECK_STREQ([Layout sanitizeComponent:@"\"Heroes\""], @"'Heroes'", "quotes become apostrophes");
    CHECK_STREQ([Layout sanitizeComponent:@"a<b>c|d*e\\f"], @"a-b-c-d-e-f", "remaining forbidden chars replaced");
    CHECK_STREQ([Layout sanitizeComponent:@"  spaced   out  "], @"spaced out", "whitespace collapsed and trimmed");
    CHECK_STREQ([Layout sanitizeComponent:@"Vol. 2..."], @"Vol. 2", "trailing dots stripped");
    CHECK_STREQ([Layout sanitizeComponent:@"tab\there"], @"tab here", "tab collapses to space");
    CHECK_STREQ([Layout sanitizeComponent:nil], @"Unknown", "nil -> Unknown");
    CHECK_STREQ([Layout sanitizeComponent:@""], @"Unknown", "empty -> Unknown");
    CHECK_STREQ([Layout sanitizeComponent:@"///"], @"---", "all-forbidden input keeps replacements");
    CHECK_STREQ([Layout sanitizeComponent:@"..."], @"Unknown", "dots-only collapses to Unknown");
    CHECK_STREQ([Layout sanitizeComponent:@"."], @"Unknown", ". -> Unknown (no subtree escape)");
    CHECK_STREQ([Layout sanitizeComponent:@".."], @"Unknown", ".. -> Unknown (no subtree escape)");
    CHECK_STREQ([Layout sanitizeComponent:@"Čajovna u Šamana"], @"Čajovna u Šamana", "diacritics preserved");

    // Length cap
    NSMutableString *longName = [NSMutableString string];
    for (int i = 0; i < 40; i++) [longName appendString:@"abcdefghij"];
    CHECK([Layout sanitizeComponent:longName].length <= 180, "long names capped");
}

static void testYearAndVA(void) {
    CHECK_STREQ([Layout yearStringFromDate:dateFromYMD(@"1997-06-30")], @"1997", "year extracted");
    CHECK_STREQ([Layout yearStringFromDate:dateFromYMD(@"2011-01-01")], @"2011", "Jan 1 stays in its year (UTC)");
    CHECK([Layout yearStringFromDate:nil] == nil, "nil date -> nil year");

    CHECK([Layout isVariousArtists:@"Various Artists"], "Various Artists");
    CHECK([Layout isVariousArtists:@"various artists"], "case-insensitive");
    CHECK([Layout isVariousArtists:@"VA"], "VA");
    CHECK([Layout isVariousArtists:@"V.A."], "V.A.");
    CHECK([Layout isVariousArtists:@"Various"], "Various");
    CHECK(![Layout isVariousArtists:@"Vangelis"], "Vangelis is not VA");
    CHECK(![Layout isVariousArtists:nil], "nil is not VA");
    CHECK(![Layout isVariousArtists:@""], "empty is not VA");
}

static void testReleaseFolderNames(void) {
    CHECK_STREQ([Layout releaseFolderNameForArtist:@"Carbon Based Lifeforms" year:@"2006" title:@"World of Sleepers"],
                @"Carbon Based Lifeforms [2006] World of Sleepers", "canonical release folder");
    CHECK_STREQ([Layout releaseFolderNameForArtist:@"Aes Dana" year:nil title:@"Pollen"],
                @"Aes Dana [0000] Pollen", "unknown year renders as [0000]");
    CHECK_STREQ([Layout releaseFolderNameForArtist:@"AC/DC" year:@"1980" title:@"Back in Black"],
                @"AC-DC [1980] Back in Black", "artist sanitized inside folder name");
    CHECK_STREQ([Layout compilationFolderNameForYear:@"2011" title:@"Freeflow"],
                @"VA [2011] Freeflow", "compilation folder prefixed VA");
    CHECK_STREQ([Layout compilationFolderNameForYear:nil title:@"Chill Out"],
                @"VA [0000] Chill Out", "compilation with unknown year");
}

static void testAlbumPathSlots(void) {
    // Existing artist folder wins
    CHECK_STREQ([Layout albumPathForArtist:@"Solar Fields" year:@"2005" albumTitle:@"Leaving Home"
                             isCompilation:NO artistFolder:@"Solar Fields"],
                @"Solar Fields/Solar Fields [2005] Leaving Home", "artist folder slot");
    // On-disk folder name (different case) is respected verbatim
    CHECK_STREQ([Layout albumPathForArtist:@"solar fields" year:@"2005" albumTitle:@"Leaving Home"
                             isCompilation:NO artistFolder:@"Solar Fields"],
                @"Solar Fields/solar fields [2005] Leaving Home", "existing folder casing kept for the directory");
    // No artist folder -> [Releases]
    CHECK_STREQ([Layout albumPathForArtist:@"H.U.V.A. Network" year:@"2004" albumTitle:@"Distances"
                             isCompilation:NO artistFolder:nil],
                @"[Releases]/H.U.V.A. Network [2004] Distances", "releases slot");
    // Compilation -> [Compilations], regardless of artist folder
    CHECK_STREQ([Layout albumPathForArtist:@"Various Artists" year:@"2011" albumTitle:@"Freeflow"
                             isCompilation:YES artistFolder:@"Various Artists"],
                @"[Compilations]/VA [2011] Freeflow", "compilations slot beats artist folder");
}

static void testAlbumFolderName(void) {
    // Manual destination: the album folder alone, no slot or artist level.
    CHECK_STREQ([Layout albumFolderNameForArtist:@"Griffin Kloud" year:@"2024" albumTitle:@"The Ritual"
                                   isCompilation:NO],
                @"Griffin Kloud [2024] The Ritual", "release folder without a slot");
    CHECK_STREQ([Layout albumFolderNameForArtist:@"Various Artists" year:@"2011" albumTitle:@"Freeflow"
                                   isCompilation:YES],
                @"VA [2011] Freeflow", "compilation folder without a slot");
    CHECK_STREQ([Layout albumFolderNameForArtist:@"A/B" year:nil albumTitle:@"C:D" isCompilation:NO],
                [Layout releaseFolderNameForArtist:@"A/B" year:nil title:@"C:D"],
                "same sanitizing and unknown-year rules as the library layout");
}

static void testTrackFileNames(void) {
    CHECK_STREQ([Layout trackFileNameForNumber:1 discNumber:1 title:@"Abiogenesis" extension:@"flac"],
                @"01 - Abiogenesis.flac", "two-digit track number");
    CHECK_STREQ([Layout trackFileNameForNumber:12 discNumber:0 title:@"MOS 6581" extension:@"flac"],
                @"12 - MOS 6581.flac", "disc 0 treated as single disc");
    CHECK_STREQ([Layout trackFileNameForNumber:3 discNumber:2 title:@"Epilog" extension:@"flac"],
                @"2-03 - Epilog.flac", "disc >= 2 gets disc prefix");
    CHECK_STREQ([Layout trackFileNameForNumber:0 discNumber:1 title:@"Untitled" extension:@"m4a"],
                @"Untitled.m4a", "track number 0 drops the prefix");
    CHECK_STREQ([Layout trackFileNameForNumber:7 discNumber:1 title:@"Fast/Forward" extension:@"flac"],
                @"07 - Fast-Forward.flac", "title sanitized");
}

static void testPartFileNames(void) {
    CHECK_STREQ([Layout partFileNameForFileName:@"01 - Title.flac"], @".01 - Title.part.flac",
                "hidden, extension kept last");
    CHECK_STREQ([Layout partFileNameForFileName:@"2-03 - A.B.m4a"], @".2-03 - A.B.part.m4a",
                "only the last extension moves");
    CHECK_STREQ([Layout partFileNameForFileName:@"noext"], @".noext.part", "no extension");
    NSString *part = [Layout partFileNameForFileName:@"07 - Song.flac"];
    CHECK([part hasPrefix:@"."], "dot-prefixed so intake skips it");
    CHECK([part.pathExtension isEqualToString:@"flac"], "ffmpeg still sees .flac");
    CHECK(![part isEqualToString:@"07 - Song.flac"], "never the final name");
}

static void testFlatFileNames(void) {
    CHECK_EQ([Layout flatPositionWidthForCount:0], 2u, "width at least 2");
    CHECK_EQ([Layout flatPositionWidthForCount:1], 2u, "1 track: 2 digits");
    CHECK_EQ([Layout flatPositionWidthForCount:99], 2u, "99 tracks: 2 digits");
    CHECK_EQ([Layout flatPositionWidthForCount:100], 3u, "100 tracks: 3 digits");
    CHECK_EQ([Layout flatPositionWidthForCount:1000], 4u, "1000 tracks: 4 digits");

    CHECK_STREQ([Layout flatFileNameForArtist:@"Björk" title:@"Joga" position:1 width:2 extension:@"flac"],
                @"01 - Björk - Joga.flac", "basic name");
    CHECK_STREQ([Layout flatFileNameForArtist:@"A" title:@"B" position:12 width:2 extension:@"m4a"],
                @"12 - A - B.m4a", "two-digit position");
    CHECK_STREQ([Layout flatFileNameForArtist:@"A" title:@"B" position:7 width:3 extension:@"flac"],
                @"007 - A - B.flac", "padded to the batch width");
    CHECK_STREQ([Layout flatFileNameForArtist:@"A" title:@"B" position:123 width:2 extension:@"flac"],
                @"123 - A - B.flac", "a wider position is not cut");

    CHECK_STREQ([Layout flatFileNameForArtist:@"AC/DC" title:@"What?" position:3 width:2 extension:@"flac"],
                @"03 - AC-DC - What-.flac", "artist and title sanitized");
    CHECK_STREQ([Layout flatFileNameForArtist:nil title:@"Song" position:1 width:2 extension:@"flac"],
                @"01 - Unknown - Song.flac", "missing artist");
    CHECK_STREQ([Layout flatFileNameForArtist:@"A" title:@"Vol. 2..." position:1 width:2 extension:@"flac"],
                @"01 - A - Vol. 2.flac", "trailing dots of the title stripped");

    NSString *a = [Layout flatFileNameForArtist:@"Same" title:@"Song" position:4 width:2 extension:@"flac"];
    NSString *b = [Layout flatFileNameForArtist:@"Same" title:@"Song" position:9 width:2 extension:@"flac"];
    CHECK(![a isEqualToString:b], "same artist and title twice: the position keeps them apart");

    NSMutableString *longArtist = [NSMutableString string];
    NSMutableString *longTitle = [NSMutableString string];
    for (int i = 0; i < 17; i++) {
        [longArtist appendString:@"artistname"];
        [longTitle appendString:@"titlewords"];
    }
    NSString *capped = [Layout flatFileNameForArtist:longArtist title:longTitle position:1 width:2
                                           extension:@"flac"];
    CHECK(capped.length <= 180 + 5 + 5, "long artist plus long title stays one component long (%lu)",
          (unsigned long)capped.length);
    CHECK([capped hasPrefix:@"01 - "] && [capped hasSuffix:@".flac"], "capping keeps prefix and extension");
}

static void testCollectionScanning(void) {
    NSArray *listing = @[@"[Psytrance & Goa]", @"[Ambient]", @"Solar Fields", @"[Releases]",
                         @"[Compilations]", @".DS_Store", @"loose file.txt", @"[Electronic & Berlin School]"];
    NSArray *collections = [Layout collectionNamesFromListing:listing];
    CHECK_EQ(collections.count, (NSUInteger)3, "three genre collections found");
    CHECK_STREQ(collections[0], @"[Ambient]", "sorted first");
    CHECK_STREQ(collections[1], @"[Electronic & Berlin School]", "sorted second");
    CHECK_STREQ(collections[2], @"[Psytrance & Goa]", "sorted third");
    CHECK_EQ([Layout collectionNamesFromListing:@[]].count, (NSUInteger)0, "empty listing");

    NSArray *inCollection = @[@"[Releases]", @"[Compilations]", @"Solar Fields", @"Aes Dana", @"cover.jpg"];
    CHECK_STREQ([Layout artistFolderInListing:inCollection artist:@"Solar Fields"],
                @"Solar Fields", "exact artist folder match");
    CHECK_STREQ([Layout artistFolderInListing:inCollection artist:@"solar FIELDS"],
                @"Solar Fields", "case-insensitive match returns on-disk name");
    CHECK([Layout artistFolderInListing:inCollection artist:@"Vibrasphere"] == nil, "no match -> nil");
    CHECK([Layout artistFolderInListing:inCollection artist:@"[Releases]"] == nil, "slot folders never match");
    CHECK([Layout artistFolderInListing:inCollection artist:nil] == nil, "nil artist -> nil");
    // Sanitized comparison: "AC/DC" matches an on-disk "AC-DC" folder
    CHECK_STREQ([Layout artistFolderInListing:@[@"AC-DC"] artist:@"AC/DC"],
                @"AC-DC", "match runs on the sanitized artist name");
}

static void testFfmpegArguments(void) {
    NSArray *args = [Layout ffmpegArgumentsForInput:@"/tmp/in.mp4" output:@"/lib/01 - T.flac"
                                           metadata:@{@"title": @"T", @"artist": @"A", @"date": @""}];
    NSArray *expected = @[@"-y", @"-i", @"/tmp/in.mp4", @"-map_metadata", @"-1", @"-vn",
                          @"-c:a", @"copy",
                          @"-metadata", @"artist=A",
                          @"-metadata", @"title=T",
                          @"/lib/01 - T.flac"];
    CHECK_EQ(args.count, expected.count, "argument count (empty value dropped)");
    for (NSUInteger i = 0; i < MIN(args.count, expected.count); i++) {
        CHECK_STREQ(args[i], expected[i], "ffmpeg arg matches");
    }

    NSArray *bare = [Layout ffmpegArgumentsForInput:@"a" output:@"b" metadata:@{}];
    CHECK_EQ(bare.count, (NSUInteger)9, "no metadata -> base args + output");
    CHECK_STREQ(bare.lastObject, @"b", "output is last");
}

// The album lookup decides artist, title and year for every track of an
// album; the track's own artist never does (a compilation split into one
// folder per track artist before).
static void testSaveAlbum(void) {
    NSDate *albumDate = dateFromYMD(@"2025-03-14");
    JLTidalSaveAlbum *va = [Layout saveAlbumForTrackAlbumID:@"4242"
                                            trackAlbumTitle:@"Set: 42"
                                                 trackTitle:@"Opener"
                                               lookupArtist:@"Various Artists"
                                                lookupTitle:@"Set: 42"
                                          lookupReleaseDate:albumDate];
    CHECK(va != nil, "album lookup with an artist -> album");
    CHECK_STREQ(va.albumID, @"4242", "album id is the track's album id");
    CHECK_STREQ(va.artist, @"Various Artists", "artist from the album, not the track");
    CHECK_STREQ(va.title, @"Set: 42", "title from the album");
    CHECK_STREQ(va.year, @"2025", "year from the album release date");
    CHECK(va.releaseDate == albumDate || [va.releaseDate isEqualToDate:albumDate], "release date kept for the date tag");
    CHECK(va.isCompilation, "Various Artists -> compilation");
    CHECK_STREQ([Layout albumFolderNameForArtist:va.artist year:va.year albumTitle:va.title
                                   isCompilation:va.isCompilation],
                @"VA [2025] Set- 42", "every track of the compilation shares one folder");

    JLTidalSaveAlbum *solo = [Layout saveAlbumForTrackAlbumID:@"77"
                                              trackAlbumTitle:@"LP"
                                                   trackTitle:@"Song"
                                                 lookupArtist:@"Solar Fields"
                                                  lookupTitle:@"LP"
                                            lookupReleaseDate:nil];
    CHECK(solo != nil, "artist album without a release date -> album");
    CHECK(!solo.isCompilation, "named artist is not a compilation");
    CHECK(solo.year == nil, "no album date -> nil year, never a per-track date");
    CHECK_STREQ([Layout albumFolderNameForArtist:solo.artist year:solo.year albumTitle:solo.title
                                   isCompilation:solo.isCompilation],
                @"Solar Fields [0000] LP", "missing year renders as [0000]");

    // Fail rather than fall back to the track artist
    CHECK([Layout saveAlbumForTrackAlbumID:nil trackAlbumTitle:@"LP" trackTitle:@"Song"
                              lookupArtist:@"Solar Fields" lookupTitle:@"LP" lookupReleaseDate:nil] == nil,
          "no album id -> nil (track fails)");
    CHECK([Layout saveAlbumForTrackAlbumID:@"  " trackAlbumTitle:@"LP" trackTitle:@"Song"
                              lookupArtist:@"Solar Fields" lookupTitle:@"LP" lookupReleaseDate:nil] == nil,
          "blank album id -> nil");
    CHECK([Layout saveAlbumForTrackAlbumID:@"77" trackAlbumTitle:@"LP" trackTitle:@"Song"
                              lookupArtist:nil lookupTitle:nil lookupReleaseDate:nil] == nil,
          "failed lookup (no artist) -> nil, not the track artist");
    CHECK([Layout saveAlbumForTrackAlbumID:@"77" trackAlbumTitle:@"LP" trackTitle:@"Song"
                              lookupArtist:@" " lookupTitle:@"LP" lookupReleaseDate:albumDate] == nil,
          "blank album artist -> nil");

    // Title fallbacks
    JLTidalSaveAlbum *t = [Layout saveAlbumForTrackAlbumID:@"1" trackAlbumTitle:@"Track's Album" trackTitle:@"Song"
                                              lookupArtist:@"A" lookupTitle:@"" lookupReleaseDate:nil];
    CHECK_STREQ(t.title, @"Track's Album", "empty album title -> the track's album title");
    t = [Layout saveAlbumForTrackAlbumID:@"1" trackAlbumTitle:nil trackTitle:@"Song"
                            lookupArtist:@"A" lookupTitle:nil lookupReleaseDate:nil];
    CHECK_STREQ(t.title, @"Song", "no album titles -> the track title");
    t = [Layout saveAlbumForTrackAlbumID:@"1" trackAlbumTitle:nil trackTitle:nil
                            lookupArtist:@"A" lookupTitle:nil lookupReleaseDate:nil];
    CHECK_STREQ(t.title, @"Unknown", "no titles at all -> Unknown");
}

static void testGenreKeyForSaveAlbum(void) {
    JLTidalSaveAlbum *va = [Layout saveAlbumForTrackAlbumID:@"1" trackAlbumTitle:nil trackTitle:nil
                                               lookupArtist:@"Various Artists" lookupTitle:@"Set: 42"
                                          lookupReleaseDate:nil];
    CHECK_STREQ([Layout genreKeyForSaveAlbum:va], @"va-album:set: 42", "compilation keyed by album title");
    JLTidalSaveAlbum *solo = [Layout saveAlbumForTrackAlbumID:@"2" trackAlbumTitle:nil trackTitle:nil
                                                 lookupArtist:@"Solar Fields" lookupTitle:@"LP"
                                            lookupReleaseDate:nil];
    CHECK_STREQ([Layout genreKeyForSaveAlbum:solo], @"solar fields", "artist album keyed by album artist");
}

static void testTagConstants(void) {
    CHECK_STREQ(JLTidalTagAlbumID, @"TIDAL_ALBUM_ID", "album id tag name");
    CHECK_STREQ(JLTidalTagSource, @"INTAKE_SOURCE", "source tag name");
    CHECK_STREQ(JLTidalTagSourceValue, @"tidal", "source tag value is lowercase");
}

int main(void) {
    @autoreleasepool {
        testSaveAlbum();
        testGenreKeyForSaveAlbum();
        testTagConstants();
        testSanitize();
        testYearAndVA();
        testReleaseFolderNames();
        testAlbumPathSlots();
        testAlbumFolderName();
        testTrackFileNames();
        testCollectionScanning();
        testFfmpegArguments();
        testPartFileNames();
        testFlatFileNames();
    }
    return testHarnessFinish("LibraryLayout");
}
