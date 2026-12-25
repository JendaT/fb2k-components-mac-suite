#import <Foundation/Foundation.h>
#include "common/tests/Check.h"
#include "../src/Core/CloudConfig.h"
#include <unistd.h>

using namespace cloud_streamer;

static auto& ints() { return fb2k::configStore::get()->ints; }
static auto& strings() { return fb2k::configStore::get()->strings; }
static std::string installed() {
    for (const char* path : {"/opt/homebrew/bin/yt-dlp", "/usr/local/bin/yt-dlp"}) if (access(path, X_OK) == 0) return path;
    return "";
}

TEST(defaults) {
    CHECK_EQ((int)CloudConfig::getMixcloudFormat(), 0);
    CHECK_EQ((int)CloudConfig::getSoundCloudFormat(), 0);
    CHECK(CloudConfig::isCacheEnabled());
    CHECK(!CloudConfig::isDebugLoggingEnabled());
    CHECK_EQ(CloudConfig::getStreamCacheTTL(true), 14400);
    CHECK_EQ(CloudConfig::getStreamCacheTTL(false), 7200);
}

TEST(keys) {
    CloudConfig::setYtDlpPath("/x");
    CloudConfig::setMixcloudFormat(MixcloudFormat::HLS);
    CloudConfig::setSoundCloudFormat(SoundCloudFormat::HTTP_MP3);
    CloudConfig::setCacheEnabled(false);
    CloudConfig::setDebugLoggingEnabled(true);
    CloudConfig::setStreamCacheTTL(true, 5);
    CloudConfig::setStreamCacheTTL(false, 6);
    CHECK((strings() == std::map<std::string, std::string>{{"foo_jl_cloud_streamer.ytdlp_path", "/x"}}));
    CHECK((ints() == std::map<std::string, int64_t>{{"foo_jl_cloud_streamer.mixcloud_format", 1}, {"foo_jl_cloud_streamer.soundcloud_format", 1},
        {"foo_jl_cloud_streamer.cache_stream_urls", 0}, {"foo_jl_cloud_streamer.debug_logging", 1},
        {"foo_jl_cloud_streamer.stream_cache_ttl_mixcloud", 5}, {"foo_jl_cloud_streamer.stream_cache_ttl_soundcloud", 6}}));
    CHECK_EQ(CloudConfig::getYtDlpPath(), "/x");
    CHECK(CloudConfig::getMixcloudFormat() == MixcloudFormat::HLS && CloudConfig::getSoundCloudFormat() == SoundCloudFormat::HTTP_MP3);
    CHECK(!CloudConfig::isCacheEnabled() && CloudConfig::isDebugLoggingEnabled());
    CHECK(CloudConfig::getStreamCacheTTL(true) == 5 && CloudConfig::getStreamCacheTTL(false) == 6);
}

TEST(detection) {
    strings().clear();
    CHECK_EQ(CloudConfig::detectYtDlpPath(), installed());
    CHECK_EQ(CloudConfig::getYtDlpPath(), installed());
    // What was found is stored at once.
    CHECK_EQ(strings().count("foo_jl_cloud_streamer.ytdlp_path"), installed().empty() ? 0 : 1);
}

TEST(debugLines) {
    ints().clear();
    logDebug("unseen");
    CloudConfig::setDebugLoggingEnabled(true);
    logDebug("one");
    logDebug(std::string("two"));
    CHECK(console::lines == std::vector<std::string>{"[Cloud Streamer] one", "[Cloud Streamer] two"});
}
