//
//  TrackMetadataTests.mm
//  foo_jl_album_art_mac
//
//  Unit tests for TrackMetadata (Foundation-only metadata snapshot).
//  Focus: foobar2000 path -> file URL conversion (unencoded "file://"
//  prefixes with spaces broke NSURL string parsing in the original
//  implementation) and searchability rules.
//

#import "TestHarness.h"
#import "../src/Core/TrackMetadata.h"

#include "album_art/HostText.h"

#include <initializer_list>
#include <string>

static TrackMetadata *MakeMetadata(NSString *artist, NSString *albumArtist,
                                   NSString *album, NSString *path) {
    return [[TrackMetadata alloc] initWithArtist:artist
                                     albumArtist:albumArtist
                                           album:album
                                           title:@"Title"
                            musicBrainzReleaseID:nil
                       musicBrainzReleaseGroupID:nil
                                discogsReleaseID:nil
                                       trackPath:path];
}

static void testFileURLParsing(void) {
    TEST_CONTEXT("fileURLFromFB2KPath");

    // fb2k-style prefix with UNENCODED spaces - the critical case
    NSURL *url = [TrackMetadata fileURLFromFB2KPath:@"file:///Users/me/Music/My Album/01 - A Song.mp3"];
    CHECK_NOT_NIL(url, "file:// path with spaces parses");
    CHECK_STR_EQ(url.path, @"/Users/me/Music/My Album/01 - A Song.mp3", "path preserved");
    CHECK_TRUE(url.isFileURL, "is file URL");

    // Percent signs and other URL-hostile characters stay literal
    url = [TrackMetadata fileURLFromFB2KPath:@"file:///Music/100% Hits/track.flac"];
    CHECK_STR_EQ(url.path, @"/Music/100% Hits/track.flac", "percent stays literal");

    // Plain absolute path without prefix
    url = [TrackMetadata fileURLFromFB2KPath:@"/Users/me/track.mp3"];
    CHECK_STR_EQ(url.path, @"/Users/me/track.mp3", "plain path parses");

    // Streams and other schemes yield nil
    CHECK_NIL([TrackMetadata fileURLFromFB2KPath:@"http://example.com/stream"], "http is nil");
    CHECK_NIL([TrackMetadata fileURLFromFB2KPath:@"mms://example.com/radio"], "mms is nil");

    // Degenerate inputs
    CHECK_NIL([TrackMetadata fileURLFromFB2KPath:nil], "nil is nil");
    CHECK_NIL([TrackMetadata fileURLFromFB2KPath:@""], "empty is nil");
    CHECK_NIL([TrackMetadata fileURLFromFB2KPath:@"file://"], "bare prefix is nil");
    CHECK_NIL([TrackMetadata fileURLFromFB2KPath:@"relative/path.mp3"], "relative path is nil");
}

static void testFolderURL(void) {
    TEST_CONTEXT("folderURL");

    TrackMetadata *meta = MakeMetadata(@"Artist", @"", @"Album",
                                       @"file:///Users/me/Music/My Album/track.mp3");
    CHECK_STR_EQ(meta.fileURL.path, @"/Users/me/Music/My Album/track.mp3", "fileURL");
    CHECK_STR_EQ(meta.folderURL.path, @"/Users/me/Music/My Album", "folderURL is parent");

    TrackMetadata *stream = MakeMetadata(@"Artist", @"", @"Album", @"http://stream.example.com/live");
    CHECK_NIL(stream.fileURL, "stream has no fileURL");
    CHECK_NIL(stream.folderURL, "stream has no folderURL");
}

// What the panel, the save dialog and the embedding get of a location: the
// file's path, its extension and its folder. NSURL gives a path decomposed.
static void testLocations(void) {
    TEST_CONTEXT("locations");

    struct Case { const char *location, *file, *extension, *folder; };
    const Case cases[] = {
        {"file:///Music/a b/x.wav", "/Music/a b/x.wav", "wav", "/Music/a b"},
        {"FILE:///Music/x.WaV", "/Music/x.WaV", "WaV", "/Music"},
        {"/Music/x.mp3", "/Music/x.mp3", "mp3", "/Music"},
        {"/x.mp3", "/x.mp3", "mp3", "/"},
        {"file:///Music/noext", "/Music/noext", "", "/Music"},
        {"file:///Music/.wav", "/Music/.wav", "", "/Music"},
        {"file:///Music/x.", "/Music/x.", "", "/Music"},
        {"file:///Music/a.b/x", "/Music/a.b/x", "", "/Music/a.b"},
        {"file:///Music/x.tar.wav", "/Music/x.tar.wav", "wav", "/Music"},
        {"file:///Music/x.w av", "/Music/x.w av", "", "/Music"},
        {"file:///Music/a#b?c.wav", "/Music/a#b?c.wav", "wav", "/Music"},
        {"file:///Music/100%25/x.wav", "/Music/100%25/x.wav", "wav", "/Music/100%25"},
        {"file:///Music/../a/x.wav", "/Music/../a/x.wav", "wav", "/Music/../a"},
        {"file:///Music/\xC3\xA9/x.mp3", "/Music/e\xCC\x81/x.mp3", "mp3", "/Music/e\xCC\x81"},
    };
    for (const Case &c : cases) {
        TrackMetadata *meta = MakeMetadata(@"Artist", @"", @"Album", @(c.location));
        CHECK_STR_EQ(meta.fileURL.path, @(c.file), c.location);
        CHECK_STR_EQ(meta.fileURL.pathExtension, @(c.extension), c.location);
        CHECK_STR_EQ(meta.folderURL.path, @(c.folder), c.location);
    }

    // mac-volume:// is how foobar2000 stores files on external and network
    // volumes: they count as streams here, so nothing can be saved beside them.
    for (const char *location : {"mac-volume://ABC/x.mp3", "file-relative://x.mp3", "file:/Music/x.mp3", "://x",
                                 "/Music/a://b.mp3", "unpack://zip|5|file:///a.zip|x.mp3", " file:///Music/x.mp3",
                                 "file://relative.mp3"}) {
        CHECK_NIL([TrackMetadata fileURLFromFB2KPath:@(location)], location);
    }
}

static void testSearchability(void) {
    TEST_CONTEXT("searchability");

    CHECK_TRUE(MakeMetadata(@"Artist", @"", @"Album", nil).isSearchable, "artist+album searchable");
    CHECK_FALSE(MakeMetadata(@"", @"", @"Album", nil).isSearchable, "no artist not searchable");
    CHECK_FALSE(MakeMetadata(@"Artist", @"", @"", nil).isSearchable, "no album not searchable");
}

static void testAlbumArtistFallback(void) {
    TEST_CONTEXT("albumArtist");

    CHECK_STR_EQ(MakeMetadata(@"Artist", @"", @"Album", nil).albumArtist, @"Artist",
                 "empty albumArtist falls back to artist");
    CHECK_STR_EQ(MakeMetadata(@"Artist", @"Various", @"Album", nil).albumArtist, @"Various",
                 "explicit albumArtist wins");
}

static void testMusicBrainzIDs(void) {
    TEST_CONTEXT("musicBrainzIDs");

    TrackMetadata *withID = [[TrackMetadata alloc] initWithArtist:@"A"
                                                      albumArtist:@""
                                                            album:@"B"
                                                            title:@""
                                             musicBrainzReleaseID:@"mbid-123"
                                        musicBrainzReleaseGroupID:nil
                                                 discogsReleaseID:nil
                                                        trackPath:nil];
    CHECK_TRUE(withID.hasMusicBrainzIDs, "release ID counts");
    CHECK_FALSE(MakeMetadata(@"A", @"", @"B", nil).hasMusicBrainzIDs, "no IDs");
}

// One U+FEFF in front goes when a tag is read (HostText.h); any further one is
// part of the tag and of the search.
static void testLeadingFEFF(void) {
    TEST_CONTEXT("leading U+FEFF");

    const std::string tag = jl::album_art::hostText("\xEF\xBB\xBF\xEF\xBB\xBFx").value_or("");
    TrackMetadata *read = [[TrackMetadata alloc] initWithInfo:{.artist = tag, .albumArtist = tag, .album = tag, .title = tag,
                                                               .releaseId = tag, .releaseGroupId = tag, .discogsReleaseId = tag}];
    TrackMetadata *given = [[TrackMetadata alloc] initWithArtist:@"\uFEFFx"
                                                     albumArtist:@"\uFEFFx"
                                                           album:@"\uFEFFx"
                                                           title:@"\uFEFFx"
                                            musicBrainzReleaseID:@"\uFEFFx"
                                       musicBrainzReleaseGroupID:@"\uFEFFx"
                                                discogsReleaseID:@"\uFEFFx"
                                                       trackPath:nil];
    for (TrackMetadata *meta in @[read, given]) {
        for (NSString *text in @[meta.artist, meta.albumArtist, meta.album, meta.title, meta.musicBrainzReleaseID,
                                 meta.musicBrainzReleaseGroupID, meta.discogsReleaseID]) {
            CHECK_EQ(text.length, 2, "both characters kept");
            CHECK_EQ([text characterAtIndex:0], 0xFEFF, "U+FEFF first");
        }
    }
    CHECK_STR_EQ(MakeMetadata(@"", @"", @"", nil).artist, @"", "an empty tag stays empty");
}

int main(void) {
    @autoreleasepool {
        testFileURLParsing();
        testFolderURL();
        testLocations();
        testSearchability();
        testAlbumArtistFallback();
        testMusicBrainzIDs();
        testLeadingFEFF();
    }
    return test_summary("TrackMetadataTests");
}
