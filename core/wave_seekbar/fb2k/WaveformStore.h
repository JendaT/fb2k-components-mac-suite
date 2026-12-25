//
//  WaveformStore.h
//  foo_wave_seekbar_mac
//
//  Where the analysed tracks are kept between runs. Called from any thread.
//

#pragma once

#include <SDK/foobar2000.h>
#include "wave_seekbar/WaveformDatabase.h"
#include "wave_seekbar/fb2k/FeatureAnalysis.h"
#include <optional>

JL_COMPONENT_BEGIN(wave_seekbar)

class WaveformStore {
public:
    using MissingFilesResult = WaveformDatabase::MissingFilesResult;
    using CacheStats = WaveformDatabase::CacheStats;

    virtual ~WaveformStore() = default;

    virtual bool initialize() = 0;
    virtual void close() = 0;

    // Nothing when the track isn't stored
    virtual std::optional<WaveformData> getWaveform(const metadb_handle_ptr& track) const = 0;
    // Fails while the cache is busy, unless `wait` (off the main thread)
    virtual bool storeWaveform(const metadb_handle_ptr& track, const WaveformData& waveform, bool wait = false) = 0;
    virtual std::optional<WaveformDetail> getDetail(const metadb_handle_ptr& track) const = 0;
    virtual bool storeDetail(const metadb_handle_ptr& track, const WaveformDetail& detail) = 0;
    virtual FeaturesPtr getFeatures(const metadb_handle_ptr& track) const = 0;
    virtual bool storeFeatures(const metadb_handle_ptr& track, const waveseek::gpu::TrackFeatures& features) = 0;

    virtual bool clearCache() = 0;
    virtual MissingFilesResult removeMissingFiles() = 0;
    virtual size_t pruneOldEntries(int maxAgeDays) = 0;
    // Never removes the rows of `keep`, the track just stored
    virtual size_t enforceSizeLimit(size_t maxSizeMB, const metadb_handle_ptr& keep = metadb_handle_ptr()) = 0;
    // For a cache of an older release, once: see WaveformDatabase
    virtual void upgradeIndexes() = 0;
    virtual CacheStats getStats() const = 0;
};

// The component's one, made on the first call. Never destroyed: a background
// write may still use it while the app exits.
WaveformStore& waveformStore();

JL_COMPONENT_END
