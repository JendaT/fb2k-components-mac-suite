#pragma once

#include "cloud_streamer/CloudErrors.h"
#include "cloud_streamer/URLUtils.h"
#include "common/DateTime.h"
#include "common/Log.h"
#include <atomic>
#include <map>
#include <mutex>

JL_COMPONENT_BEGIN(cloud_streamer)

// Cached stream URL entry
struct StreamCacheEntry {
    std::string streamURL;
    MonoTime expiresAt{};      // of Clock::continuous
    CloudService service = CloudService::Unknown;
    double availableAt = 0.0;  // Unix time, see TrackInfo::streamAvailableAt

    bool isExpired(MonoTime now) const { return now >= expiresAt; }

    // Time remaining in seconds
    int64_t timeRemaining(MonoTime now) const {
        return isExpired(now) ? 0 : std::chrono::duration_cast<std::chrono::seconds>(expiresAt - now).count();
    }
};

// Thread-safe in-memory cache for resolved stream URLs
class StreamCache {
public:
    StreamCache(std::shared_ptr<Clock> clock, std::shared_ptr<Log> log);
    ~StreamCache();
    StreamCache(const StreamCache&) = delete;
    StreamCache& operator=(const StreamCache&) = delete;

    // TTL values in seconds
    static constexpr int kMixcloudTTL = 4 * 60 * 60;      // 4 hours
    static constexpr int kSoundCloudTTL = 2 * 60 * 60;    // 2 hours
    static constexpr int kDefaultTTL = 1 * 60 * 60;       // 1 hour fallback

    // Get cached stream URL for internal URL (e.g., "mixcloud://user/track")
    // Returns nullopt if not cached or expired
    std::optional<StreamCacheEntry> get(const std::string& internalURL);

    // Store stream URL with automatic TTL based on service; a YouTube link
    // brings its own expiry
    void set(const std::string& internalURL,
             const std::string& streamURL,
             CloudService service,
             double availableAt = 0.0);

    // Store with custom TTL (seconds)
    void setWithTTL(const std::string& internalURL,
                    const std::string& streamURL,
                    CloudService service,
                    int ttlSeconds,
                    double availableAt = 0.0);

    // Remove specific entry
    void remove(const std::string& internalURL);

    // Clear all entries
    void clear();

    // Invalidate expired entries (called periodically)
    void purgeExpired();

    // Statistics
    size_t size();
    size_t expiredCount();

    // Shutdown - must be called before app exit
    void shutdown();

private:
    Millis now() const;  // expiry counts in whole milliseconds

    const std::shared_ptr<Clock> m_clock;
    const std::shared_ptr<Log> m_log;
    std::mutex m_mutex;
    std::map<std::string, StreamCacheEntry> m_cache;
    std::atomic<bool> m_shutdown{false};
};

JL_COMPONENT_END
