//
//  WaveformCache.h
//  foo_wave_seekbar_mac
//
//  The analysed tracks in foobar2000's profile (WaveformDatabase), by the
//  tracks foobar2000 knows
//

#pragma once

#include <SDK/foobar2000.h>
#include "wave_seekbar/WaveformDatabase.h"
#include "wave_seekbar/fb2k/WaveformStore.h"

JL_COMPONENT_BEGIN(wave_seekbar)

class WaveformCache : public WaveformStore {
public:
    WaveformCache();

    // Creates the database in the profile if needed
    bool initialize() override;
    void close() override;

    // Nothing is known, stored or removed for a track that isn't valid
    bool hasWaveform(const metadb_handle_ptr& track) const;
    std::optional<WaveformData> getWaveform(const metadb_handle_ptr& track) const override;
    bool storeWaveform(const metadb_handle_ptr& track, const WaveformData& waveform, bool wait = false) override;
    std::optional<WaveformDetail> getDetail(const metadb_handle_ptr& track) const override;
    bool storeDetail(const metadb_handle_ptr& track, const WaveformDetail& detail) override;
    FeaturesPtr getFeatures(const metadb_handle_ptr& track) const override;
    bool storeFeatures(const metadb_handle_ptr& track, const waveseek::gpu::TrackFeatures& features) override;
    bool removeWaveform(const metadb_handle_ptr& track);

    bool clearCache() override;
    MissingFilesResult removeMissingFiles() override;
    size_t pruneOldEntries(int maxAgeDays) override;
    size_t enforceSizeLimit(size_t maxSizeMB, const metadb_handle_ptr& keep = metadb_handle_ptr()) override;
    void upgradeIndexes() override;
    CacheStats getStats() const override;

private:
    WaveformDatabase m_database;
};

JL_COMPONENT_END
