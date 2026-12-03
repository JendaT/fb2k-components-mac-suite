// TEST_DEPS: src/Core/BCResponseParser.mm
#import <Foundation/Foundation.h>
#include "TestHarness.h"
#include "../src/Core/BCCatalogueStore.h"

int main() {
    @autoreleasepool {
        g_context = "save and load";
        BCSong *s = [[BCSong alloc] init];
        s.songId = @"t:11"; s.path = @"bandcamp://track/11"; s.title = @"One"; s.artist = @"Artist";
        s.album = @"First"; s.albumArtist = @"Album Artist"; s.coverArt = @"a:1"; s.genre = @"Ambient";
        s.year = @"2020"; s.number = 7; s.duration = 123.5; s.size = 4096;
        BCAlbum *a = [[BCAlbum alloc] init];
        a.albumId = @"a:1"; a.title = @"First"; a.artist = @"Album Artist"; a.coverArt = @"a:1";
        a.genre = @"Ambient"; a.year = @"2020"; a.created = @"2024-01-02T03:04:05Z";
        a.songCount = 1; a.songs = @[s];

        NSData *data = [BCCatalogueStore dataForAlbums:@[a]];
        CHECK(data != nil, "saved");
        NSArray<BCAlbum *> *back = [BCCatalogueStore albumsFromData:data];
        CHECK(back.count == 1, "one album");
        BCAlbum *b = back.firstObject;
        CHECK([b.albumId isEqualToString:@"a:1"] && [b.title isEqualToString:@"First"], "album ids");
        CHECK([b.created isEqualToString:@"2024-01-02T03:04:05Z"], "created");
        CHECK([b.year isEqualToString:@"2020"], "year");
        CHECK_EQ(b.songCount, 1, "songCount");
        BCSong *t = b.songs.firstObject;
        CHECK(t != nil, "song");
        CHECK_EQ(t.number, 7, "track number survives");
        CHECK(t.duration == 123.5, "duration");
        CHECK_EQ(t.size, 4096, "size");
        CHECK([t.path isEqualToString:@"bandcamp://track/11"], "path");
        CHECK([t.albumArtist isEqualToString:@"Album Artist"], "album artist");
        CHECK([t.genre isEqualToString:@"Ambient"] && [t.year isEqualToString:@"2020"], "genre and year");

        // A second round trip keeps it (what a refresh that reuses loaded songs saves).
        NSArray<BCAlbum *> *again = [BCCatalogueStore albumsFromData:[BCCatalogueStore dataForAlbums:back]];
        CHECK_EQ(again.firstObject.songs.firstObject.number, 7, "number after two round trips");

        CHECK([BCCatalogueStore albumsFromData:[@"nope" dataUsingEncoding:NSUTF8StringEncoding]] == nil, "garbage is nil");
        CHECK([BCCatalogueStore albumsFromData:[@"{\"version\":2,\"albums\":[]}" dataUsingEncoding:NSUTF8StringEncoding]] == nil, "other version is nil");
    }
    TEST_MAIN_END();
}
