#import <Foundation/Foundation.h>
#include "TestHarness.h"
#include "../src/Core/BCResponseParser.h"

static NSData *D(NSString *s) { return [s dataUsingEncoding:NSUTF8StringEncoding]; }

int main() {
    @autoreleasepool {
        g_context = "list";
        NSData *list = D(@"{\"subsonic-response\":{\"status\":\"ok\",\"albumList2\":{\"album\":["
            "{\"id\":\"a:1\",\"name\":\"First\",\"artist\":\"Artist One\",\"coverArt\":\"a:1\",\"created\":\"2024-01-02T03:04:05Z\",\"genre\":\"Ambient\",\"songCount\":3},"
            "{\"id\":\"a:2\",\"name\":\"Second\",\"songCount\":1}]}}}");
        NSArray<BCAlbum *> *albums = [BCResponseParser albumsFromListData:list];
        CHECK(albums.count == 2, "two albums");
        CHECK([albums[0].albumId isEqualToString:@"a:1"], "id");
        CHECK([albums[0].title isEqualToString:@"First"], "title");
        CHECK([albums[0].artist isEqualToString:@"Artist One"], "artist");
        CHECK([albums[0].genre isEqualToString:@"Ambient"], "genre");
        CHECK([albums[0].created isEqualToString:@"2024-01-02T03:04:05Z"], "created");
        CHECK_EQ(albums[0].songCount, 3, "songCount");
        CHECK(albums[0].songs.count == 0, "songs empty");
        CHECK(albums[1].artist.length == 0 && albums[1].year.length == 0, "missing fields are empty");
        CHECK(albums[1].albumId != nil && albums[1].coverArt != nil, "no nil strings");
        CHECK([BCResponseParser albumsFromListData:D(@"{\"subsonic-response\":{\"status\":\"ok\",\"albumList2\":{}}}")].count == 0, "no album key is empty list");
        CHECK([BCResponseParser albumsFromListData:D(@"nope")] == nil, "non-JSON is nil");
        CHECK([BCResponseParser albumsFromListData:D(@"{\"error\":true}")] == nil, "error answer is nil");
        NSArray *noId = [BCResponseParser albumsFromListData:D(@"{\"subsonic-response\":{\"albumList2\":{\"album\":[{\"name\":\"x\"},{\"id\":\"a:3\",\"name\":\"y\"}]}}}")];
        CHECK(noId.count == 1, "album without id dropped");
        NSArray *single = [BCResponseParser albumsFromListData:D(@"{\"subsonic-response\":{\"albumList2\":{\"album\":{\"id\":\"a:9\",\"name\":\"Solo\",\"songCount\":2}}}}")];
        CHECK(single.count == 1, "single album as object");

        g_context = "album";
        NSData *album = D(@"{\"subsonic-response\":{\"status\":\"ok\",\"album\":{\"id\":\"a:1\",\"name\":\"First\",\"artist\":\"Artist One\",\"genre\":\"Ambient\",\"song\":["
            "{\"id\":\"t:11\",\"title\":\"One\",\"artist\":\"Artist One\",\"album\":\"First\",\"track\":1,\"duration\":123,\"year\":2020,\"genre\":\"Ambient\",\"coverArt\":\"a:1\",\"size\":4096},"
            "{\"id\":\"t:12\",\"title\":\"Two\",\"track\":2,\"duration\":60.5,\"year\":\"2021\"},"
            "{\"id\":\"x:13\",\"title\":\"Bad kind\"},"
            "{\"id\":\"t:1/4\",\"title\":\"Bad digits\"}]}}}");
        BCAlbum *a = [BCResponseParser albumFromData:album];
        CHECK(a != nil, "album parsed");
        CHECK(a.songs.count == 2, "bad song ids dropped");
        CHECK([a.songs[0].songId isEqualToString:@"t:11"], "song id");
        CHECK([a.songs[0].path isEqualToString:@"bandcamp://track/11"], "song path");
        CHECK([a.songs[0].title isEqualToString:@"One"], "song title");
        CHECK_EQ(a.songs[0].number, 1, "track");
        CHECK(a.songs[0].duration == 123.0, "duration");
        CHECK_EQ(a.songs[0].size, 4096, "size");
        CHECK([a.songs[0].year isEqualToString:@"2020"], "numeric year");
        CHECK([a.songs[1].year isEqualToString:@"2021"], "string year");
        CHECK(a.songs[1].duration == 60.5, "fractional duration");
        CHECK([a.year isEqualToString:@"2020"], "album year is first song year");
        CHECK([a.songs[1].albumArtist isEqualToString:@"Artist One"], "album artist on song");
        CHECK(a.songs[1].artist.length == 0 && a.songs[1].album.length == 0, "missing song strings empty");

        BCAlbum *noYear = [BCResponseParser albumFromData:D(@"{\"subsonic-response\":{\"album\":{\"id\":\"a:5\",\"name\":\"N\",\"song\":[{\"id\":\"t:1\",\"title\":\"a\"},{\"id\":\"t:2\",\"title\":\"b\",\"year\":\"\"},{\"id\":\"t:3\",\"title\":\"c\",\"year\":1999}]}}}")];
        CHECK([noYear.year isEqualToString:@"1999"], "first non-empty year");
        CHECK_EQ(noYear.songs[0].number, 0, "missing track is 0");

        BCAlbum *noSong = [BCResponseParser albumFromData:D(@"{\"subsonic-response\":{\"album\":{\"id\":\"a:6\",\"name\":\"Empty\"}}}")];
        CHECK(noSong != nil && noSong.songs.count == 0, "missing song key is empty album");
        BCAlbum *one = [BCResponseParser albumFromData:D(@"{\"subsonic-response\":{\"album\":{\"id\":\"a:7\",\"name\":\"One\",\"song\":{\"id\":\"t:70\",\"title\":\"Only\",\"year\":2018}}}}")];
        CHECK(one.songs.count == 1 && [one.songs[0].path isEqualToString:@"bandcamp://track/70"], "single song as object");
        CHECK([one.year isEqualToString:@"2018"], "year from single song");
        CHECK([BCResponseParser albumFromData:D(@"[1,2]")] == nil, "non-object is nil");
        CHECK([BCResponseParser albumFromData:D(@"{\"subsonic-response\":{}}")] == nil, "no album is nil");

        g_context = "result";
        NSData *ok = D(@"{\"subsonic-response\":{\"status\":\"ok\",\"version\":\"1.16.1\"}}");
        CHECK_EQ([BCResponseParser resultForStatus:200 data:ok], BCResultOK, "ok");
        CHECK_EQ([BCResponseParser resultForStatus:200 data:D(@"{\"error\":true,\"error_message\":\"bad version\"}")], BCResultUnsupported, "bad version");
        CHECK_EQ([BCResponseParser resultForStatus:500 data:[NSData data]], BCResultBadLogin, "500 empty");
        CHECK_EQ([BCResponseParser resultForStatus:500 data:nil], BCResultBadLogin, "500 nil");
        CHECK_EQ([BCResponseParser resultForStatus:200 data:D(@"<html>")], BCResultServerError, "non-JSON");
        CHECK_EQ([BCResponseParser resultForStatus:200 data:nil], BCResultServerError, "no data");
        CHECK_EQ([BCResponseParser resultForStatus:503 data:ok], BCResultServerError, "503");
        CHECK_EQ([BCResponseParser resultForStatus:200 data:D(@"{\"subsonic-response\":{\"status\":\"failed\",\"error\":{\"code\":40,\"message\":\"x\"}}}")], BCResultBadLogin, "subsonic code 40");
        CHECK_EQ([BCResponseParser resultForStatus:200 data:D(@"{\"subsonic-response\":{\"status\":\"failed\",\"error\":{\"code\":0}}}")], BCResultServerError, "other failure");
    }
    TEST_MAIN_END();
}
