#include "CacheTestSupport.h"

using namespace cloud_streamer;

// Stand-ins for yt-dlp and Mixcloud's server, in place of YtDlpWrapper.mm and MixcloudAPI.mm.
namespace {
struct Fake {
    bool available = true;
    std::atomic<bool> hold{false};
    std::atomic<bool> sawAbort{false};
    std::atomic<int> lookups{0}, tracklists{0};
    std::string address, tracklistOf;
    YtDlpResult answer;
    MixcloudTracklistResult tracklist;
};
Fake* fake = new Fake;

YtDlpResult found(const std::string& streamURL, const std::string& title = "Title") {
    YtDlpResult r;
    r.success = true;
    r.streamURL = streamURL;
    r.trackInfo = TrackInfo{};
    r.trackInfo->title = title;
    r.trackInfo->artist = "Artist";
    r.trackInfo->uploader = "Uploader";
    r.trackInfo->duration = 600;
    return r;
}
YtDlpResult refused(JLCloudError error, const std::string& message) {
    YtDlpResult r;
    r.error = error;
    r.errorMessage = message;
    return r;
}
StreamResolver& resolver() {
    static StreamResolver* r = [] {
        MetadataCache::shared().initialize();
        auto* made = new StreamResolver;
        made->initialize();
        return made;
    }();
    return *r;
}
void start(YtDlpResult answer) {
    fake = new Fake;                                               // the old one may still be in use on a worker
    fake->answer = std::move(answer);
    fake->tracklist.success = false;
    StreamCache::shared().clear();
}
}

namespace cloud_streamer {
YtDlpWrapper& YtDlpWrapper::shared() { static auto* w = new YtDlpWrapper; return *w; }
bool YtDlpWrapper::isAvailable(std::atomic<bool>*) { return fake->available; }
YtDlpResult YtDlpWrapper::extractMetadata(const std::string& address, std::atomic<bool>* abort, int) {
    Fake* f = fake;
    f->address = address;
    ++f->lookups;
    while (f->hold && !(abort && *abort)) usleep(1000);
    if (abort && *abort) { f->sawAbort = true; return refused(JLCloudError::Cancelled, "Operation cancelled"); }
    return f->answer;
}
MixcloudAPI& MixcloudAPI::shared() { static auto* a = new MixcloudAPI; return *a; }
MixcloudTracklistResult MixcloudAPI::fetchTracklist(const std::string& user, const std::string& slug, std::atomic<bool>*) {
    ++fake->tracklists;
    fake->tracklistOf = user + "/" + slug;
    return fake->tracklist;
}
}

TEST(refusedBeforeAnyLookup) {
    start(found("https://cdn.example/a"));
    ResolveResult r = resolver().resolve("");
    CHECK(!r.success && r.error == JLCloudError::InvalidURL);
    CHECK_EQ(r.errorMessage, "Empty URL");
    r = resolver().resolve("soundcloud://dj-one");
    CHECK(!r.success && r.error == JLCloudError::InvalidURL);
    CHECK_EQ(r.errorMessage, "Failed to convert internal URL to web URL");
    std::atomic<bool> abort{true};
    r = resolver().resolve("soundcloud://dj-one/a", &abort);
    CHECK(!r.success && r.error == JLCloudError::Cancelled);
    CHECK_EQ(r.errorMessage, "Operation cancelled");
    fake->available = false;
    r = resolver().resolve("soundcloud://dj-one/a");
    CHECK(!r.success && r.error == JLCloudError::YtDlpNotFound);
    CHECK_EQ(r.errorMessage, "yt-dlp binary not configured or invalid");
    CHECK_EQ(fake->lookups, 0);
    CHECK(!resolver().isResolving("soundcloud://dj-one/a") && !resolver().isResolving("soundcloud://dj-one"));
}

TEST(foundLinksAreCached) {
    const std::string address = "soundcloud://dj-one/a%C5%99";
    start(found("https://cdn.example/a"));
    fake->answer.trackInfo->streamAvailableAt = 1234.5;
    fake->answer.trackInfo->webURL = "https://other.example/";
    ResolveResult r = resolver().resolve(address);
    CHECK(r.success && r.error == JLCloudError::None && r.streamURL == "https://cdn.example/a");
    CHECK_EQ(r.availableAt, 1234.5);
    CHECK_EQ(fake->address, "https://soundcloud.com/dj-one/ař");
    CHECK_EQ(fake->tracklists, 0);
    CHECK_EQ(r.trackInfo->webURL, "https://other.example/");

    // The address as it was given is the key, and the entry holds the resolver's own addresses.
    const auto stored = MetadataCache::shared().get(address);
    CHECK(stored.has_value() && stored->internalURL == address && stored->webURL == "https://soundcloud.com/dj-one/ař");
    CHECK_EQ(stored->service, CloudService::SoundCloud);
    CHECK(!MetadataCache::shared().get("soundcloud://dj-one/ař").has_value());

    fake->answer = found("https://cdn.example/b");
    r = resolver().resolve(address);
    CHECK(r.success && r.streamURL == "https://cdn.example/a" && r.availableAt == 1234.5);
    CHECK(r.trackInfo.has_value() && r.trackInfo->title == "Title");
    CHECK_EQ(fake->lookups, 1);
    r = resolver().resolveBypassCache(address);
    CHECK(r.success && r.streamURL == "https://cdn.example/b");
    CHECK_EQ(fake->lookups, 2);
    CHECK_EQ(resolver().resolve(address).streamURL, "https://cdn.example/b");
}

TEST(errorsPassThrough) {
    start(refused(JLCloudError::GeoRestricted, "no"));
    ResolveResult r = resolver().resolve("soundcloud://dj-one/b");
    CHECK(!r.success && r.error == JLCloudError::GeoRestricted && r.errorMessage == "no");
    CHECK(!StreamCache::shared().get("soundcloud://dj-one/b").has_value());

    start(refused(JLCloudError::FormatNotFound, "Requested format"));
    CHECK_EQ(resolver().resolve("soundcloud://dj-one/b").errorMessage, "Requested format");
    r = resolver().resolve("youtube://-bC_dE3fGh4");
    CHECK_EQ(r.error, JLCloudError::FormatNotFound);
    CHECK_EQ(r.errorMessage, "This YouTube video has no audio that can be played (live streams aren't supported)");
    CHECK_EQ(fake->address, "https://www.youtube.com/watch?v=-bC_dE3fGh4");

    start(found(""));
    r = resolver().resolve("soundcloud://dj-one/b");
    CHECK(!r.success && r.error == JLCloudError::YtDlpFailed);
    CHECK_EQ(r.errorMessage, "No stream URL extracted");
}

TEST(mixcloudTracklist) {
    start(found("https://cdn.example/m"));
    fake->tracklist = {true, "", "Mix", "DJ One", {{0, "First", "A"}, {120.5, "Second", ""}}};
    fake->answer.trackInfo->chapters = {{"old", "", 0, 1}};
    ResolveResult r = resolver().resolve("mixcloud://dj-one/m");
    CHECK_EQ(fake->address, "https://www.mixcloud.com/dj-one/m/");
    CHECK_EQ(fake->tracklistOf, "dj-one/m");
    const TrackInfo info = r.trackInfo.value();
    CHECK(info.artist == "DJ One" && info.uploader == "DJ One" && info.title == "Title");
    CHECK_EQ(info.chapters.size(), 2);
    CHECK(info.chapters[0].title == "First" && info.chapters[0].artist == "A");
    CHECK(info.chapters[0].startTime == 0 && info.chapters[0].endTime == 120.5);
    CHECK(info.chapters[1].startTime == 120.5 && info.chapters[1].endTime == 600);
    CHECK_EQ(MetadataCache::shared().get("mixcloud://dj-one/m")->chapters.size(), 2);

    // Without an uploader's name the artist stays; without a tracklist so do the chapters.
    fake->tracklist.uploaderName = "";
    CHECK_EQ(resolver().resolveBypassCache("mixcloud://dj-one/m").trackInfo->artist, "Artist");
    fake->tracklist.sections.clear();
    CHECK_EQ(resolver().resolveBypassCache("mixcloud://dj-one/m").trackInfo->chapters[0].title, "old");
    fake->tracklist = {false, "error", "", "DJ One", {{0, "First", "A"}}};
    r = resolver().resolveBypassCache("mixcloud://dj-one/m");
    CHECK(r.success && r.trackInfo->artist == "Artist" && r.trackInfo->chapters[0].title == "old");
}

TEST(abortable) {
    start(found("https://cdn.example/c"));
    CHECK_EQ(resolver().resolveAbortable("soundcloud://dj-one/c", false, [] { return false; }).streamURL, "https://cdn.example/c");
    fake->hold = true;
    const ResolveResult r = resolver().resolveAbortable("soundcloud://dj-one/c", true, [] { return true; });
    CHECK(!r.success && r.error == JLCloudError::Cancelled && r.errorMessage == "Operation cancelled");
    CHECK(spinUntil([] { return fake->sawAbort.load(); }));
}

TEST(prefetch) {
    start(found("https://cdn.example/p"));
    int told = 0;
    fake->hold = true;
    resolver().prefetch("soundcloud://dj-one/p", [&] { told += NSThread.isMainThread ? 1 : 100; });
    CHECK(spinUntil([] { return fake->lookups == 1; }));
    CHECK(resolver().isResolving("soundcloud://dj-one/p"));
    resolver().prefetch("soundcloud://dj-one/p", [&] { told += 100; });     // already running
    fake->hold = false;
    CHECK(spinUntil([&] { return told != 0; }));
    CHECK(!resolver().isResolving("soundcloud://dj-one/p"));
    resolver().prefetch("soundcloud://dj-one/p", [&] { told += 100; });     // already cached
    resolver().prefetch("", [&] { told += 100; });
    spinUntil([] { return false; }, 0.1);
    CHECK_EQ(told, 1);
    CHECK_EQ(fake->lookups, 1);
}

TEST(streamCacheTimes) {
    auto* cache = new StreamCache;
    const auto left = [&](CloudService service, const std::string& link) {
        cache->set("k", link, service, 7);
        const auto entry = cache->get("k");
        return entry ? entry->timeRemaining() : -1;
    };
    CHECK_NEAR(left(CloudService::Mixcloud, "l"), 14400, 10);
    CHECK_NEAR(left(CloudService::SoundCloud, "l"), 7200, 10);
    CHECK_NEAR(left(CloudService::Unknown, "l"), 3600, 10);
    CHECK_NEAR(left(CloudService::YouTube, "l"), 3600, 10);
    CHECK_NEAR(left(CloudService::YouTube, "l?expire=" + std::to_string(time(nullptr) + 1000)), 700, 10);
    CHECK_EQ(left(CloudService::YouTube, "l?expire=" + std::to_string(time(nullptr) + 100)), -1);
    CHECK_EQ(cache->size(), 0);                                    // reading an expired one removed it
    CHECK_NEAR(left(CloudService::Mixcloud, "l"), 14400, 10);
    CHECK_EQ(cache->get("k")->streamURL, "l");
    CHECK_EQ(cache->get("k")->service, CloudService::Mixcloud);
    CHECK_EQ(cache->get("k")->availableAt, 7.0);
    cache->set("k2", "", CloudService::Mixcloud);
    cache->set("", "l", CloudService::Mixcloud);
    CHECK_EQ(cache->size(), 1);
    cache->shutdown();
    CHECK(!cache->get("k").has_value());
}

TEST(afterShutdown) {
    start(found("https://cdn.example/z"));
    auto* closed = new StreamResolver;
    closed->shutdown();
    const ResolveResult r = closed->resolve("soundcloud://dj-one/z");
    CHECK(!r.success && r.error == JLCloudError::Cancelled);
    CHECK_EQ(r.errorMessage, "Resolver is shutdown");
    CHECK_EQ(fake->lookups, 0);
    MetadataCache::shared().shutdown();                            // before the home folder goes
}
