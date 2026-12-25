//
//  WaveformStore.h
//  foo_wave_seekbar_mac
//
//  Where the analysed tracks are kept between runs. Called from any thread.
//

#pragma once

#include <SDK/foobar2000.h>
#include "wave_seekbar/WaveformData.h"
#include <optional>

JL_COMPONENT_BEGIN(wave_seekbar)

class WaveformStore {
public:
    struct MissingFilesResult {
        size_t entriesRemoved = 0;
        size_t bytesRemoved = 0;            // waveforms and their detail
    };
    struct CacheStats {
        size_t entryCount = 0;
        size_t totalSizeBytes = 0;          // waveforms and detail
        size_t detailCount = 0;
        double oldestAccessDays = 0;
    };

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

// The component's one, made on the first call. The platform defines it.
WaveformStore& waveformStore();

JL_COMPONENT_END
