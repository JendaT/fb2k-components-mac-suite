//
//  WaveformCache.h
//  foo_wave_seekbar_mac
//
//  Persistent cache for waveform data, by track: the keys and the file's
//  place. The database itself is CacheDatabase.
//

#pragma once

#include "CacheDatabase.h"
#include "../fb2k_sdk.h"
#include <string>

class WaveformCache {
public:
    // Initialize cache (creates database if needed)
    bool initialize();

    // Close database connection
    void close();

    // Check if waveform exists for track
    bool hasWaveform(const metadb_handle_ptr& track) const;

    // Get cached waveform (returns nullopt if not cached)
    std::optional<WaveformData> getWaveform(const metadb_handle_ptr& track) const;

    // Store waveform in cache. Fails while the indexes are being built (see
    // upgradeIndexes); with `wait`, off the main thread, it waits for them.
    bool storeWaveform(const metadb_handle_ptr& track, const WaveformData& waveform, bool wait = false);

    // Fine detail for deep zoom, stored beside the waveform under its key.
    // Off the main thread, as all below but the statistics and clearCache.
    std::optional<WaveformDetail> getDetail(const metadb_handle_ptr& track) const;
    bool storeDetail(const metadb_handle_ptr& track, const WaveformDetail& detail);

    // The GPU designs' features, stored the same way
    std::optional<waveseek::gpu::TrackFeatures> getFeatures(const metadb_handle_ptr& track) const;
    bool storeFeatures(const metadb_handle_ptr& track, const waveseek::gpu::TrackFeatures& features);

    // Remove waveform (with its detail and features) from cache
    bool removeWaveform(const metadb_handle_ptr& track);

    // Clear entire cache
    bool clearCache();

    // Remove the entries of local files that no longer exist (see
    // waveseek::MissingFileCheck). Slow on a network share. The file checks
    // run without the lock.
    using MissingFilesResult = waveseek::CacheDatabase::Removed;
    MissingFilesResult removeMissingFiles();

    // See CacheDatabase
    void upgradeIndexes() { m_database.upgradeIndexes(); }

    // Prune old entries (by access time)
    size_t pruneOldEntries(int maxAgeDays);

    // Enforce size limit over waveforms, detail and features together: the
    // oldest detail and features go first (they are the bulk, and optional),
    // then the oldest waveforms. What belongs to `keep`, the track just
    // stored, stays.
    size_t enforceSizeLimit(size_t maxSizeMB, const metadb_handle_ptr& keep = metadb_handle_ptr());

    // Get cache statistics
    using CacheStats = waveseek::CacheDatabase::Stats;
    CacheStats getStats() const { return m_database.stats(); }

private:
    // Generate cache key from track; empty without one
    std::string generateCacheKey(const metadb_handle_ptr& track) const;

    // Database path
    std::string getDatabasePath() const;

    waveseek::CacheDatabase m_database;
};

// Singleton accessor
WaveformCache& getWaveformCache();
