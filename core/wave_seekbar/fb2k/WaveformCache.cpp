//
//  WaveformCache.cpp
//  foo_wave_seekbar_mac
//

#include "wave_seekbar/fb2k/WaveformCache.h"
#include "common/Path.h"
#include "wave_seekbar/CachePolicy.h"
#include "wave_seekbar/TrackFeatureCodec.h"
#include "wave_seekbar/fb2k/SeekbarServices.h"

JL_COMPONENT_BEGIN(wave_seekbar)

namespace {

class Errors final : public Log {
public:
    void line(std::string_view text) override { console::error(("[WaveSeek] " + std::string(text)).c_str()); }
};

std::string databasePath() {
    std::string profile;
    try {
        profile = core_api::get_profile_path();
    } catch (...) {
        return path::join(temporaryFolder(), "foo_wave_seekbar_cache.db");
    }
    if (profile.starts_with("file://")) profile = profile.substr(7);

    const std::string folder = path::join(profile, "waveform_cache");
    services().files->makeFolder(folder, false);   // fails when it's there
    return path::join(folder, "waveforms.db");
}

TrackIdentity identityOf(const metadb_handle_ptr& track) {
    const t_filestats stats = track->get_filestats();
    return { track->get_path(), track->get_subsong_index(), static_cast<int64_t>(stats.m_size),
             static_cast<int64_t>(stats.m_timestamp) };
}

}  // namespace

WaveformStore& waveformStore() {
    static WaveformCache& cache = *new WaveformCache;
    return cache;
}

WaveformCache::WaveformCache()
    : m_database(services().clock, services().files, std::make_shared<Errors>(), [] { fb2k::noAbort.sleep(0.002); }) {}

bool WaveformCache::initialize() { return m_database.initialize(databasePath()); }

void WaveformCache::close() { m_database.close(); }

bool WaveformCache::hasWaveform(const metadb_handle_ptr& track) const {
    return track.is_valid() && m_database.hasWaveform(identityOf(track));
}

std::optional<WaveformData> WaveformCache::getWaveform(const metadb_handle_ptr& track) const {
    if (!track.is_valid()) return std::nullopt;
    return m_database.getWaveform(identityOf(track));
}

bool WaveformCache::storeWaveform(const metadb_handle_ptr& track, const WaveformData& waveform, bool wait) {
    return track.is_valid() && m_database.storeWaveform(identityOf(track), waveform, wait);
}

std::optional<WaveformDetail> WaveformCache::getDetail(const metadb_handle_ptr& track) const {
    if (!track.is_valid()) return std::nullopt;
    return m_database.getDetail(identityOf(track));
}

bool WaveformCache::storeDetail(const metadb_handle_ptr& track, const WaveformDetail& detail) {
    return track.is_valid() && m_database.storeDetail(identityOf(track), detail);
}

FeaturesPtr WaveformCache::getFeatures(const metadb_handle_ptr& track) const {
    if (!track.is_valid()) return nullptr;
    const Bytes packed = m_database.getFeatures(identityOf(track));
    std::optional<TrackFeatures> features = decodeFeatures(packed.data(), packed.size());
    return features ? std::make_shared<const TrackFeatures>(std::move(*features)) : nullptr;
}

bool WaveformCache::storeFeatures(const metadb_handle_ptr& track, const TrackFeatures& features) {
    return track.is_valid() && m_database.storeFeatures(identityOf(track), encodeFeatures(features));
}

bool WaveformCache::removeWaveform(const metadb_handle_ptr& track) {
    return track.is_valid() && m_database.removeWaveform(identityOf(track));
}

bool WaveformCache::clearCache() { return m_database.clearCache(); }

WaveformStore::MissingFilesResult WaveformCache::removeMissingFiles() {
    return m_database.removeMissingFiles([](const std::string& path) -> std::optional<std::string> {
        pfc::string8 native;
        if (!foobar2000_io::extract_native_path(path.c_str(), native)) return std::nullopt;
        return std::string(native.c_str());
    });
}

size_t WaveformCache::pruneOldEntries(int maxAgeDays) { return m_database.pruneOldEntries(maxAgeDays); }

size_t WaveformCache::enforceSizeLimit(size_t maxSizeMB, const metadb_handle_ptr& keep) {
    return m_database.enforceSizeLimit(bytesFromMegabytes(static_cast<int64_t>(maxSizeMB)),
                                       keep.is_valid() ? std::optional(identityOf(keep)) : std::nullopt);
}

void WaveformCache::upgradeIndexes() { m_database.upgradeIndexes(); }

WaveformStore::CacheStats WaveformCache::getStats() const { return m_database.getStats(); }

JL_COMPONENT_END
