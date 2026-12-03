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
        s.rawTitle = @"One"; s.rawArtist = @"Artist"; s.rawAlbumArtist = @"Album Artist";
        s.year = @"2020"; s.number = 7; s.duration = 123.5; s.size = 4096;
        BCAlbum *a = [[BCAlbum alloc] init];
        a.rawTitle = @"First"; a.rawArtist = @"Album Artist";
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

        g_context = "raw names";
        {
            NSString *json = @"{\"version\":1,\"albums\":[{\"id\":\"a:5\",\"title\":\"Zed - Disc\",\"artist\":\"V.A\",\"songCount\":2,"
                @"\"songs\":[{\"id\":\"t:51\",\"title\":\"Pim - One\",\"artist\":\"V.A\",\"track\":1},"
                @"{\"id\":\"t:52\",\"title\":\"2.Two\",\"artist\":\"2.Quu\",\"track\":2}]}]}";
            NSArray<BCAlbum *> *old = [BCCatalogueStore albumsFromData:[json dataUsingEncoding:NSUTF8StringEncoding]];
            CHECK(old.count == 1, "old file loads");
            BCAlbum *o = old.firstObject;
            CHECK([o.rawArtist isEqualToString:@"V.A"] && [o.artist isEqualToString:@"Various Artists"], "old values are raw");
            CHECK([o.songs[0].artist isEqualToString:@"Pim"] && [o.songs[0].title isEqualToString:@"One"], "song split");
            CHECK([o.songs[1].title isEqualToString:@"Two"] && [o.songs[1].artist isEqualToString:@"Quu"], "numbers removed");
            BCAlbum *labelled = [BCResponseParser albumWithDisplayNames:o label:@"Foo Label"];
            CHECK([labelled.artist isEqualToString:@"Foo Label"] && [o.artist isEqualToString:@"Various Artists"], "copy, original untouched");
            NSData *saved = [BCCatalogueStore dataForAlbums:@[labelled]];
            CHECK([[[NSString alloc] initWithData:saved encoding:NSUTF8StringEncoding] containsString:@"Pim - One"], "raw title saved");
            BCAlbum *back2 = [BCCatalogueStore albumsFromData:saved].firstObject;
            CHECK([back2.labelName isEqualToString:@"Foo Label"] && [back2.artist isEqualToString:@"Foo Label"], "label kept offline");
            CHECK([back2.songs[1].rawArtist isEqualToString:@"2.Quu"], "raw song artist kept");
            NSData *names = [@"{\"subsonic-response\":{\"artists\":{\"index\":[{\"artist\":[{\"id\":\"7\",\"name\":\"Foo Label\"}]},{\"artist\":{\"id\":8,\"name\":\"Bar\"}}]}}}" dataUsingEncoding:NSUTF8StringEncoding];
            NSDictionary *m = [BCResponseParser artistNamesFromData:names];
            CHECK([m[@"7"] isEqualToString:@"Foo Label"] && [m[@"8"] isEqualToString:@"Bar"], "getArtists parsed");
            CHECK([BCResponseParser artistNamesFromData:[@"{\"subsonic-response\":{\"artists\":5}}" dataUsingEncoding:NSUTF8StringEncoding]] == nil, "odd answer is nil");
        }
        CHECK([BCCatalogueStore albumsFromData:[@"nope" dataUsingEncoding:NSUTF8StringEncoding]] == nil, "garbage is nil");
        CHECK([BCCatalogueStore albumsFromData:[@"{\"version\":2,\"albums\":[]}" dataUsingEncoding:NSUTF8StringEncoding]] == nil, "other version is nil");
    }
    TEST_MAIN_END();
}
