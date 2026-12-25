//
//  WaveformService.h
//  foo_wave_seekbar_mac
//
//  Coordination service for waveform scanning and caching
//

#pragma once

#include "WaveformData.h"
#include "WaveformScanner.h"
#include "WaveformCache.h"
#include "../fb2k_sdk.h"
#include <functional>
#include <vector>
#include <mutex>

// Callback for waveform availability
using WaveformReadyCallback = std::function<void(const metadb_handle_ptr&, const WaveformData&)>;

// Listener ID for tracking registered listeners
using ListenerId = uint64_t;
static constexpr ListenerId InvalidListenerId = 0;

// Waveform service singleton
class WaveformService {
public:
    WaveformService();
    ~WaveformService();

    // Initialize service (call on startup)
    void initialize();

    // Shutdown service (call on exit)
    void shutdown();

    // Request waveform for a track
    // If cached, callback is invoked immediately
    // Otherwise, scans asynchronously and invokes callback when ready. A
    // request without a callback for the track already being scanned leaves
    // that scan running: its result reaches every listener.
    void requestWaveform(const metadb_handle_ptr& track, WaveformReadyCallback callback);

    // The track's scan is still running
    bool isScanning(const metadb_handle_ptr& track);

    // Fine detail for deep zoom (the zoom_detail option). Main thread. Reaches
    // the detail listeners: from the cache, or, for a track analysed before
    // the option was on, from a background rescan when no other scan runs
    // (a stream downloads once more for it).
    void requestDetail(const metadb_handle_ptr& track);
    static bool detailEnabled();

    // What the GPU designs need to know about a track. Main thread. Reaches the
    // features listeners: from the cache, from the waveform's own scan when one
    // runs for the track, else from a scan of its own. Asking again while that
    // is under way changes nothing; asking for another track drops it.
    // Nothing happens unless featuresWanted.
    void requestFeatures(const metadb_handle_ptr& track);
    // Set while a GPU design is active (main thread): waveform scans then gather
    // the features too. Switching it off stops a scan made for them alone.
    static void featuresWanted(bool wanted);
    static bool featuresWanted();

    // Cancel pending request for track
    void cancelRequest(const metadb_handle_ptr& track);

    // Cancel all pending requests
    void cancelAllRequests();

    // Get cached waveform (returns nullopt if not cached)
    std::optional<WaveformData> getCachedWaveform(const metadb_handle_ptr& track);

    // Register for waveform ready notifications
    // Returns a ListenerId that can be used to remove this specific listener
    using WaveformListener = std::function<void(const metadb_handle_ptr&, const WaveformData*)>;
    ListenerId addListener(WaveformListener listener);
    void removeListener(ListenerId id);

    // Fine detail ready for a track (main thread)
    using DetailListener = std::function<void(const metadb_handle_ptr&, std::shared_ptr<const WaveformDetail>)>;
    ListenerId addDetailListener(DetailListener listener);
    void removeDetailListener(ListenerId id);

    // Features ready for a track (main thread); null when they couldn't be
    // gathered (unknown length, under two seconds, a failed scan). A cancelled
    // request reports nothing.
    using FeaturesListener = std::function<void(const metadb_handle_ptr&,
                                                std::shared_ptr<const waveseek::gpu::TrackFeatures>)>;
    ListenerId addFeaturesListener(FeaturesListener listener);
    void removeFeaturesListener(ListenerId id);
    void removeAllListeners();

    // Cache management. Pruning runs in the background
    void pruneCache();
    void clearCache();
    // Entries of local files that no longer exist; off the main thread
    WaveformCache::MissingFilesResult removeMissingFiles();

    // Cache statistics (forwarded from WaveformCache)
    struct CacheStats {
        size_t entryCount = 0;
        size_t totalSizeBytes = 0;
        size_t detailCount = 0;
        double oldestAccessDays = 0;
        size_t featureCount = 0;
    };
    CacheStats getCacheStats() const;

private:
    // Notify all listeners
    void notifyListeners(const metadb_handle_ptr& track, const WaveformData* waveform);
    void notifyDetail(const metadb_handle_ptr& track, std::shared_ptr<const WaveformDetail> detail);
    // Stores what a scan gathered (any may be null), then keeps the cache within
    // its limit, once for all of it
    void storeInBackground(const metadb_handle_ptr& track, std::shared_ptr<const WaveformData> waveform,
                           std::shared_ptr<const WaveformDetail> detail,
                           std::shared_ptr<const waveseek::gpu::TrackFeatures> features);

    // Ends the request for the track's features: tells the listeners
    void deliverFeatures(const metadb_handle_ptr& track, std::shared_ptr<const waveseek::gpu::TrackFeatures> features);
    // Scans for m_featuresTrack, or leaves it to the scan running for that track
    void startFeaturesScan();
    // A scan of `track` is about to start: one for features alone stops, and
    // the request stays only when it is for the same track
    void yieldFeaturesScan(const metadb_handle_ptr& track);
    // The scan of `track` ended; `gathered` when it was to bring the features
    void scanEnded(const metadb_handle_ptr& track, bool gathered,
                   std::shared_ptr<const waveseek::gpu::TrackFeatures> features);
    void cancelFeatures();

    // isScanning with m_pendingMutex held
    bool isScanningLocked(const metadb_handle_ptr& track) const;

    WaveformScanner& m_scanner;
    WaveformCache& m_cache;

    // Listener storage with IDs for safe removal
    struct ListenerEntry {
        ListenerId id;
        WaveformListener callback;
    };
    std::vector<ListenerEntry> m_listeners;
    struct DetailListenerEntry {
        ListenerId id;
        DetailListener callback;
    };
    std::vector<DetailListenerEntry> m_detailListeners;
    struct FeaturesListenerEntry {
        ListenerId id;
        FeaturesListener callback;
    };
    std::vector<FeaturesListenerEntry> m_featuresListeners;
    std::mutex m_listenerMutex;
    ListenerId m_nextListenerId = 1;

    metadb_handle_ptr m_pendingTrack;
    std::mutex m_pendingMutex;

    // Features, main thread only: the track asked for until its result is
    // delivered, and the last result while somebody still holds it
    WaveformScanner m_featuresScanner;
    metadb_handle_ptr m_featuresTrack;
    uint64_t m_featuresRequest = 0;
    metadb_handle_ptr m_lastFeaturesTrack;
    std::weak_ptr<const waveseek::gpu::TrackFeatures> m_lastFeatures;

    bool m_initialized = false;
    bool m_shutDown = false;
};

// Singleton accessor
WaveformService& getWaveformService();
