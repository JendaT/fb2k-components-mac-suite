//
//  CloudConfig.h
//  cloud_streamer
//
//  The component's settings. Any thread.
//

#pragma once

#include "cloud_streamer/YtDlpPlaces.h"
#include "common/Files.h"
#include "common/Log.h"
#include "common/Settings.h"

JL_COMPONENT_BEGIN(cloud_streamer)

// Stored keys. Never change one.
inline constexpr const char* kYtDlpPath = "foo_jl_cloud_streamer.ytdlp_path";
inline constexpr const char* kMixcloudFormat = "foo_jl_cloud_streamer.mixcloud_format";
inline constexpr const char* kSoundCloudFormat = "foo_jl_cloud_streamer.soundcloud_format";
inline constexpr const char* kCacheStreamUrls = "foo_jl_cloud_streamer.cache_stream_urls";
inline constexpr const char* kDebugLogging = "foo_jl_cloud_streamer.debug_logging";
inline constexpr const char* kStreamCacheTTLMixcloud = "foo_jl_cloud_streamer.stream_cache_ttl_mixcloud";
inline constexpr const char* kStreamCacheTTLSoundCloud = "foo_jl_cloud_streamer.stream_cache_ttl_soundcloud";
// The Mac has these two in NSUserDefaults instead, as CloudBrowserSelectedService
// and CloudBrowserLastSearch.
inline constexpr const char* kBrowserSite = "foo_jl_cloud_streamer.browser_site";                // a SearchSite
inline constexpr const char* kBrowserLastSearch = "foo_jl_cloud_streamer.browser_last_search";

// Format options
enum class MixcloudFormat {
    Default = 0,    // HTTP (64kbps AAC - service maximum)
    HLS = 1         // HLS (if supported)
};

enum class SoundCloudFormat {
    HLS_AAC = 0,    // HLS 160kbps AAC (best quality without auth)
    HTTP_MP3 = 1    // HTTP 128kbps MP3 (fallback)
};

// Default TTL values in seconds
inline constexpr int kDefaultStreamCacheTTLMixcloud = 4 * 60 * 60;     // 4 hours
inline constexpr int kDefaultStreamCacheTTLSoundCloud = 2 * 60 * 60;   // 2 hours

class CloudConfig {
public:
    CloudConfig(std::shared_ptr<SettingsStore> store, std::shared_ptr<Files> files, YtDlpPlaces places)
        : m_store(std::move(store)), m_files(std::move(files)), m_places(std::move(places)) {}

    // "" if there is none. One that is found now is stored.
    std::string getYtDlpPath();
    void setYtDlpPath(const std::string& path) { m_store->setString(kYtDlpPath, path); }
    // Looks for yt-dlp in the standard places
    std::string detectYtDlpPath();

    MixcloudFormat getMixcloudFormat() { return static_cast<MixcloudFormat>(getInt(kMixcloudFormat, 0)); }
    void setMixcloudFormat(MixcloudFormat format) { m_store->setInt(kMixcloudFormat, static_cast<int>(format)); }

    SoundCloudFormat getSoundCloudFormat() { return static_cast<SoundCloudFormat>(getInt(kSoundCloudFormat, 0)); }
    void setSoundCloudFormat(SoundCloudFormat format) { m_store->setInt(kSoundCloudFormat, static_cast<int>(format)); }

    bool isCacheEnabled() { return m_store->getBool(kCacheStreamUrls, true); }
    void setCacheEnabled(bool enabled) { m_store->setBool(kCacheStreamUrls, enabled); }

    bool isDebugLoggingEnabled() { return m_store->getBool(kDebugLogging, false); }
    void setDebugLoggingEnabled(bool enabled) { m_store->setBool(kDebugLogging, enabled); }

    // In seconds
    int getStreamCacheTTL(bool isMixcloud) {
        return isMixcloud ? getInt(kStreamCacheTTLMixcloud, kDefaultStreamCacheTTLMixcloud)
                          : getInt(kStreamCacheTTLSoundCloud, kDefaultStreamCacheTTLSoundCloud);
    }
    void setStreamCacheTTL(bool isMixcloud, int seconds) {
        m_store->setInt(isMixcloud ? kStreamCacheTTLMixcloud : kStreamCacheTTLSoundCloud, seconds);
    }

private:
    int getInt(const char* key, int fallback) { return static_cast<int>(m_store->getInt(key, fallback)); }

    const std::shared_ptr<SettingsStore> m_store;
    const std::shared_ptr<Files> m_files;
    const YtDlpPlaces m_places;
};

// Lines for the console that are written only while debug logging is on
class DebugLog final : public Log {
public:
    DebugLog(std::shared_ptr<CloudConfig> config, std::shared_ptr<Log> console)
        : m_config(std::move(config)), m_console(std::move(console)) {}
    void line(std::string_view text) override {
        if (m_config->isDebugLoggingEnabled()) m_console->line(text);
    }

private:
    const std::shared_ptr<CloudConfig> m_config;
    const std::shared_ptr<Log> m_console;
};

JL_COMPONENT_END
