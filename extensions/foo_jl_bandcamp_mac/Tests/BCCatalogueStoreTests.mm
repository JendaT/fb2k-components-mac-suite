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
            auto info = [](NSString *json) { return [BCResponseParser sellerInfoFromData:[json dataUsingEncoding:NSUTF8StringEncoding]]; };
            BCSellerInfo *i1 = info(@"{\"id\":5,\"bandcamp_url\":\"https://foo.bandcamp.com/album/disc\",\"band\":{\"name\":\" Foo Label \"}}");
            CHECK([i1.name isEqualToString:@"Foo Label"] && [i1.pageURL isEqualToString:@"https://foo.bandcamp.com/album/disc"], "seller name and url");
            BCSellerInfo *i2 = info(@"{\"bandcamp_url\":\"https://music.example.org/album/x\",\"band\":{\"name\":\"X\"}}");
            CHECK([i2.pageURL isEqualToString:@"https://music.example.org/album/x"], "custom domain allowed");
            const char *bad[] = {"http://foo.bandcamp.com/a", "https://u:p@foo.bandcamp.com/a", "https://u@foo.bandcamp.com/a",
                                 "https://foo.bandcamp.com:8443/a", "https:///a", "javascript:alert(1)", "foo.bandcamp.com/a", ""};
            for (const char *u : bad) {
                NSString *j = [NSString stringWithFormat:@"{\"bandcamp_url\":\"%s\",\"band\":{\"name\":\"X\"}}", u];
                BCSellerInfo *r = info(j);
                CHECK(r != nil && r.pageURL.length == 0 && [r.name isEqualToString:@"X"], u);
            }
            BCSellerInfo *i3 = info(@"{\"bandcamp_url\":\"https://foo.bandcamp.com/album/disc\"}");
            CHECK(i3 != nil && i3.name.length == 0 && i3.pageURL.length > 0, "url without name");
            CHECK(info(@"{\"error\":true,\"error_message\":\"no\"}") == nil, "error is nil");
            CHECK(info(@"{\"band\":5}") == nil && info(@"{\"band\":{\"name\":\"\"}}") == nil && info(@"<html>") == nil, "odd answer is nil");

            // The label and the page link never change display names of an ordinary album.
            BCAlbum *plain = [[BCAlbum alloc] init];
            plain.albumId = @"a:9"; plain.rawTitle = @"Zorbo - Disc"; plain.rawArtist = @"Zorbo"; plain.songCount = 1;
            BCSong *ps = [[BCSong alloc] init];
            ps.songId = @"t:91"; ps.path = @"bandcamp://track/91"; ps.rawTitle = @"1.Zorbo - Song"; ps.rawArtist = @"Zorbo"; ps.number = 1;
            plain.songs = @[ps];
            BCAlbum *p0 = [BCResponseParser albumWithDisplayNames:plain label:nil];
            BCAlbum *p1 = [BCResponseParser albumWithDisplayNames:plain label:@"Some Seller" pageURL:@"https://s.bandcamp.com/album/d"];
            CHECK([p0.title isEqualToString:p1.title] && [p0.artist isEqualToString:p1.artist], "album names unchanged by label");
            CHECK([p0.songs[0].title isEqualToString:p1.songs[0].title] && [p0.songs[0].artist isEqualToString:p1.songs[0].artist], "song names unchanged by label");
            CHECK([p1.labelName isEqualToString:@"Some Seller"] && [p1.pageURL isEqualToString:@"https://s.bandcamp.com/album/d"], "label and url set");
            CHECK(p0.pageURL.length == 0, "no url by default");
            BCAlbum *p2 = [BCResponseParser albumWithDisplayNames:p1 label:@"Other"];
            CHECK([p2.pageURL isEqualToString:@"https://s.bandcamp.com/album/d"], "copy carries the url");
            BCAlbum *back3 = [BCCatalogueStore albumsFromData:[BCCatalogueStore dataForAlbums:@[p1]]].firstObject;
            CHECK([back3.pageURL isEqualToString:@"https://s.bandcamp.com/album/d"] && [back3.labelName isEqualToString:@"Some Seller"], "url and seller round trip");
            CHECK([back3.artist isEqualToString:p0.artist], "names unchanged after round trip");
            NSString *evil = @"{\"version\":1,\"albums\":[{\"id\":\"a:1\",\"title\":\"T\",\"artist\":\"A\",\"pageURL\":\"http://x.example/a\",\"songs\":[]}]}";
            CHECK([BCCatalogueStore albumsFromData:[evil dataUsingEncoding:NSUTF8StringEncoding]].firstObject.pageURL.length == 0, "saved url is checked on load");
        }
        g_context = "profile";
        {
            BCAlbum *w = [[BCAlbum alloc] init];
            w.albumId = @"a:7"; w.rawTitle = @"W"; w.rawArtist = @"Wa"; w.coverArt = @"9001"; w.labelName = @"Seller";
            w.pageURL = @"https://s.example/album/w"; w.year = @"2010"; w.songCount = 1;
            BCSong *ws = [[BCSong alloc] init];
            ws.songId = @"t:71"; ws.path = @"bandcamp://track/71"; ws.rawTitle = @"S"; ws.rawArtist = @"Wa"; ws.number = 1; ws.coverArt = @"9001";
            w.songs = @[ws];
            NSData *file = [BCCatalogueStore dataForAlbums:@[w] profile:@"someone"];
            CHECK([BCCatalogueStore albumsFromData:file profile:@"someone"].count == 1, "same profile loads");
            BCAlbum *back = [BCCatalogueStore albumsFromData:file profile:@"someone"].firstObject;
            CHECK([back.coverArt isEqualToString:@"9001"] && [back.labelName isEqualToString:@"Seller"] && [back.year isEqualToString:@"2010"], "wishlist fields round trip");
            CHECK([BCCatalogueStore albumsFromData:file profile:@"other"] == nil, "another profile's file is never shown");
            CHECK([BCCatalogueStore albumsFromData:file profile:@""] == nil, "no profile never shows a profile's file");
            CHECK([BCCatalogueStore albumsFromData:[BCCatalogueStore dataForAlbums:@[w]] profile:@"someone"] == nil, "a file without a profile is not a wishlist file");
            CHECK([BCCatalogueStore albumsFromData:file].count == 1, "the purchases' loader ignores the profile");
        }
        CHECK([BCCatalogueStore albumsFromData:[@"nope" dataUsingEncoding:NSUTF8StringEncoding]] == nil, "garbage is nil");
        CHECK([BCCatalogueStore albumsFromData:[@"{\"version\":2,\"albums\":[]}" dataUsingEncoding:NSUTF8StringEncoding]] == nil, "other version is nil");
    }
    TEST_MAIN_END();
}
