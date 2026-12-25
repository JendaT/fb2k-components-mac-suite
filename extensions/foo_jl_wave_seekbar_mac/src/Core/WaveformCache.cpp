//
//  WaveformCache.cpp
//  foo_wave_seekbar_mac
//
//  Persistent cache for waveform data, by track
//

#include "WaveformCache.h"
#include "CachePolicy.h"
#include <CommonCrypto/CommonDigest.h>
#include <sys/stat.h>
#include <algorithm>
#include <cerrno>
#include <ctime>
#include <vector>

// Construct-on-first-use singleton to avoid static initialization order issues.
// Never destroyed: a background write may still use it while the app exits.
// on_quit closes the database.
WaveformCache& getWaveformCache() {
    static WaveformCache& g_cache = *new WaveformCache;
    return g_cache;
}

std::string WaveformCache::getDatabasePath() const {
    // Use foobar2000's profile directory
    pfc::string8 profilePath;
    try {
        profilePath = core_api::get_profile_path();
    } catch (...) {
        // Fallback to user-specific temp directory
        const char* tmpDir = getenv("TMPDIR");
        if (!tmpDir) tmpDir = "/tmp";
        return std::string(tmpDir) + "/foo_wave_seekbar_cache.db";
    }

    // Convert file:// URL to path if needed
    std::string path(profilePath.c_str());
    if (path.find("file://") == 0) {
        path = path.substr(7);
    }

    // Create cache directory if needed
    std::string cacheDir = path + "/waveform_cache";
    mkdir(cacheDir.c_str(), 0755);

    return cacheDir + "/waveforms.db";
}

bool WaveformCache::initialize() {
    std::string error;
    if (m_database.open(getDatabasePath(), &error)) return true;
    pfc::string_formatter msg;
    msg << "[WaveSeek] " << error.c_str();
    console::error(msg.c_str());
    return false;
}

void WaveformCache::close() {
    m_database.close();
}

std::string WaveformCache::generateCacheKey(const metadb_handle_ptr& track) const {
    if (!track.is_valid()) {
        return "";
    }

    // Build key from path + subsong + file stats
    pfc::string8 path = track->get_path();
    t_uint32 subsong = track->get_subsong_index();

    // Get file stats if available
    t_filestats stats = track->get_filestats();

    // Create hash input
    std::string keyInput = waveseek::cacheKeyInput(
        path.c_str(), subsong,
        static_cast<int64_t>(stats.m_size),
        static_cast<int64_t>(stats.m_timestamp));

    // SHA-256 hash
    unsigned char hash[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256(keyInput.c_str(), static_cast<CC_LONG>(keyInput.length()), hash);

    // Convert to hex string
    char hexStr[CC_SHA256_DIGEST_LENGTH * 2 + 1];
    for (int i = 0; i < CC_SHA256_DIGEST_LENGTH; i++) {
        snprintf(hexStr + (i * 2), 3, "%02x", hash[i]);
    }

    return std::string(hexStr);
}

bool WaveformCache::hasWaveform(const metadb_handle_ptr& track) const {
    return m_database.hasWaveform(generateCacheKey(track));
}

std::optional<WaveformData> WaveformCache::getWaveform(const metadb_handle_ptr& track) const {
    return m_database.getWaveform(generateCacheKey(track));
}

bool WaveformCache::storeWaveform(const metadb_handle_ptr& track, const WaveformData& waveform, bool wait) {
    if (!track.is_valid()) return false;
    return m_database.storeWaveform(generateCacheKey(track), track->get_path(), track->get_subsong_index(),
                                    waveform, wait);
}

std::optional<WaveformDetail> WaveformCache::getDetail(const metadb_handle_ptr& track) const {
    return m_database.getDetail(generateCacheKey(track));
}

bool WaveformCache::storeDetail(const metadb_handle_ptr& track, const WaveformDetail& detail) {
    return m_database.storeDetail(generateCacheKey(track), detail);
}

std::optional<waveseek::gpu::TrackFeatures> WaveformCache::getFeatures(const metadb_handle_ptr& track) const {
    return m_database.getFeatures(generateCacheKey(track));
}

bool WaveformCache::storeFeatures(const metadb_handle_ptr& track, const waveseek::gpu::TrackFeatures& features) {
    return m_database.storeFeatures(generateCacheKey(track), features);
}

bool WaveformCache::removeWaveform(const metadb_handle_ptr& track) {
    return m_database.removeWaveform(generateCacheKey(track));
}

bool WaveformCache::clearCache() {
    return m_database.clear();
}

WaveformCache::MissingFilesResult WaveformCache::removeMissingFiles() {
    // Checked once per path (subsongs share one)
    std::vector<std::pair<std::string, std::string>> entries = m_database.entries();    // path, cache_key
    std::sort(entries.begin(), entries.end());
    waveseek::MissingFileCheck check({
        [](const std::string& path) {
            struct stat st;
            return ::stat(path.c_str(), &st) == 0 ? 0 : errno;
        },
        [](const std::string& path) -> std::optional<uint64_t> {
            struct stat st;
            if (::stat(path.c_str(), &st) != 0) return std::nullopt;
            return static_cast<uint64_t>(st.st_dev);
        },
    });
    std::vector<std::string> missingKeys;
    for (size_t i = 0; i < entries.size();) {
        const std::string& path = entries[i].first;
        size_t end = i + 1;
        while (end < entries.size() && entries[end].first == path) ++end;
        pfc::string8 native;
        if (waveseek::isLocalFilePath(path) && foobar2000_io::extract_native_path(path.c_str(), native)
            && check.isMissing(native.c_str())) {
            for (size_t k = i; k < end; ++k) missingKeys.push_back(entries[k].second);
        }
        i = end;
    }
    return m_database.removeKeys(missingKeys);
}

size_t WaveformCache::pruneOldEntries(int maxAgeDays) {
    if (maxAgeDays <= 0) return 0;
    return m_database.prune(waveseek::pruneCutoffTimestamp(static_cast<int64_t>(std::time(nullptr)), maxAgeDays));
}

size_t WaveformCache::enforceSizeLimit(size_t maxSizeMB, const metadb_handle_ptr& keep) {
    return m_database.enforceSizeLimit(waveseek::bytesFromMegabytes(static_cast<int64_t>(maxSizeMB)),
                                       generateCacheKey(keep));
}
