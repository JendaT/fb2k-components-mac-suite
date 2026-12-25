#include "CacheTestSupport.h"
#include "cloud_streamer/CloudTrackSeeder.h"
#include "cloud_streamer/SearchResults.h"

using namespace jl;
using namespace jl::cloud_streamer;

static std::string all(const CloudTrack& t) {
    return t.title + "|" + t.artist + "|" + t.webURL + "|" + t.internalURL + "|" + t.trackId + "|" + t.thumbnailURL + "|" + formattedDuration(t);
}

TEST(ytDlpEntries) {
    YtDlpSearchResult found;
    found.success = true;
    found.entries = {{"Title", "Uploader", "https://soundcloud.com/dj-one/a", "123", "https://img.example/1.jpg", 187.5}, {"T", "", "https://example.com/x", "", "", 0}};
    SearchOutcome o = outcomeOf(found);
    CHECK(o.error == JLCloudError::None && o.tracks.size() == 2);
    CHECK_EQ(all(o.tracks[0]), "Title|Uploader|https://soundcloud.com/dj-one/a|soundcloud://dj-one/a|123|https://img.example/1.jpg|3:07");
    CHECK_EQ(all(o.tracks[1]), "T||https://example.com/x|https://example.com/x|||--:--");
    found.entries = {{"V", "U", "https://www.youtube.com/watch?v=-bC_dE3fGh4", "-bC_dE3fGh4", "", 60}};
    o = outcomeOf(found);
    CHECK_EQ(all(o.tracks.at(0)), "V|U|https://www.youtube.com/watch?v=-bC_dE3fGh4|youtube://-bC_dE3fGh4|-bC_dE3fGh4||1:00");
}

TEST(ytDlpErrors) {
    YtDlpSearchResult found;
    found.success = false;
    found.error = JLCloudError::RateLimited;
    found.errorMessage = "ERROR: HTTP Error 429";
    const SearchOutcome o = outcomeOf(found);
    CHECK(o.tracks.empty() && !o.networkDown);
    CHECK_EQ(static_cast<uint32_t>(o.error), 24);
    CHECK_EQ(o.message, "ERROR: HTTP Error 429");
    found.errorMessage = "";
    CHECK_EQ(outcomeOf(found).message, "Search failed");
    found.errorMessage = "\xff";                                   // no text
    CHECK_EQ(outcomeOf(found).message, "");
}

TEST(mixcloudEntries) {
    MixcloudSearchResult mixes;
    mixes.success = true;
    mixes.tracks = {{"Mix", "mix-one", "dj-one", "DJ One", "https://img.example/m.jpg", 3723}, {"Other", "o", "dj-one", "", "", 0}};
    const SearchOutcome o = outcomeOf(mixes);
    CHECK(o.error == JLCloudError::None && o.tracks.size() == 2);
    CHECK_EQ(all(o.tracks[0]), "Mix|DJ One|https://www.mixcloud.com/dj-one/mix-one/|mixcloud://dj-one/mix-one|dj-one/mix-one|https://img.example/m.jpg|1:02:03");
    CHECK_EQ(all(o.tracks[1]), "Other||https://www.mixcloud.com/dj-one/o/|mixcloud://dj-one/o|dj-one/o||--:--");
}

TEST(mixcloudErrors) {
    MixcloudSearchResult mixes;
    mixes.error = JLCloudError::NetworkError;
    mixes.networkDown = true;
    const SearchOutcome o = outcomeOf(mixes);
    CHECK_EQ(static_cast<uint32_t>(o.error), 20);
    CHECK_EQ(o.message, "Mixcloud search failed");
    CHECK(o.networkDown && o.tracks.empty());
    mixes.errorMessage = "HTTP error: 500";
    CHECK_EQ(outcomeOf(mixes).message, "HTTP error: 500");
}

TEST(seeding) {
    const auto executor = std::make_shared<ManualExecutor>();
    const std::shared_ptr<Clock> clock(&executor->clock(), [executor](Clock*) {});
    const auto files = std::make_shared<MemoryFiles>(nullptr, path::Style::Posix);
    const auto http = std::make_shared<FakeHttp>();
    const auto log = std::make_shared<Lines>();
    MetadataCache metadata(files, executor, clock, log, "/cache", path::Style::Posix);
    const auto thumbnails = std::make_shared<ThumbnailCache>(files, http, executor, clock, log, "/pictures", path::Style::Posix);
    metadata.initialize();
    thumbnails->initialize();
    const auto track = [](std::string title, std::string webURL, std::string thumbnail) {
        CloudTrack t;
        t.title = std::move(title);
        t.artist = "A";
        t.webURL = std::move(webURL);
        t.internalURL = trackAddressFor(t.webURL);
        t.duration = 60;
        t.thumbnailURL = std::move(thumbnail);
        return t;
    };

    CloudTrack one = track("One", "https://soundcloud.com/dj-one/a", "https://img.example/1.jpg");
    seedMetadata(metadata, *thumbnails, one, false);
    auto held = metadata.get("soundcloud://dj-one/a");
    CHECK(held.has_value() && held->title == "One" && held->artist == "A" && held->duration == 60);
    CHECK(held->webURL == "https://soundcloud.com/dj-one/a" && held->thumbnailURL == "https://img.example/1.jpg" && held->service == CloudService::SoundCloud);
    for (const bool thumbnail : {false, true}) {                   // what is there stays
        one.title = "Changed";
        seedMetadata(metadata, *thumbnails, one, thumbnail);
        CHECK_EQ(metadata.get("soundcloud://dj-one/a")->title, "One");
    }
    executor->runAll();
    CHECK(http->requests().empty());                               // and brings no picture
    seedMetadata(metadata, *thumbnails, track("Two", "https://soundcloud.com/dj-one/b", ""), true);
    CHECK_EQ(metadata.get("soundcloud://dj-one/b")->title, "Two");
    seedMetadata(metadata, *thumbnails, track("No address", "", ""), true);
    seedMetadata(metadata, *thumbnails, CloudTrack(), true);
    CHECK_EQ(metadata.size(), 2);
    executor->runAll();
    CHECK(http->requests().empty());
    seedMetadata(metadata, *thumbnails, track("Three", "https://soundcloud.com/dj-one/c", "https://img.example/3.jpg"), true);
    executor->runAll();
    CHECK(http->requests().size() == 1 && http->requests()[0].url == "https://img.example/3.jpg");
    metadata.shutdown();
    thumbnails->shutdown();
}
