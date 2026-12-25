//
//  WaveformService.cpp
//  foo_wave_seekbar_mac
//
//  Coordination service for waveform scanning and caching
//

#include "WaveformService.h"
#include "WaveformConfig.h"
#include "ConfigHelper.h"
#include <algorithm>
#include <atomic>
#include <dispatch/dispatch.h>

using waveseek::gpu::TrackFeatures;

namespace {

std::atomic<bool> g_featuresWanted{false};

bool sameTrack(const metadb_handle_ptr& a, const metadb_handle_ptr& b) {
    return a.is_valid() && b.is_valid() && a->get_location() == b->get_location();
}

} // namespace

// Construct-on-first-use singleton to avoid static initialization order issues.
// Never destroyed: scans and cache writes may still use it while the app exits.
WaveformService& getWaveformService() {
    static WaveformService& g_service = *new WaveformService;
    return g_service;
}

WaveformService::WaveformService()
    : m_scanner(getWaveformScanner())
    , m_cache(getWaveformCache())
{
}

WaveformService::~WaveformService() {
    shutdown();
}

void WaveformService::initialize() {
    if (m_initialized) return;

    // Initialize cache
    if (!m_cache.initialize()) {
        console::error("[WaveSeek] Failed to initialize waveform cache");
    }

    // Prune old entries on startup, in the background
    pruneCache();

    m_initialized = true;
    m_shutDown = false;
}

void WaveformService::shutdown() {
    m_shutDown = true;
    // No handle may outlive on_quit
    m_lastFeaturesTrack.release();
    m_lastFeatures.reset();
    if (!m_initialized) return;

    // Cancel any pending scans
    cancelAllRequests();

    // Close cache
    m_cache.close();

    m_initialized = false;
}

void WaveformService::requestWaveform(const metadb_handle_ptr& track, WaveformReadyCallback callback) {
    if (m_shutDown) return;
    if (!track.is_valid()) {
        if (callback) {
            callback(track, WaveformData());
        }
        return;
    }
    // Check cache first
    auto cached = m_cache.getWaveform(track);
    if (cached) {
        if (callback) {
            callback(track, *cached);
        }
        notifyListeners(track, &(*cached));
        return;
    }

    // Update pending track (serialized with scan completion check)
    {
        std::lock_guard<std::mutex> lock(m_pendingMutex);

        // Double-check cache under lock to prevent race with concurrent store
        auto rechecked = m_cache.getWaveform(track);
        if (rechecked) {
            if (callback) {
                callback(track, *rechecked);
            }
            notifyListeners(track, &(*rechecked));
            return;
        }

        // A second seekbar, a layout change or the watchdog asking again must
        // not restart a long scan from the beginning
        if (!callback && isScanningLocked(track)) {
            return;
        }

        m_pendingTrack = track;
    }

    // Scan asynchronously; with the zoom_detail option the same pass gathers the detail
    // and, with a GPU design active, its features
    const bool withFeatures = featuresWanted();
    yieldFeaturesScan(track);
    m_scanner.scanAsync(track, { true, detailEnabled(), withFeatures }, [this, track, callback, withFeatures](
                            std::optional<WaveformData> result, std::shared_ptr<const WaveformDetail> detail,
                            std::shared_ptr<const TrackFeatures> features, const char* error) {
        if (m_shutDown) return;
        // Clear the pending slot if this result is the one it was waiting for.
        // The result is delivered either way: listeners filter by track themselves,
        // and dropping it here used to strand the UI in its "analyzing" state
        // forever when the pending track was replaced mid-scan (layout reload).
        {
            std::lock_guard<std::mutex> lock(m_pendingMutex);
            if (m_pendingTrack.is_valid() && m_pendingTrack->get_location() == track->get_location()) {
                m_pendingTrack.release();
            }
        }

        if (result) {
            // Store in cache; later, in the background, when it is busy
            std::shared_ptr<const WaveformData> unsaved;
            if (!m_cache.storeWaveform(track, *result)) {
                unsaved = std::make_shared<const WaveformData>(*result);
            }

            // The detail and features first, so a listener that asks for them
            // on the waveform already holds them instead of starting a rescan
            if (detail) notifyDetail(track, detail);
            scanEnded(track, withFeatures, features);
            storeInBackground(track, unsaved, detail, features);

            // Invoke callback
            if (callback) {
                callback(track, *result);
            }

            // Notify listeners
            notifyListeners(track, &(*result));
        } else {
            if (error) {
                pfc::string_formatter msg;
                msg << "[WaveSeek] " << error;
                console::warning(msg.c_str());
            }
            scanEnded(track, withFeatures, nullptr);

            // Notify with null waveform
            if (callback) {
                callback(track, WaveformData());
            }
            notifyListeners(track, nullptr);
        }
    });
}

bool WaveformService::detailEnabled() {
    using namespace waveform_config;
    return getConfigBool(kKeyZoomEnabled, kDefaultZoomEnabled) && getConfigBool(kKeyZoomDetail, kDefaultZoomDetail);
}

void WaveformService::requestDetail(const metadb_handle_ptr& track) {
    if (!track.is_valid() || !detailEnabled()) return;

    // The blob is up to a few MB: load it off the main thread
    metadb_handle_ptr handle = track;
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
        std::optional<WaveformDetail> cached = m_cache.getDetail(handle);
        std::shared_ptr<const WaveformDetail> detail =
            cached ? std::make_shared<const WaveformDetail>(std::move(*cached)) : nullptr;
        dispatch_async(dispatch_get_main_queue(), ^{
            if (m_shutDown) return;
            if (detail) {
                notifyDetail(handle, detail);
                return;
            }

            // Rescan only while nothing else is scanning: a track that
            // starts playing takes over (its request cancels this scan)
            {
                std::lock_guard<std::mutex> lock(m_pendingMutex);
                if (m_scanner.isScanning() || m_pendingTrack.is_valid()) return;
                m_pendingTrack = handle;
            }
            // Features still missing for the track come from this scan too
            const bool withFeatures = featuresWanted() && sameTrack(m_featuresTrack, handle);
            if (withFeatures) yieldFeaturesScan(handle);
            m_scanner.scanAsync(handle, { true, true, withFeatures }, [this, handle, withFeatures](
                                    std::optional<WaveformData> result, std::shared_ptr<const WaveformDetail> scanned,
                                    std::shared_ptr<const TrackFeatures> features, const char*) {
                if (m_shutDown) return;
                {
                    std::lock_guard<std::mutex> lock(m_pendingMutex);
                    if (m_pendingTrack.is_valid() && m_pendingTrack->get_location() == handle->get_location()) {
                        m_pendingTrack.release();
                    }
                }
                // The waveform is cached and shown already; only the detail is new
                const std::shared_ptr<const WaveformDetail> detail = result ? scanned : nullptr;
                if (detail) notifyDetail(handle, detail);
                scanEnded(handle, withFeatures, features);
                storeInBackground(handle, nullptr, detail, features);
            });
        });
    });
}

void WaveformService::storeInBackground(const metadb_handle_ptr& track, std::shared_ptr<const WaveformData> waveform,
                                        std::shared_ptr<const WaveformDetail> detail,
                                        std::shared_ptr<const TrackFeatures> features) {
    using namespace waveform_config;
    if (m_shutDown || (!waveform && !detail && !features)) return;
    // Packing a few MB and writing it takes 30-150 ms: off the main thread
    const int maxSizeMB = static_cast<int>(getConfigInt(kKeyCacheSizeMB, kDefaultCacheSizeMB));
    metadb_handle_ptr handle = track;
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_LOW, 0), ^{
        if (waveform) m_cache.storeWaveform(handle, *waveform, true);
        if (features) m_cache.storeFeatures(handle, *features);
        if (detail) m_cache.storeDetail(handle, *detail);
        if (maxSizeMB > 0) m_cache.enforceSizeLimit(static_cast<size_t>(maxSizeMB), handle);
    });
}

ListenerId WaveformService::addDetailListener(DetailListener listener) {
    std::lock_guard<std::mutex> lock(m_listenerMutex);
    ListenerId id = m_nextListenerId++;
    m_detailListeners.push_back({id, std::move(listener)});
    return id;
}

void WaveformService::removeDetailListener(ListenerId id) {
    if (id == InvalidListenerId) return;
    std::lock_guard<std::mutex> lock(m_listenerMutex);
    m_detailListeners.erase(
        std::remove_if(m_detailListeners.begin(), m_detailListeners.end(),
            [id](const DetailListenerEntry& entry) { return entry.id == id; }),
        m_detailListeners.end());
}

void WaveformService::notifyDetail(const metadb_handle_ptr& track, std::shared_ptr<const WaveformDetail> detail) {
    std::vector<DetailListenerEntry> snapshot;
    {
        std::lock_guard<std::mutex> lock(m_listenerMutex);
        snapshot = m_detailListeners;
    }
    for (const auto& entry : snapshot) {
        if (entry.callback) entry.callback(track, detail);
    }
}

void WaveformService::featuresWanted(bool wanted) {
    if (g_featuresWanted.exchange(wanted) && !wanted) getWaveformService().cancelFeatures();
}

bool WaveformService::featuresWanted() {
    return g_featuresWanted.load();
}

void WaveformService::requestFeatures(const metadb_handle_ptr& track) {
    if (!track.is_valid() || !featuresWanted() || m_shutDown) return;
    if (sameTrack(m_featuresTrack, track)) return;   // under way

    m_featuresScanner.cancel();
    m_featuresTrack = track;
    const uint64_t request = ++m_featuresRequest;

    // Held by another seekbar, or not written to the cache yet
    std::shared_ptr<const TrackFeatures> held = sameTrack(m_lastFeaturesTrack, track) ? m_lastFeatures.lock() : nullptr;
    metadb_handle_ptr handle = track;
    if (held) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (request == m_featuresRequest && m_featuresTrack.is_valid()) deliverFeatures(handle, held);
        });
        return;
    }

    // The blob is a few MB: load it off the main thread
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
        std::optional<TrackFeatures> cached = m_cache.getFeatures(handle);
        std::shared_ptr<const TrackFeatures> features =
            cached ? std::make_shared<const TrackFeatures>(std::move(*cached)) : nullptr;
        dispatch_async(dispatch_get_main_queue(), ^{
            // Delivered by a scan, cancelled or replaced meanwhile
            if (request != m_featuresRequest || !m_featuresTrack.is_valid()) return;
            if (features) deliverFeatures(handle, features);
            else startFeaturesScan();
        });
    });
}

void WaveformService::startFeaturesScan() {
    if (!m_featuresTrack.is_valid() || !featuresWanted() || m_shutDown) return;
    {
        // The file is being read already: that scan brings the features, or
        // this runs again when it ends
        std::lock_guard<std::mutex> lock(m_pendingMutex);
        if (sameTrack(m_pendingTrack, m_featuresTrack)) return;
    }
    metadb_handle_ptr handle = m_featuresTrack;
    m_featuresScanner.scanAsync(handle, { false, false, true }, [this, handle](
                                    std::optional<WaveformData>, std::shared_ptr<const WaveformDetail>,
                                    std::shared_ptr<const TrackFeatures> features, const char*) {
        deliverFeatures(handle, features);
        storeInBackground(handle, nullptr, nullptr, features);
    });
}

void WaveformService::yieldFeaturesScan(const metadb_handle_ptr& track) {
    m_featuresScanner.cancel();
    if (!sameTrack(m_featuresTrack, track)) m_featuresTrack.release();
}

void WaveformService::scanEnded(const metadb_handle_ptr& track, bool gathered,
                                std::shared_ptr<const TrackFeatures> features) {
    if (gathered) {
        deliverFeatures(track, features);
    } else if (sameTrack(m_featuresTrack, track)) {
        startFeaturesScan();
    }
}

void WaveformService::cancelFeatures() {
    m_featuresScanner.cancel();
    m_featuresTrack.release();
}

void WaveformService::deliverFeatures(const metadb_handle_ptr& track, std::shared_ptr<const TrackFeatures> features) {
    if (m_shutDown) return;
    if (sameTrack(m_featuresTrack, track)) m_featuresTrack.release();
    if (features) {
        m_lastFeaturesTrack = track;
        m_lastFeatures = features;
    }
    std::vector<FeaturesListenerEntry> snapshot;
    {
        std::lock_guard<std::mutex> lock(m_listenerMutex);
        snapshot = m_featuresListeners;
    }
    for (const auto& entry : snapshot) {
        if (entry.callback) entry.callback(track, features);
    }
}

ListenerId WaveformService::addFeaturesListener(FeaturesListener listener) {
    std::lock_guard<std::mutex> lock(m_listenerMutex);
    ListenerId id = m_nextListenerId++;
    m_featuresListeners.push_back({id, std::move(listener)});
    return id;
}

void WaveformService::removeFeaturesListener(ListenerId id) {
    if (id == InvalidListenerId) return;
    std::lock_guard<std::mutex> lock(m_listenerMutex);
    m_featuresListeners.erase(
        std::remove_if(m_featuresListeners.begin(), m_featuresListeners.end(),
            [id](const FeaturesListenerEntry& entry) { return entry.id == id; }),
        m_featuresListeners.end());
}

bool WaveformService::isScanning(const metadb_handle_ptr& track) {
    std::lock_guard<std::mutex> lock(m_pendingMutex);
    return isScanningLocked(track);
}

bool WaveformService::isScanningLocked(const metadb_handle_ptr& track) const {
    return track.is_valid() && m_scanner.isScanning() && m_pendingTrack.is_valid() &&
           m_pendingTrack->get_location() == track->get_location();
}

void WaveformService::cancelRequest(const metadb_handle_ptr& track) {
    if (sameTrack(m_featuresTrack, track)) cancelFeatures();
    std::lock_guard<std::mutex> lock(m_pendingMutex);

    if (m_pendingTrack.is_valid() && track.is_valid() &&
        m_pendingTrack->get_location() == track->get_location()) {
        m_scanner.cancel();
        m_pendingTrack.release();
    }
}

void WaveformService::cancelAllRequests() {
    cancelFeatures();
    std::lock_guard<std::mutex> lock(m_pendingMutex);
    m_scanner.cancel();
    m_pendingTrack.release();
}

std::optional<WaveformData> WaveformService::getCachedWaveform(const metadb_handle_ptr& track) {
    return m_cache.getWaveform(track);
}

ListenerId WaveformService::addListener(WaveformListener listener) {
    std::lock_guard<std::mutex> lock(m_listenerMutex);
    ListenerId id = m_nextListenerId++;
    m_listeners.push_back({id, std::move(listener)});
    return id;
}

void WaveformService::removeListener(ListenerId id) {
    if (id == InvalidListenerId) return;

    std::lock_guard<std::mutex> lock(m_listenerMutex);
    m_listeners.erase(
        std::remove_if(m_listeners.begin(), m_listeners.end(),
            [id](const ListenerEntry& entry) { return entry.id == id; }),
        m_listeners.end()
    );
}

void WaveformService::removeAllListeners() {
    std::lock_guard<std::mutex> lock(m_listenerMutex);
    m_listeners.clear();
    m_detailListeners.clear();
    m_featuresListeners.clear();
}

void WaveformService::notifyListeners(const metadb_handle_ptr& track, const WaveformData* waveform) {
    // Snapshot listeners under lock, then invoke outside the lock to prevent deadlocks
    std::vector<ListenerEntry> snapshot;
    {
        std::lock_guard<std::mutex> lock(m_listenerMutex);
        snapshot = m_listeners;
    }

    for (const auto& entry : snapshot) {
        if (entry.callback) {
            entry.callback(track, waveform);
        }
    }
}

void WaveformService::pruneCache() {
    using namespace waveform_config;
    // Get config values via configStore
    int retentionDays = static_cast<int>(getConfigInt(kKeyCacheRetentionDays, kDefaultCacheRetentionDays));
    int maxSizeMB = static_cast<int>(getConfigInt(kKeyCacheSizeMB, kDefaultCacheSizeMB));

    // Together over a second on a big cache, the first time: off the main thread
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_LOW, 0), ^{
        m_cache.upgradeIndexes();
        if (retentionDays > 0) m_cache.pruneOldEntries(retentionDays);
        if (maxSizeMB > 0) m_cache.enforceSizeLimit(static_cast<size_t>(maxSizeMB));
    });
}

void WaveformService::clearCache() {
    m_cache.clearCache();
}

WaveformCache::MissingFilesResult WaveformService::removeMissingFiles() {
    return m_cache.removeMissingFiles();
}

WaveformService::CacheStats WaveformService::getCacheStats() const {
    auto raw = m_cache.getStats();
    return {raw.entryCount, raw.totalSizeBytes, raw.detailCount, raw.oldestAccessDays, raw.featureCount};
}
