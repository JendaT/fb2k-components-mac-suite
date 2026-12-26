#include "CacheTestSupport.h"
#include "ThreadExecutor.h"
#include "cloud_streamer/StreamResolver.h"

using namespace jl;
using namespace jl::cloud_streamer;

// Stand-ins for yt-dlp and Mixcloud's server.
namespace {
struct Fake {
    bool available = true, abortedInCheck = false;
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
StreamLookups lookups() {
    return {[](std::atomic<bool>* abort) {
                if (fake->abortedInCheck && abort) *abort = true;
                return fake->available;
            },
            [](const std::string& address, std::atomic<bool>* abort) {
                Fake* f = fake;
                f->address = address;
                ++f->lookups;
                while (f->hold && !(abort && *abort)) std::this_thread::sleep_for(Millis(1));
                if (abort && *abort) { f->sawAbort = true; return refused(JLCloudError::Cancelled, "Operation cancelled"); }
                return f->answer;
            },
            [](const std::string& user, const std::string& slug, std::atomic<bool>*) {
                ++fake->tracklists;
                fake->tracklistOf = user + "/" + slug;
                return fake->tracklist;
            }};
}
ThreadExecutor& executor = *new ThreadExecutor;
const std::shared_ptr<Executor> shared(&executor, [](Executor*) {});
const auto clock_ = std::make_shared<ManualClock>();
const auto log_ = std::make_shared<Lines>();
const auto streams = std::make_shared<StreamCache>(clock_, log_);
MetadataCache& metadata = *new MetadataCache(std::make_shared<MemoryFiles>(nullptr, path::Style::Posix), shared, clock_, log_, "/cache", path::Style::Posix);
const std::shared_ptr<MetadataCache> metadataShared(&metadata, [](MetadataCache*) {});
StreamResolver& made() { return *new StreamResolver(shared, streams, metadataShared, lookups(), log_); }
StreamResolver& resolver() {
    static StreamResolver& r = [&]() -> StreamResolver& {
        metadata.initialize();
        StreamResolver& first = made();
        first.initialize();
        return first;
    }();
    return r;
}
void start(YtDlpResult answer) {
    fake = new Fake;                                               // the old one may still be in use on a worker
    fake->answer = std::move(answer);
    fake->tracklist.success = false;
    streams->clear();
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
    fake->abortedInCheck = true;                                   // an abort ends the check too, with no yt-dlp found
    abort = false;
    r = resolver().resolve("soundcloud://dj-one/a", &abort);
    CHECK(!r.success && r.error == JLCloudError::Cancelled && r.errorMessage == "Operation cancelled");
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
    const auto stored = metadata.get(address);
    CHECK(stored.has_value() && stored->internalURL == address && stored->webURL == "https://soundcloud.com/dj-one/ař");
    CHECK_EQ(stored->service, CloudService::SoundCloud);
    CHECK(!metadata.get("soundcloud://dj-one/ař").has_value());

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
    CHECK(!streams->get("soundcloud://dj-one/b").has_value());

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
    CHECK_EQ(metadata.get("mixcloud://dj-one/m")->chapters.size(), 2);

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
    CHECK(executor.spinUntil([] { return fake->sawAbort.load(); }));
}

TEST(prefetch) {
    start(found("https://cdn.example/p"));
    int told = 0;
    fake->hold = true;
    resolver().prefetch("soundcloud://dj-one/p", [&] { told += executor.onMain() ? 1 : 100; });
    CHECK(executor.lastPriority == Priority::Utility);
    CHECK(executor.spinUntil([] { return fake->lookups == 1; }));
    CHECK(resolver().isResolving("soundcloud://dj-one/p"));
    resolver().prefetch("soundcloud://dj-one/p", [&] { told += 100; });     // already running
    fake->hold = false;
    CHECK(executor.spinUntil([&] { return told != 0; }));
    CHECK(!resolver().isResolving("soundcloud://dj-one/p"));
    resolver().prefetch("soundcloud://dj-one/p", [&] { told += 100; });     // already cached
    resolver().prefetch("", [&] { told += 100; });
    executor.spinUntil([] { return false; }, 0.1);
    CHECK_EQ(told, 1);
    CHECK_EQ(fake->lookups, 1);
}

TEST(freshLink) {
    start(found("https://cdn.example/f1"));
    clock_->setWall(fromUnixSeconds(1000));
    CHECK(resolver().resolve("youtube://-bC_dE3fGh4").success);
    fake->answer = found("https://cdn.example/f2");
    const auto go = [] { return false; };
    CHECK_EQ(resolver().freshLink("youtube://-bC_dE3fGh4", *clock_, go), "https://cdn.example/f2");   // past the cache
    fake->answer.trackInfo->streamAvailableAt = 1005;              // works in five seconds
    int asked = 0;
    const auto later = [&] {
        if (++asked == 3) clock_->setWall(fromUnixSeconds(1005));
        return false;
    };
    CHECK_EQ(resolver().freshLink("youtube://-bC_dE3fGh4", *clock_, later), "https://cdn.example/f2");
    CHECK(asked >= 3);
    clock_->setWall(fromUnixSeconds(1000));
    asked = 0;
    CHECK_EQ(resolver().freshLink("youtube://-bC_dE3fGh4", *clock_, [&] { return ++asked > 40; }), "");
    fake->answer = refused(JLCloudError::GeoRestricted, "no");
    CHECK_EQ(resolver().freshLink("youtube://-bC_dE3fGh4", *clock_, go), "");
}

// Quit comes while the news of a finished prefetch waits for the main thread.
TEST(prefetchedAsItQuits) {
    start(found("https://cdn.example/q"));
    executor.spinFor(0.05);
    StreamResolver& closing = made();
    int told = 0;
    closing.prefetch("soundcloud://dj-one/q", [&] { ++told; });
    for (int i = 0; i < 10000 && executor.waitingForMain() == 0; ++i) std::this_thread::sleep_for(Millis(1));
    CHECK(executor.waitingForMain() != 0 && fake->lookups == 1);
    closing.shutdown();
    executor.spinFor(0.1);
    CHECK_EQ(told, 0);
}

TEST(afterShutdown) {
    start(found("https://cdn.example/z"));
    StreamResolver* closed = &made();
    closed->shutdown();
    closed->shutdown();
    CHECK(log_->has("StreamResolver shutdown complete"));
    const ResolveResult r = closed->resolve("soundcloud://dj-one/z");
    CHECK(!r.success && r.error == JLCloudError::Cancelled);
    CHECK_EQ(r.errorMessage, "Resolver is shutdown");
    CHECK_EQ(fake->lookups, 0);
    metadata.shutdown();
}
