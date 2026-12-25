#include "CacheTestSupport.h"
#import "../src/Core/CloudTrack.h"
#import "../src/Services/CloudSearchService.h"
#include "../src/Services/CloudTrackSeeder.h"

using namespace cloud_streamer;

// Stand-ins for yt-dlp and Mixcloud's server, in place of YtDlpWrapper.mm and MixcloudAPI.mm.
static YtDlpSearchResult found;
static MixcloudSearchResult mixes;
static std::string asked;

namespace cloud_streamer {
YtDlpWrapper& YtDlpWrapper::shared() { static auto* w = new YtDlpWrapper; return *w; }
YtDlpSearchResult YtDlpWrapper::search(CloudService service, const std::string& query, int maxResults, std::atomic<bool>* abort, int timeout) {
    CHECK(abort && !*abort);
    asked = std::string(URLUtils::serviceName(service)) + "|" + query + "|" + std::to_string(maxResults) + "|" + std::to_string(timeout);
    return found;
}
MixcloudAPI& MixcloudAPI::shared() { static auto* a = new MixcloudAPI; return *a; }
MixcloudSearchResult MixcloudAPI::search(const std::string& query, int maxResults, std::atomic<bool>* abort, int timeout) {
    CHECK(abort && !*abort);
    asked = "api|" + query + "|" + std::to_string(maxResults) + "|" + std::to_string(timeout);
    return mixes;
}
}

struct Outcome { NSArray<CloudTrack*>* tracks; NSError* error; };
static Outcome searched(CloudServiceType service) {
    static Outcome out;
    static bool there;
    there = false;
    [CloudSearchService.shared startSearch:@"řeka" service:service client:CloudSearchClientBrowser maxResults:7 timeoutSeconds:9
                                completion:^(NSArray<CloudTrack*>* tracks, NSError* error) { out = {tracks, error}; there = true; }];
    CHECK(spinUntil([&] { return there; }));
    return out;
}
static std::string text(NSString* s) { return s ? s.UTF8String : "(nil)"; }
static std::string all(CloudTrack* t) {
    return text(t.title) + "|" + text(t.artist) + "|" + text(t.webURL) + "|" + text(t.internalURL) + "|" + text(t.trackId) + "|" +
        text(t.thumbnailURL) + "|" + text(t.formattedDuration);
}

TEST(ytDlpEntries) {
    found = {};
    found.success = true;
    found.entries = {{"Title", "Uploader", "https://soundcloud.com/dj-one/a", "123", "https://img.example/1.jpg", 187.5}, {"T", "", "https://example.com/x", "", "", 0}};
    Outcome o = searched(CloudServiceTypeSoundCloud);
    CHECK_EQ(asked, "SoundCloud|řeka|7|9");
    CHECK(!o.error && o.tracks.count == 2);
    CHECK_EQ(all(o.tracks[0]), "Title|Uploader|https://soundcloud.com/dj-one/a|soundcloud://dj-one/a|123|https://img.example/1.jpg|3:07");
    CHECK_EQ(all(o.tracks[1]), "T||https://example.com/x|https://example.com/x||(nil)|--:--");
    found.entries = {{"V", "U", "https://www.youtube.com/watch?v=-bC_dE3fGh4", "-bC_dE3fGh4", "", 60}};
    o = searched(CloudServiceTypeYouTube);
    CHECK_EQ(asked, "YouTube|řeka|7|9");
    CHECK(o.tracks.count == 1 && all(o.tracks[0]) == "V|U|https://www.youtube.com/watch?v=-bC_dE3fGh4|youtube://-bC_dE3fGh4|-bC_dE3fGh4|(nil)|1:00");
}

TEST(ytDlpErrors) {
    found = {};
    found.error = JLCloudError::RateLimited;
    found.errorMessage = "ERROR: HTTP Error 429";
    Outcome o = searched(CloudServiceTypeSoundCloud);
    CHECK(!o.tracks);
    CHECK_EQ(o.error.code, 24);
    CHECK_EQ(text(o.error.localizedDescription), "ERROR: HTTP Error 429");
    found.errorMessage = "";
    o = searched(CloudServiceTypeSoundCloud);
    CHECK_EQ(text(o.error.localizedDescription), "Search failed");
    found.errorMessage = "\xff";                                   // no text
    CHECK_EQ(text(searched(CloudServiceTypeSoundCloud).error.localizedDescription), "");
}

TEST(mixcloudEntries) {
    mixes = {};
    mixes.success = true;
    mixes.tracks = {{"Mix", "mix-one", "dj-one", "DJ One", "https://img.example/m.jpg", 3723}, {"Other", "o", "dj-one", "", "", 0}};
    const Outcome o = searched(CloudServiceTypeMixcloud);
    CHECK_EQ(asked, "api|řeka|7|9");
    CHECK(!o.error && o.tracks.count == 2);
    CHECK_EQ(all(o.tracks[0]), "Mix|DJ One|https://www.mixcloud.com/dj-one/mix-one/|mixcloud://dj-one/mix-one|dj-one/mix-one|https://img.example/m.jpg|1:02:03");
    CHECK_EQ(all(o.tracks[1]), "Other||https://www.mixcloud.com/dj-one/o/|mixcloud://dj-one/o|dj-one/o|(nil)|--:--");
}

TEST(mixcloudErrors) {
    mixes = {};
    mixes.error = JLCloudError::NetworkError;
    mixes.networkDown = true;
    Outcome o = searched(CloudServiceTypeMixcloud);
    CHECK_EQ(o.error.code, 20);
    CHECK_EQ(text(o.error.localizedDescription), "Mixcloud search failed");
    CHECK([o.error.userInfo[CloudSearchNetworkDownKey] boolValue]);
    mixes.errorMessage = "HTTP error: 500";
    CHECK_EQ(text(searched(CloudServiceTypeMixcloud).error.localizedDescription), "HTTP error: 500");
}

TEST(seeding) {
    metadataCache().initialize();
    CloudTrack* one = [[CloudTrack alloc] initWithTitle:@"One" artist:@"A" webURL:@"https://soundcloud.com/dj-one/a" duration:60 trackId:@"1" thumbnailURL:@"https://img.example/1.jpg"];
    seedMetadata(one, false);
    auto held = metadataCache().get("soundcloud://dj-one/a");
    CHECK(held.has_value() && held->title == "One" && held->artist == "A" && held->duration == 60);
    CHECK(held->webURL == "https://soundcloud.com/dj-one/a" && held->thumbnailURL == "https://img.example/1.jpg" && held->service == CloudService::SoundCloud);
    for (const bool thumbnail : {false, true}) {                   // what is there stays
        one.title = @"Changed";
        seedMetadata(one, thumbnail);
        CHECK_EQ(metadataCache().get("soundcloud://dj-one/a")->title, "One");
    }
    CloudTrack* two = [[CloudTrack alloc] initWithTitle:@"Two" artist:@"A" webURL:@"https://soundcloud.com/dj-one/b" duration:60 trackId:@"2" thumbnailURL:nil];
    seedMetadata(two, true);
    CHECK_EQ(metadataCache().get("soundcloud://dj-one/b")->title, "Two");
    seedMetadata([[CloudTrack alloc] initWithTitle:@"No address" artist:@"" webURL:@"" duration:0 trackId:@"" thumbnailURL:nil], true);
    seedMetadata(nil, true);
    CHECK_EQ(metadataCache().size(), 2);
}

TEST(shutdown) {
    [CloudSearchService.shared shutdown];
    __block int calls = 0;
    CHECK(![CloudSearchService.shared startSearch:@"a" service:CloudServiceTypeMixcloud client:CloudSearchClientProvider maxResults:7 timeoutSeconds:9
                                       completion:^(NSArray<CloudTrack*>*, NSError*) { ++calls; }]);
    spinUntil([] { return false; }, 0.1);
    CHECK_EQ(calls, 0);
    metadataCache().shutdown();                                    // before the home folder goes
}
