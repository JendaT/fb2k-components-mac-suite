//
//  WaveformStore.h
//  foo_wave_seekbar_mac
//
//  Where the analysed tracks are kept between runs. Called from any thread.
//

#pragma once

#include <SDK/foobar2000.h>
#include "wave_seekbar/WaveformDatabase.h"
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
    virtual bool storeWaveform(const metadb_handle_ptr& track, const WaveformData& waveform) = 0;
    virtual std::optional<WaveformDetail> getDetail(const metadb_handle_ptr& track) const = 0;
    virtual bool storeDetail(const metadb_handle_ptr& track, const WaveformDetail& detail) = 0;

    virtual bool clearCache() = 0;
    virtual MissingFilesResult removeMissingFiles() = 0;
    virtual size_t pruneOldEntries(int maxAgeDays) = 0;
    virtual size_t enforceSizeLimit(size_t maxSizeMB) = 0;
    virtual CacheStats getStats() const = 0;
};

// The component's one, made on the first call
WaveformStore& waveformStore();

JL_COMPONENT_END
