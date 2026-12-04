// TEST_DEPS: src/Core/AlbumItem.mm
#import <Foundation/Foundation.h>
#include "TestHarness.h"
#include "../src/Core/RemoteAlbums.h"

static NSDictionary *Track(NSString *path, NSString *title, NSString *artist, id duration, NSInteger number, BOOL local) {
    return @{ @"path": path, @"title": title, @"artist": artist, @"duration": duration,
              @"number": @(number), @"local": @(local) };
}

static NSDictionary *Album(NSString *title, NSString *artist, BOOL matched, NSArray *tracks) {
    return @{ @"id": title, @"title": title, @"artist": artist, @"year": @"2020", @"genre": @"Ambient",
              @"matched": @(matched), @"tracks": tracks };
}

static AlbumTrack *LibTrack(NSString *path, NSString *title, NSUInteger number) {
    AlbumTrack *t = [[AlbumTrack alloc] init];
    t.path = path; t.title = title; t.trackNumber = number; t.artistName = @"Artist"; t.duration = @"1:00";
    return t;
}

static AlbumItem *LibAlbum(NSString *artist, NSString *name, NSArray<AlbumTrack *> *tracks) {
    AlbumItem *a = [[AlbumItem alloc] init];
    a.artistName = artist; a.albumName = name; a.year = @"2020";
    [a.tracks addObjectsFromArray:tracks];
    a.trackCount = tracks.count;
    a.artPath = tracks.firstObject.path;
    return a;
}

static NSArray *Paths(AlbumItem *a) { return [a allTrackPaths]; }

int main() {
    @autoreleasepool {
        g_context = "duration";
        CHECK([RemoteAlbumsFormatDuration(@187) isEqualToString:@"3:07"], "3:07");
        CHECK([RemoteAlbumsFormatDuration(@3765) isEqualToString:@"1:02:45"], "1:02:45");
        CHECK([RemoteAlbumsFormatDuration(@5) isEqualToString:@"0:05"], "0:05");
        CHECK([RemoteAlbumsFormatDuration(@0) isEqualToString:@"0:00"], "zero");
        CHECK([RemoteAlbumsFormatDuration(@-4) isEqualToString:@"0:00"], "negative");
        CHECK([RemoteAlbumsFormatDuration(@"x") isEqualToString:@""], "string is empty");
        CHECK([RemoteAlbumsFormatDuration(nil) isEqualToString:@""], "nil is empty");

        g_context = "convert";
        NSDictionary *d = Album(@"Rain", @"Zed", NO, @[
            Track(@"bandcamp://track/1", @"One", @"Zed", @187, 1, NO),
            Track(@"/music/zed/2.mp3", @"Two", @"Zed", @3765, 2, YES)]);
        AlbumItem *a = RemoteAlbumsItemFromDictionary(d);
        CHECK(a != nil, "converted");
        CHECK([a.albumName isEqualToString:@"Rain"], "title");
        CHECK([a.artistName isEqualToString:@"Zed"], "artist");
        CHECK([a.year isEqualToString:@"2020"], "year");
        CHECK_EQ(a.tracks.count, 2, "track count");
        CHECK_EQ(a.trackCount, 2, "trackCount");
        CHECK([a.tracks[0].duration isEqualToString:@"3:07"], "duration 3:07");
        CHECK([a.tracks[1].duration isEqualToString:@"1:02:45"], "duration 1:02:45");
        CHECK_EQ(a.tracks[1].trackNumber, 2, "number");
        CHECK([a.artPath isEqualToString:@"/music/zed/2.mp3"], "art path is first local track");
        CHECK(a.streams, "streams when a track is not local");
        AlbumItem *allRemote = RemoteAlbumsItemFromDictionary(Album(@"R", @"Z", NO, @[
            Track(@"bandcamp://track/5", @"One", @"Z", @1, 1, NO)]));
        CHECK([allRemote.artPath isEqualToString:@"bandcamp://track/5"], "art path falls back to first track");
        AlbumItem *allLocal = RemoteAlbumsItemFromDictionary(Album(@"R", @"Z", YES, @[
            Track(@"/a.mp3", @"One", @"Z", @1, 1, YES)]));
        CHECK(!allLocal.streams, "no streams when all local");
        CHECK_EQ(RemoteAlbumsConvert(@[Album(@"B", @"Y", NO, @[]), Album(@"A", @"Y", NO, @[]), Album(@"C", @"X", NO, @[])]).count, 3, "convert count");
        NSArray<AlbumItem *> *conv = RemoteAlbumsConvert(@[Album(@"B", @"Y", NO, @[]), Album(@"A", @"Y", NO, @[]), Album(@"C", @"X", NO, @[])]);
        CHECK(conv.count == 3 && [conv[0].albumName isEqualToString:@"C"] && [conv[1].albumName isEqualToString:@"A"] && [conv[2].albumName isEqualToString:@"B"], "sorted by artist then title");
        NSArray<AlbumItem *> *given = RemoteAlbumsSearchWithSeller(RemoteAlbumsConvertInOrder(@[Album(@"B", @"Y", NO, @[]), @7, Album(@"A", @"Y", NO, @[]), Album(@"C", @"X", NO, @[])]), @"");
        CHECK(given.count == 3 && [given[0].albumName isEqualToString:@"B"] && [given[1].albumName isEqualToString:@"A"] && [given[2].albumName isEqualToString:@"C"], "in the order given");
        CHECK(RemoteAlbumsConvertInOrder(nil).count == 0, "in order: nil");

        g_context = "merge";
        AlbumItem *lib1 = LibAlbum(@"Artist", @"Album", @[LibTrack(@"/l/1.mp3", @"One", 1), LibTrack(@"/l/3.mp3", @"Three", 3)]);
        AlbumItem *lib2 = LibAlbum(@"Artist", @"Zebra", @[LibTrack(@"/l/z1.mp3", @"Z", 1)]);
        NSArray *library = @[lib1, lib2];
        NSDictionary *matchedMissing = Album(@"Album", @"Artist", YES, @[
            Track(@"/l/1.mp3", @"One", @"Artist", @60, 1, YES),
            Track(@"bandcamp://track/2", @"Two", @"Artist", @60, 2, NO),
            Track(@"/l/3.mp3", @"Three", @"Artist", @60, 3, YES)]);
        NSDictionary *unmatched = Album(@"Middle", @"Artist", NO, @[Track(@"bandcamp://track/9", @"M", @"Artist", @60, 1, NO)]);
        NSArray<AlbumItem *> *merged = RemoteAlbumsMerge(library, @[unmatched, matchedMissing]);
        CHECK_EQ(merged.count, 3, "three albums");
        CHECK(merged.count == 3 && [merged[1].albumName isEqualToString:@"Middle"], "unmatched in sorted position");
        CHECK(merged.count == 3 && merged[1].streams, "unmatched streams");
        CHECK(merged.count == 3 && merged[2] == lib2, "untouched album is the same object");
        CHECK(merged.count == 3 && merged[0] != lib1, "changed album is a copy");
        NSArray *expected = @[@"/l/1.mp3", @"bandcamp://track/2", @"/l/3.mp3"];
        CHECK(merged.count == 3 && [Paths(merged[0]) isEqualToArray:expected], "streamed song in track order");
        CHECK(merged.count == 3 && merged[0].streams && merged[0].trackCount == 3, "copy streams, count");
        CHECK(merged.count == 3 && [merged[0].artPath isEqualToString:@"/l/1.mp3"], "copy keeps art path");
        CHECK_EQ(lib1.tracks.count, 2, "original track list unchanged");
        CHECK(!lib1.streams && lib1.trackCount == 2, "original flags unchanged");
        CHECK_EQ(library.count, 2, "input array unchanged");

        NSDictionary *fullyLocal = Album(@"Zebra", @"Artist", YES, @[Track(@"/l/z1.mp3", @"Z", @"Artist", @60, 1, YES)]);
        merged = RemoteAlbumsMerge(library, @[fullyLocal]);
        CHECK(merged.count == 2 && merged[0] == lib1 && merged[1] == lib2, "fully local album left alone");

        NSDictionary *noLocalAlbum = Album(@"Ghost", @"Artist", YES, @[
            Track(@"/gone/1.mp3", @"G", @"Artist", @60, 1, YES),
            Track(@"bandcamp://track/7", @"H", @"Artist", @60, 2, NO)]);
        merged = RemoteAlbumsMerge(library, @[noLocalAlbum]);
        CHECK_EQ(merged.count, 3, "matched without local album still shown");
        BOOL found = NO;
        for (AlbumItem *m in merged) if ([m.albumName isEqualToString:@"Ghost"]) found = YES;
        CHECK(found, "Ghost present");

        merged = RemoteAlbumsMerge(library, @[matchedMissing]);
        NSArray<AlbumItem *> *again = RemoteAlbumsMerge(merged, @[matchedMissing]);
        CHECK(again.count == 2 && [Paths(again[0]) isEqualToArray:expected], "merging twice adds no duplicates");

        CHECK(RemoteAlbumsMerge(library, nil).count == 2, "nil remote");
        CHECK(RemoteAlbumsMerge(@[], @[unmatched]).count == 1, "empty library");

        g_context = "search";
        NSArray<AlbumItem *> *pool = RemoteAlbumsConvert(@[
            Album(@"Café del Mar", @"José Padilla", NO, @[]),
            Album(@"Rain", @"Zed", NO, @[])]);
        CHECK(RemoteAlbumsSearch(pool, @"cafe").count == 1, "accent-insensitive title");
        CHECK(RemoteAlbumsSearch(pool, @"JOSE").count == 1, "accent and case-insensitive artist");
        CHECK(RemoteAlbumsSearch(pool, @"mar padilla").count == 1, "words from title and artist");
        CHECK(RemoteAlbumsSearch(pool, @"mar zed").count == 0, "every word is required");
        CHECK(RemoteAlbumsSearch(pool, @"  ").count == 2, "blank query returns all");
        CHECK(RemoteAlbumsSearch(pool, @"").count == 2, "empty query returns all");
        CHECK(RemoteAlbumsSearch(pool, nil).count == 2, "nil query returns all");

        g_context = "wishlist section";
        auto Wish = ^NSDictionary *(NSString *title, NSString *artist, NSString *seller, BOOL matched, NSString *trackArtist) {
            NSMutableDictionary *m = [Album(title, artist, matched, @[
                Track([NSString stringWithFormat:@"bandcamp://track/%@", title], @"S", trackArtist, @60, 1, NO)]) mutableCopy];
            m[@"seller"] = seller;
            return m;
        };
        NSArray *wl = @[
            Wish(@"ByArtist", @"Zed", @"Some Label", NO, @"Zed"),
            Wish(@"Collab", @"Amy & Zed", @"", NO, @"Amy"),
            Wish(@"TrackOnly", @"Various Artists", @"", NO, @"Zed"),
            Wish(@"FromLabel", @"Someone", @"Zed", NO, @"Someone"),
            Wish(@"Other", @"Other", @"Other Label", NO, @"Other"),
            Wish(@"OnMac", @"Zed", @"", YES, @"Zed")];
        NSArray<AlbumItem *> *sec = RemoteAlbumsWishlistForArtist(wl, @"zed", @[]);
        NSMutableArray *names = [NSMutableArray array];
        for (AlbumItem *i in sec) [names addObject:i.albumName];
        CHECK([names containsObject:@"ByArtist"], "artist match");
        CHECK([names containsObject:@"Collab"], "collaboration part");
        CHECK([names containsObject:@"TrackOnly"], "track artist");
        CHECK([names containsObject:@"FromLabel"], "seller match");
        CHECK(![names containsObject:@"Other"], "other artist left out");
        CHECK(![names containsObject:@"OnMac"], "matched left out");
        CHECK_EQ(sec.count, 4, "four wishlist albums");
        CHECK(sec.count == 4 && sec.firstObject.streams, "streamed items");
        CHECK(RemoteAlbumsWishlistForArtist(wl, @"ZED!", @[]).count == 4, "folded key");
        AlbumItem *owned = LibAlbum(@"ZED", @"byartist", @[LibTrack(@"/l/b.mp3", @"B", 1)]);
        sec = RemoteAlbumsWishlistForArtist(wl, @"Zed", @[owned]);
        names = [NSMutableArray array];
        for (AlbumItem *i in sec) [names addObject:i.albumName];
        CHECK(![names containsObject:@"ByArtist"] && sec.count == 3, "duplicate of an owned album left out");
        CHECK(RemoteAlbumsWishlistForArtist(wl, @"", @[]).count == 0, "empty artist");
        CHECK(RemoteAlbumsWishlistForArtist(wl, nil, @[]).count == 0, "nil artist");
        id wlJunk = @[@1, @"x", [NSNull null], @{ @"title": @5, @"artist": @[], @"seller": @3, @"tracks": @"no" },
                      @{ @"title": @"T", @"artist": @"Zed", @"matched": @"yes", @"seller": @[], @"tracks": @[@3, @{ @"path": @"p", @"artist": @4 }] }];
        sec = RemoteAlbumsWishlistForArtist(wlJunk, @"Zed", @[]);
        CHECK_EQ(sec.count, 1, "wrong types skipped, valid album kept");
        CHECK(RemoteAlbumsWishlistForArtist(@"nope", @"Zed", @[]).count == 0, "non-array");
        CHECK(RemoteAlbumsWishlistForArtist(nil, @"Zed", @[]).count == 0, "nil list");
        NSArray<AlbumItem *> *withSeller = RemoteAlbumsConvert(wl);
        CHECK(RemoteAlbumsSearchWithSeller(withSeller, @"other label").count == 1, "search matches seller");
        CHECK(RemoteAlbumsSearch(withSeller, @"other label").count == 0, "plain search ignores seller");

        g_context = "robustness";
        id junk = @[@1, @"x", [NSNull null], @{}, @{ @"title": @5, @"artist": @[], @"tracks": @"no" },
                    @{ @"title": @"T", @"tracks": @[@3, @{ @"path": @7 }, @{ @"path": @"bandcamp://track/1", @"duration": @"bad", @"number": @"x", @"local": @"y", @"title": @9 }] }];
        NSArray<AlbumItem *> *out = RemoteAlbumsConvert(junk);
        CHECK(out.count >= 1, "junk list converts without crashing");
        AlbumItem *t = nil;
        for (AlbumItem *i in out) if ([i.albumName isEqualToString:@"T"]) t = i;
        CHECK(t != nil, "valid album among junk");
        CHECK(t.tracks.count == 1, "only the track with a string path kept");
        CHECK(t.tracks.firstObject.title != nil && t.tracks.firstObject.duration != nil, "no nil strings");
        CHECK(RemoteAlbumsConvert(@"nope").count == 0, "non-array");
        CHECK(RemoteAlbumsConvert(nil).count == 0, "nil");
        CHECK(RemoteAlbumsItemFromDictionary(@3) == nil, "non-dictionary");
        CHECK(RemoteAlbumsMerge(library, junk).count >= 2, "merge with junk");
        CHECK(RemoteAlbumsSearch(RemoteAlbumsConvert(junk), @"t").count >= 1, "search over junk");
    }
    TEST_MAIN_END();
}
