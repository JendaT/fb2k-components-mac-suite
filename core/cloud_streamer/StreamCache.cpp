#include "cloud_streamer/StreamCache.h"
#include "cloud_streamer/TextRules.h"
#include "cloud_streamer/YouTubeLink.h"
#include <algorithm>

JL_COMPONENT_BEGIN(cloud_streamer)

namespace {

int ttlOf(CloudService service) {
    switch (service) {
        case CloudService::Mixcloud:
            return StreamCache::kMixcloudTTL;
        case CloudService::SoundCloud:
            return StreamCache::kSoundCloudTTL;
        default:
            return StreamCache::kDefaultTTL;
    }
}

} // anonymous namespace

StreamCache::StreamCache(std::shared_ptr<Clock> clock, std::shared_ptr<Log> log)
    : m_clock(std::move(clock)), m_log(std::move(log)) {
    m_log->line("StreamCache initialized");
}

StreamCache::~StreamCache() {
    shutdown();
}

void StreamCache::shutdown() {
    if (m_shutdown.exchange(true)) return;
    {
        std::lock_guard<std::mutex> lock(m_mutex);
        m_cache.clear();
    }
    m_log->line("StreamCache shutdown complete");
}

Millis StreamCache::now() const {
    return std::chrono::duration_cast<Millis>(m_clock->continuous());
}

std::optional<StreamCacheEntry> StreamCache::get(const std::string& internalURL) {
    if (m_shutdown || internalURL.empty()) return std::nullopt;
    const auto key = textOf(internalURL);
    if (!key) return std::nullopt;

    std::optional<StreamCacheEntry> result;
    {
        std::lock_guard<std::mutex> lock(m_mutex);
        const auto found = m_cache.find(*key);
        if (found == m_cache.end()) return std::nullopt;
        if (found->second.isExpired(now())) {
            m_cache.erase(found);
            return std::nullopt;
        }
        result = found->second;
    }
    m_log->line("StreamCache hit: " + internalURL);
    return result;
}

void StreamCache::set(const std::string& internalURL,
                      const std::string& streamURL,
                      CloudService service,
                      double availableAt) {
    const auto unixTime = std::chrono::floor<std::chrono::seconds>(m_clock->wall()).time_since_epoch().count();
    const int ttl = service == CloudService::YouTube ? youTubeLinkTTL(streamURL, unixTime) : ttlOf(service);
    setWithTTL(internalURL, streamURL, service, ttl, availableAt);
}

void StreamCache::setWithTTL(const std::string& internalURL,
                             const std::string& streamURL,
                             CloudService service,
                             int ttlSeconds,
                             double availableAt) {
    if (m_shutdown || internalURL.empty() || streamURL.empty()) return;
    const auto key = textOf(internalURL);
    const auto link = textOf(streamURL);
    if (!key || !link) return;
    {
        std::lock_guard<std::mutex> lock(m_mutex);
        m_cache[*key] = {*link, now() + std::chrono::seconds(ttlSeconds), service, availableAt};
    }
    m_log->line("StreamCache set: " + internalURL + " (TTL: " + std::to_string(ttlSeconds) + "s)");
}

void StreamCache::remove(const std::string& internalURL) {
    if (m_shutdown || internalURL.empty()) return;
    if (const auto key = textOf(internalURL)) {
        std::lock_guard<std::mutex> lock(m_mutex);
        m_cache.erase(*key);
    }
    m_log->line("StreamCache remove: " + internalURL);
}

void StreamCache::clear() {
    if (m_shutdown) return;
    {
        std::lock_guard<std::mutex> lock(m_mutex);
        m_cache.clear();
    }
    m_log->line("StreamCache cleared");
}

void StreamCache::purgeExpired() {
    if (m_shutdown) return;
    size_t purged = 0;
    {
        std::lock_guard<std::mutex> lock(m_mutex);
        purged = std::erase_if(m_cache, [at = now()](const auto& entry) { return entry.second.isExpired(at); });
    }
    if (purged > 0) m_log->line("StreamCache purged " + std::to_string(purged) + " expired entries");
}

size_t StreamCache::size() {
    if (m_shutdown) return 0;
    std::lock_guard<std::mutex> lock(m_mutex);
    return m_cache.size();
}

size_t StreamCache::expiredCount() {
    if (m_shutdown) return 0;
    std::lock_guard<std::mutex> lock(m_mutex);
    return static_cast<size_t>(std::count_if(m_cache.begin(), m_cache.end(),
                                             [at = now()](const auto& entry) { return entry.second.isExpired(at); }));
}

JL_COMPONENT_END
