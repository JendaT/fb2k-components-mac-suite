#include "CacheTestSupport.h"
#include "cloud_streamer/CloudConfig.h"

using namespace jl;
using namespace jl::cloud_streamer;

namespace {
struct World {
    std::shared_ptr<SettingsStore> store = makeMemorySettings();
    std::shared_ptr<MemoryFiles> files = std::make_shared<MemoryFiles>(nullptr, path::Style::Posix);
    std::shared_ptr<CloudConfig> config = std::make_shared<CloudConfig>(store, files, macYtDlpPlaces({}));
};
}

TEST(defaults) {
    World w;
    CHECK_EQ(static_cast<int>(w.config->getMixcloudFormat()), 0);
    CHECK_EQ(static_cast<int>(w.config->getSoundCloudFormat()), 0);
    CHECK(w.config->isCacheEnabled());
    CHECK(!w.config->isDebugLoggingEnabled());
    CHECK_EQ(w.config->getStreamCacheTTL(true), 14400);
    CHECK_EQ(w.config->getStreamCacheTTL(false), 7200);
    CHECK_EQ(w.config->getYtDlpPath(), "");
}

TEST(keys) {
    World w;
    w.config->setYtDlpPath("/x");
    w.config->setMixcloudFormat(MixcloudFormat::HLS);
    w.config->setSoundCloudFormat(SoundCloudFormat::HTTP_MP3);
    w.config->setCacheEnabled(false);
    w.config->setDebugLoggingEnabled(true);
    w.config->setStreamCacheTTL(true, 5);
    w.config->setStreamCacheTTL(false, 6);
    CHECK_EQ(w.store->keys("foo_jl_cloud_streamer.").size(), 7);
    CHECK_EQ(w.store->getString("foo_jl_cloud_streamer.ytdlp_path", ""), "/x");
    const std::pair<const char*, int> numbers[] = {
        {"foo_jl_cloud_streamer.mixcloud_format", 1}, {"foo_jl_cloud_streamer.soundcloud_format", 1},
        {"foo_jl_cloud_streamer.cache_stream_urls", 0}, {"foo_jl_cloud_streamer.debug_logging", 1},
        {"foo_jl_cloud_streamer.stream_cache_ttl_mixcloud", 5}, {"foo_jl_cloud_streamer.stream_cache_ttl_soundcloud", 6}};
    for (const auto& [key, value] : numbers) CHECK_EQ(w.store->getInt(key, -1), value);
    CHECK_EQ(w.config->getYtDlpPath(), "/x");
    CHECK(w.config->getMixcloudFormat() == MixcloudFormat::HLS && w.config->getSoundCloudFormat() == SoundCloudFormat::HTTP_MP3);
    CHECK(!w.config->isCacheEnabled() && w.config->isDebugLoggingEnabled());
    CHECK(w.config->getStreamCacheTTL(true) == 5 && w.config->getStreamCacheTTL(false) == 6);
}

TEST(browserKeys) {
    CHECK_EQ(std::string(kBrowserSite), "foo_jl_cloud_streamer.browser_site");
    CHECK_EQ(std::string(kBrowserLastSearch), "foo_jl_cloud_streamer.browser_last_search");
}

TEST(detection) {
    World w;
    w.files->addFile("/usr/local/bin/yt-dlp", "x");
    CHECK_EQ(w.config->detectYtDlpPath(), "");                     // not executable
    w.files->setExecutable("/usr/local/bin/yt-dlp");
    CHECK_EQ(w.config->detectYtDlpPath(), "/usr/local/bin/yt-dlp");
    CHECK(w.store->keys("foo_jl_cloud_streamer.").empty());
    w.files->addFile("/opt/homebrew/bin/yt-dlp", "x");
    w.files->setExecutable("/opt/homebrew/bin/yt-dlp");
    CHECK_EQ(w.config->getYtDlpPath(), "/opt/homebrew/bin/yt-dlp");
    // What was found is stored at once, and stays although it goes.
    CHECK_EQ(w.store->getString("foo_jl_cloud_streamer.ytdlp_path", ""), "/opt/homebrew/bin/yt-dlp");
    CHECK(w.files->remove("/opt/homebrew/bin/yt-dlp"));
    CHECK_EQ(w.config->getYtDlpPath(), "/opt/homebrew/bin/yt-dlp");
}

TEST(debugLines) {
    World w;
    const auto lines = std::make_shared<Lines>();
    DebugLog log(w.config, lines);
    log.line("unseen");
    w.config->setDebugLoggingEnabled(true);
    log.line("one");
    log.line("two");
    CHECK(lines->all == std::vector<std::string>{"one", "two"});
}

TEST(searchPath) {
    const auto at = [](const std::string& inherited, const std::string& program = "/bin/sh") {
        return searchPathFor(macYtDlpPlaces([inherited] { return inherited; }), program);
    };
    CHECK_EQ(at("/usr/bin:/bin"), "/usr/bin:/bin:/opt/homebrew/bin:/usr/local/bin:/opt/local/bin");
    CHECK_EQ(at(""), "/usr/bin:/bin:/usr/sbin:/sbin:/opt/homebrew/bin:/usr/local/bin:/opt/local/bin");
    CHECK_EQ(at("/opt/homebrew/bin:/usr/bin:/usr/bin", "/usr/local/bin/yt-dlp"), "/opt/homebrew/bin:/usr/bin:/usr/local/bin:/opt/local/bin");
    CHECK_EQ(at(":/bin:"), ":/bin:/opt/homebrew/bin:/usr/local/bin:/opt/local/bin");
    YtDlpPlaces windows;
    windows.separator = ';';
    windows.style = path::Style::Windows;
    windows.toolFolders = {"C:\\Tools"};
    windows.inheritedPath = [] { return "C:\\Windows;D:\\x"; };
    CHECK_EQ(searchPathFor(windows, "E:\\apps\\yt-dlp.exe"), "C:\\Windows;D:\\x;E:\\apps;C:\\Tools");
}
