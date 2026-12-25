#include "cloud_streamer/CloudPreferences.h"
#include "FakeCloud.h"

using namespace jl;
using namespace jl::cloud_streamer;

namespace {
using Kind = CloudPreferences::PathStatus::Kind;
struct Page {
    FakeCloud world;
    std::vector<CloudPreferences::PathStatus> told;
    std::unique_ptr<CloudPreferences> page = std::make_unique<CloudPreferences>(world.cloud, [this](const auto& status) { told.push_back(status); });
    std::int64_t stored(const char* key) { return world.settings->getInt(key, -7); }
    SettingRow row(const std::string& id) {
        for (auto& placed : CloudPreferences::rows()) if (placed.row.id == id) return placed.row;
        CHECK(false);
        return {};
    }
};
}

TEST(rows) {
    std::string all;
    double height = 0;
    for (const auto& [row, h] : CloudPreferences::rows()) {
        all += row.id + "=" + row.label;
        for (const auto& [number, title] : row.choices) all += "|" + std::to_string(number) + " " + title;
        all += row.key.empty() ? "\n" : " (" + row.key + ")\n";
        height += h;
    }
    CHECK_EQ(all, R"(=yt-dlp Configuration
path=Path: (foo_jl_cloud_streamer.ytdlp_path)
pathStatus=
=Audio Format Preferences
mixcloud=Mixcloud:|0 Best Quality|1 128 kbps AAC|2 64 kbps AAC (foo_jl_cloud_streamer.mixcloud_format)
soundcloud=SoundCloud:|0 Best Quality|1 256 kbps MP3|2 128 kbps MP3 (foo_jl_cloud_streamer.soundcloud_format)
=Cache
streams=
metadata=
thumbnails=
clear=Clear All Caches
=Troubleshooting
debug=Enable debug logging (foo_jl_cloud_streamer.debug_logging)
debugNote=Debug messages appear in View > Console
)");
    CHECK_EQ(height, 412);
}

// A page that draws the rows by themselves stores what this one does.
TEST(rowsStoreTheSame) {
    Page p;
    CHECK(changeSetting(p.row(kMixcloudRow), *p.world.settings, 2));
    CHECK(changeSetting(p.row(kSoundCloudRow), *p.world.settings, 1));
    CHECK(changeSetting(p.row(kDebugRow), *p.world.settings, 1));
    CHECK(p.page->load() == (CloudPreferences::Values{FakeCloud::kProgram, 2, 1, true}));
}

TEST(loadAndSave) {
    Page p;
    CHECK(p.page->load() == (CloudPreferences::Values{FakeCloud::kProgram, 0, 0, false}));
    p.page->save({"/half/typ", 2, -1, true});
    CHECK_EQ(p.world.settings->getString("foo_jl_cloud_streamer.ytdlp_path", ""), "/half/typ");
    CHECK_EQ(p.stored("foo_jl_cloud_streamer.mixcloud_format"), 2);
    CHECK_EQ(p.stored("foo_jl_cloud_streamer.soundcloud_format"), -1);
    CHECK_EQ(p.stored("foo_jl_cloud_streamer.debug_logging"), 1);
    CHECK(p.page->load() == (CloudPreferences::Values{"/half/typ", 2, -1, true}));
    p.page->save({});
    CHECK_EQ(p.page->load().path, FakeCloud::kProgram);            // found again
}

TEST(numbersAndTexts) {
    CHECK_EQ(CloudPreferences::kGap, 8);
    CHECK_EQ(std::string(CloudPreferences::kBrowse), "Browse...");
    CHECK_EQ(std::string(CloudPreferences::kBrowseMessage), "Select yt-dlp executable");
}

TEST(places) {
    Page p;
    CHECK_EQ(p.page->examplePath(), "/opt/homebrew/bin/yt-dlp");
    CHECK_EQ(p.page->browseFolder(), "/opt/homebrew/bin");
    CloudPlatform none;                                            // a system without a usual place
    none.clock = p.world.clock;
    none.executor = p.world.executor;
    none.files = p.world.files;
    none.settings = p.world.settings;
    none.console = p.world.console;
    none.makeHttp = [&](const HttpClientOptions&) { return p.world.http; };
    none.metadataFolder = FakeCloud::kMetadata;
    none.thumbnailFolder = FakeCloud::kPictures;
    CloudStreamer& cloud = *new CloudStreamer(std::move(none));
    CloudPreferences page(cloud, [](const auto&) {});
    CHECK_EQ(page.examplePath(), "");
    CHECK_EQ(page.browseFolder(), "");
}

TEST(pathCheck) {
    Page p;
    p.page->check(FakeCloud::kProgram);
    CHECK(p.told.size() == 1 && p.told[0].kind == Kind::Checking && p.told[0].text == "Validating...");
    CHECK(p.world.ytDlp.specs.empty());                            // yt-dlp may take seconds, so not here
    p.world.executor->runWorkers();
    CHECK_EQ(p.told.size(), 1);                                    // told on the main thread
    p.world.executor->runMain();
    CHECK(p.told.size() == 2 && p.told[1].kind == Kind::Valid && p.told[1].text == "Valid yt-dlp installation");
    p.world.ytDlp.version = "2.0\n";
    p.page->check(FakeCloud::kProgram);
    p.world.executor->runAll();
    CHECK(p.told.back().kind == Kind::Invalid && p.told.back().text == "Invalid or not executable");
    p.told.clear();
    p.page->check("");
    CHECK(p.told.size() == 1 && p.told[0].kind == Kind::Missing && p.told[0].text == "No path specified - auto-detection failed");
}

TEST(earlierCheckAnswersLast) {
    Page p;
    p.page->check(FakeCloud::kProgram);
    p.page->check("");
    p.world.executor->runAll();
    CHECK(p.told.back().kind == Kind::Valid);                      // of the path that is no longer in the field
}

TEST(closedDuringTheCheck) {
    Page p;
    p.page->check(FakeCloud::kProgram);
    p.page = nullptr;
    p.world.executor->runAll();
    CHECK_EQ(p.told.size(), 1);
}

TEST(caches) {
    Page p;
    CloudPreferences::CacheTexts texts = p.page->cacheTexts();
    CHECK_EQ(texts.streams + "; " + texts.metadata + "; " + texts.thumbnails, "Stream URLs: 0 entries; Metadata: 0 entries; Thumbnails: 0 entries, 0.0 MB");
    p.world.cloud.streams->set("soundcloud://a/b", "https://cdn.example/a", CloudService::SoundCloud);
    p.world.cloud.metadata->set("soundcloud://a/b", TrackInfo());
    p.world.cloud.metadata->set("soundcloud://a/c", TrackInfo());
    const auto picture = path::join(FakeCloud::kPictures, ThumbnailCache::fileNameFor("https://img.example/a.png"));
    p.world.files->addFile(picture, std::string(262144, 'x'));     // 0.25 MB, which the Mac rounds down
    texts = p.page->cacheTexts();
    CHECK_EQ(texts.streams + "; " + texts.metadata + "; " + texts.thumbnails, "Stream URLs: 1 entries; Metadata: 2 entries; Thumbnails: 1 entries, 0.2 MB");
    p.page->clearCaches();
    p.world.executor->runAll();
    texts = p.page->cacheTexts();
    CHECK_EQ(texts.streams + "; " + texts.metadata + "; " + texts.thumbnails, "Stream URLs: 0 entries; Metadata: 0 entries; Thumbnails: 0 entries, 0.0 MB");
    CHECK(!p.world.files->exists(picture));
    const Prompt said = CloudPreferences::cachesCleared();
    CHECK(said.title == "Caches Cleared" && said.buttons == std::vector<std::string>{"OK"} && !said.warning);
    CHECK_EQ(said.message, "All cached stream URLs, metadata, and thumbnails have been removed.");
}
