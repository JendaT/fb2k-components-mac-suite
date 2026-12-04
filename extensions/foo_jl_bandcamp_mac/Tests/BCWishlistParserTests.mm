// TEST_DEPS: src/Core/BCResponseParser.mm
#import <Foundation/Foundation.h>
#include "TestHarness.h"
#include "../src/Core/BCWishlistParser.h"

static NSData *D(NSString *s) { return [s dataUsingEncoding:NSUTF8StringEncoding]; }

int main() {
    @autoreleasepool {
        g_context = "html unescape";
        CHECK([[BCWishlistParser htmlUnescape:@"&quot;a&quot; &amp; b &lt;c&gt; &#39;d&#x27; &#233;&#xe9;"] isEqualToString:@"\"a\" & b <c> 'd' éé"], "entities");
        CHECK([[BCWishlistParser htmlUnescape:@"plain"] isEqualToString:@"plain"], "plain");
        CHECK([[BCWishlistParser htmlUnescape:@"a & b &unknown; &#; &#xzz; &amp"] isEqualToString:@"a & b &unknown; &#; &#xzz; &amp"], "stray ampersands stay");
        CHECK([[BCWishlistParser htmlUnescape:@"&#0;&#xD800;&#x110000;"] isEqualToString:@"&#0;&#xD800;&#x110000;"], "invalid code points stay");

        g_context = "page";
        NSString *html = @"<html><head><title>x &amp; y</title></head><body><div id=\"pagedata\" data-blob=\"{&quot;fan_data&quot;:{&quot;fan_id&quot;:4242,&quot;name&quot;:&quot;A &amp;amp; B&quot;},"
            "&quot;wishlist_data&quot;:{&quot;item_count&quot;:228,&quot;hidden&quot;:false}}\"></div></body></html>";
        BCWishlistPage *page = [BCWishlistParser pageFromHTML:D(html)];
        CHECK(page != nil, "page parsed");
        CHECK([page.fanId isEqualToString:@"4242"], "fan id");
        CHECK_EQ(page.itemCount, 228, "item count");
        CHECK(!page.hidden, "not hidden");
        BCWishlistPage *swapped = [BCWishlistParser pageFromHTML:D(@"<div data-blob=\"{&quot;fan_data&quot;:{&quot;fan_id&quot;:7},&quot;wishlist_data&quot;:{&quot;item_count&quot;:0,&quot;hidden&quot;:true}}\" id=\"pagedata\">")];
        CHECK(swapped != nil && [swapped.fanId isEqualToString:@"7"] && swapped.itemCount == 0 && swapped.hidden, "attribute before id, hidden, 0 items");
        BCWishlistPage *bare = [BCWishlistParser pageFromHTML:D(@"<div id=\"pagedata\" data-blob=\"{}\">")];
        CHECK(bare != nil && bare.fanId.length == 0 && bare.itemCount == -1 && !bare.hidden, "empty blob: no fan id, unknown count");
        CHECK([BCWishlistParser pageFromHTML:D(@"<html>not found</html>")] == nil, "no pagedata");
        CHECK([BCWishlistParser pageFromHTML:D(@"<div id=\"pagedata\" data-blob=\"nope\">")] == nil, "blob not JSON");
        CHECK([BCWishlistParser pageFromHTML:D(@"<div id=\"pagedata\">")] == nil, "no blob");
        CHECK([BCWishlistParser pageFromHTML:[NSData data]] == nil, "empty data");
        CHECK([BCWishlistParser pageFromHTML:D(@"<div id=\"pagedata\" data-blob=\"{&quot;fan_data&quot;:{&quot;fan_id&quot;:&quot;12/3&quot;}}\">")].fanId.length == 0, "fan id must be digits");

        g_context = "list";
        NSData *list = D(@"{\"items\":[{\"tralbum_type\":\"a\",\"tralbum_id\":11,\"item_title\":\"First\",\"band_name\":\"Band\",\"num_streamable_tracks\":9},"
            "{\"tralbum_type\":\"t\",\"tralbum_id\":12,\"item_title\":\"Single\",\"num_streamable_tracks\":null},"
            "{\"tralbum_type\":\"a\",\"tralbum_id\":13,\"num_streamable_tracks\":0},"
            "{\"tralbum_type\":\"p\",\"tralbum_id\":14},{\"tralbum_type\":\"a\",\"tralbum_id\":\"1x\"},{\"tralbum_type\":\"a\"},7],"
            "\"more_available\":true,\"last_token\":\"1700000000:5:a::\"}");
        BCWishlistList *got = [BCWishlistParser listFromData:list];
        CHECK(got != nil && got.items.count == 3, "three usable items");
        CHECK([got.items[0].key isEqualToString:@"a:11"] && [got.items[0].title isEqualToString:@"First"] && [got.items[0].artist isEqualToString:@"Band"], "first item");
        CHECK_EQ(got.items[0].streamable, 9, "streamable count");
        CHECK([got.items[1].key isEqualToString:@"t:12"] && got.items[1].streamable == -1, "single track, count unknown");
        CHECK_EQ(got.items[2].streamable, 0, "zero streamable");
        CHECK(got.more && [got.lastToken isEqualToString:@"1700000000:5:a::"], "more and token");
        BCWishlistList *last = [BCWishlistParser listFromData:D(@"{\"items\":[],\"more_available\":false}")];
        CHECK(last != nil && last.items.count == 0 && !last.more && last.lastToken.length == 0, "empty last page");
        CHECK([BCWishlistParser listFromData:D(@"{\"items\":[]}")] == nil, "no more_available: not a usable answer");
        CHECK([BCWishlistParser listFromData:D(@"{\"items\":[],\"more_available\":\"true\"}")] == nil, "more_available as text");
        CHECK([BCWishlistParser listFromData:D(@"{\"items\":[],\"more_available\":null}")] == nil, "more_available null");
        CHECK([BCWishlistParser listFromData:D(@"{\"items\":[],\"more_available\":1}")] == nil, "more_available as a number");
        CHECK([BCWishlistParser listFromData:D(@"{\"error\":true}")] == nil, "no items key");
        CHECK([BCWishlistParser listFromData:D(@"nope")] == nil, "not JSON");

        g_context = "details";
        NSData *details = D(@"{\"id\":11,\"type\":\"a\",\"title\":\"First\",\"tralbum_artist\":\"Band\",\"bandcamp_url\":\"https://seller.example/album/first\","
            "\"art_id\":99001,\"release_date\":1269475200,\"band\":{\"name\":\"Seller\"},\"tracks\":["
            "{\"track_id\":101,\"title\":\"One\",\"track_num\":1,\"duration\":60.5,\"band_name\":\"Band\",\"streaming_url\":{\"mp3-128\":\"https://bandcamp.com/stream_redirect?x=1\"}},"
            "{\"track_id\":102,\"title\":\"Two\",\"track_num\":null,\"duration\":30,\"band_name\":\"\",\"streaming_url\":{\"mp3-128\":\"https://bandcamp.com/stream_redirect?x=2\"}},"
            "{\"track_id\":103,\"title\":\"Locked\",\"streaming_url\":null},"
            "{\"track_id\":104,\"title\":\"Off\",\"is_streamable\":false,\"streaming_url\":{\"mp3-128\":\"https://bandcamp.com/stream_redirect?x=4\"}}]}");
        BCAlbum *a = [BCWishlistParser albumFromDetailsData:details key:@"a:11"];
        CHECK(a != nil, "album parsed");
        CHECK([a.albumId isEqualToString:@"a:11"], "album id");
        CHECK([a.title isEqualToString:@"First"] && [a.artist isEqualToString:@"Band"], "names");
        CHECK([a.labelName isEqualToString:@"Seller"], "seller is band.name");
        CHECK([a.pageURL isEqualToString:@"https://seller.example/album/first"], "page");
        CHECK([a.coverArt isEqualToString:@"99001"], "art id");
        CHECK([a.year isEqualToString:@"2010"], "year from release date");
        CHECK(a.songs.count == 2, "only streamable songs");
        CHECK([a.songs[0].path isEqualToString:@"bandcamp://track/101"] && [a.songs[0].songId isEqualToString:@"t:101"], "song path");
        CHECK_EQ(a.songs[0].number, 1, "track number");
        CHECK(a.songs[0].duration == 60.5, "duration");
        CHECK_EQ(a.songs[1].number, 2, "missing track number is its position");
        CHECK([a.songs[1].artist isEqualToString:@"Band"], "missing track artist is the album's");
        CHECK([a.songs[0].album isEqualToString:@"First"] && [a.songs[0].albumArtist isEqualToString:@"Band"], "album on song");
        CHECK([a.songs[0].coverArt isEqualToString:@"99001"], "cover on song");
        CHECK_EQ(a.songCount, 2, "song count");

        BCAlbum *single = [BCWishlistParser albumFromDetailsData:D(@"{\"id\":\"12\",\"title\":\"Single\",\"tralbum_artist\":\"Solo\",\"tracks\":[{\"track_id\":12,\"title\":\"Single\",\"track_num\":null,\"streaming_url\":{\"mp3-128\":\"https://bandcamp.com/stream_redirect?x\"}}]}")
                                                      key:@"t:12"];
        CHECK(single != nil && single.songs.count == 1 && single.songs[0].number == 1, "single track is number 1");
        CHECK(single.labelName.length == 0 && single.pageURL.length == 0 && single.year.length == 0 && single.coverArt.length == 0, "missing fields are empty");

        BCAlbum *none = [BCWishlistParser albumFromDetailsData:D(@"{\"id\":13,\"title\":\"Silent\",\"tracks\":[{\"track_id\":1,\"streaming_url\":null}]}") key:@"a:13"];
        CHECK(none != nil && none.songs.count == 0, "no streamable song: an album with no songs");
        CHECK([BCWishlistParser albumFromDetailsData:details key:@"a:12"] == nil, "other item's answer");
        CHECK([BCWishlistParser albumFromDetailsData:details key:@"x"] == nil, "bad key");
        CHECK([BCWishlistParser albumFromDetailsData:D(@"{\"id\":11}") key:@"a:11"] == nil, "no tracks key");
        CHECK([BCWishlistParser albumFromDetailsData:D(@"<html>") key:@"a:11"] == nil, "not JSON");

        g_context = "streaming urls of an album";
        NSDictionary *all = [BCWishlistParser streamingURLsFromDetailsData:details];
        CHECK(all.count == 2 && [all[@"t:101"] isEqualToString:@"https://bandcamp.com/stream_redirect?x=1"] && [all[@"t:102"] isEqualToString:@"https://bandcamp.com/stream_redirect?x=2"],
              "the streamable songs with a link, nothing else");
        CHECK([BCWishlistParser streamingURLsFromDetailsData:D(@"nope")].count == 0 && [BCWishlistParser streamingURLsFromDetailsData:D(@"{}")].count == 0, "not details");

        g_context = "streaming url";
        CHECK([[BCWishlistParser streamingURLFromDetailsData:details songId:@"t:102"] isEqualToString:@"https://bandcamp.com/stream_redirect?x=2"], "link of song");
        CHECK([BCWishlistParser streamingURLFromDetailsData:details songId:@"t:103"].length == 0, "no link");
        CHECK([BCWishlistParser streamingURLFromDetailsData:details songId:@"t:999"].length == 0, "other song");
        CHECK([BCWishlistParser streamingURLFromDetailsData:details songId:@"a:11"].length == 0 && [BCWishlistParser streamingURLFromDetailsData:details songId:@"t:"].length == 0, "bad ids");
        CHECK([BCWishlistParser streamingURLFromDetailsData:D(@"nope") songId:@"t:102"].length == 0, "not JSON");
    }
    TEST_MAIN_END();
}
