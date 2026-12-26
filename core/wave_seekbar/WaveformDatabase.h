//
//  WaveformDatabase.h
//  foo_wave_seekbar_mac
//
//  The analysed tracks between runs, in an SQLite file: a waveform per track
//  and, beside it under the same key, the fine detail for deep zoom and the
//  GPU designs' features. Any thread may call it.
//
//  Two locks. m_mutex guards the connection; the main thread waits for it at
//  every track change, so nothing slow runs under it: blobs are packed and
//  unpacked outside, evictions let go of it between small batches. m_slowMutex
//  is taken first by everything meant for a background thread, and is held for
//  the whole of an index build, which uses a connection of its own.
//

#pragma once

#include "common/DateTime.h"
#include "common/Files.h"
#include "common/Log.h"
#include "common/Path.h"
#include "common/sqlite/Database.h"
#include "wave_seekbar/WaveformData.h"

#include <array>
#include <atomic>
#include <functional>
#include <memory>
#include <mutex>
#include <optional>
#include <string>
#include <vector>

JL_COMPONENT_BEGIN(wave_seekbar)

// What a track is known by: its place, and what changes when its file does
struct TrackIdentity {
    std::string path;       // as foobar2000 writes it, byte for byte
    uint32_t subsong = 0;
    int64_t fileSize = 0;
    int64_t fileTimestamp = 0;
};

// Under which its rows are stored
std::string cacheKey(const TrackIdentity& track);

class WaveformDatabase {
public:
    struct MissingFilesResult {
        size_t entriesRemoved = 0;
        size_t bytesRemoved = 0;            // waveforms, their detail and features
    };
    struct CacheStats {
        size_t entryCount = 0;
        size_t totalSizeBytes = 0;          // waveforms, detail and features
        size_t detailCount = 0;
        double oldestAccessDays = 0;
        size_t featureCount = 0;
    };

    // `errors` gets a line when the file can't be used. `pause` waits a few
    // milliseconds: a batch of removals calls it without the lock, so that
    // the main thread gets its turn.
    WaveformDatabase(std::shared_ptr<Clock> clock, std::shared_ptr<Files> files, std::shared_ptr<Log> errors,
                     std::function<void()> pause = nullptr);
    ~WaveformDatabase();
    WaveformDatabase(const WaveformDatabase&) = delete;
    WaveformDatabase& operator=(const WaveformDatabase&) = delete;

    // Opens the file, making it and its tables if needed. Until then, and
    // after close(), nothing is known and nothing is stored.
    bool initialize(const std::string& path);
    // Doesn't wait for an index build
    void close();

    // --- Quick, for the main thread ---

    bool hasWaveform(const TrackIdentity& track) const;
    std::optional<WaveformData> getWaveform(const TrackIdentity& track) const;
    // Fails while the indexes are being built, unless `wait` (off the main
    // thread) lets it wait for them
    bool storeWaveform(const TrackIdentity& track, const WaveformData& waveform, bool wait = false);
    // With its detail and features
    bool removeWaveform(const TrackIdentity& track);
    // At the user's request, so it may wait
    bool clearCache();
    CacheStats getStats() const;

    // --- Off the main thread ---

    std::optional<WaveformDetail> getDetail(const TrackIdentity& track) const;
    bool storeDetail(const TrackIdentity& track, const WaveformDetail& detail);
    // The features as the platform packed them; empty when there are none
    Bytes getFeatures(const TrackIdentity& track) const;
    bool storeFeatures(const TrackIdentity& track, ByteView packed);

    // Gives a database of an older release the indexes that hold the sizes.
    // Once, about a second for 2 GB: reading a size otherwise means reading
    // the blob before it. The size limit does it too when it wasn't done.
    void upgradeIndexes();

    // Remove the entries of local files that no longer exist (see
    // MissingFileCheck). Slow on a network share. The file checks run without
    // a lock. `nativePath` turns a stored path into the system's, or into
    // nothing.
    using NativePath = std::function<std::optional<std::string>(const std::string&)>;
    MissingFilesResult removeMissingFiles(const NativePath& nativePath, path::Style style = path::kNative);

    // By access time, with their detail and features
    size_t pruneOldEntries(int maxAgeDays);

    // Keeps waveforms, detail and features together within the limit. Detail
    // and features go first, as one list from the least recently used (they
    // are the bulk, and optional), then waveforms. Never the rows of `keep`,
    // the track just stored. Returns the rows removed.
    size_t enforceSizeLimit(int64_t maxSizeBytes, const std::optional<TrackIdentity>& keep = std::nullopt);

private:
    using Statement = std::unique_ptr<Database::Statement>;
    // Prepared while the file is open
    enum Prepared {
        Has, Get, Store, Remove, Touch, Prune,
        GetDetail, StoreDetail, TouchDetail,
        GetFeatures, StoreFeatures, TouchFeatures,
        PreparedCount
    };

    // From here on the caller holds m_mutex
    bool createTables();
    bool prepareStatements();
    void closeLocked();
    Bytes readBlob(Prepared get, Prepared touch, const std::string& key) const;
    bool storeBlob(Prepared store, const std::string& key, ByteView packed);
    // Single value of a query (0 when it fails)
    int64_t scalar(const char* sql) const;
    // Detail and features whose waveform is gone
    void deleteOrphans();

    void upgradeIndexesLocked();            // needs m_slowMutex, not m_mutex
    MissingFilesResult removeKeys(const std::vector<std::string>& keys);
    void pause() const { if (m_pause) m_pause(); }
    int64_t now() const;

    const std::shared_ptr<Clock> m_clock;
    const std::shared_ptr<Files> m_files;
    const std::shared_ptr<Log> m_errors;
    const std::function<void()> m_pause;
    mutable std::mutex m_slowMutex;         // before m_mutex, never after it
    mutable std::mutex m_mutex;
    std::unique_ptr<Database> m_db;
    std::array<Statement, PreparedCount> m_statements;
    std::string m_path;
    std::atomic<bool> m_closing{false};
    bool m_indexesChecked = false;          // under m_slowMutex
};

JL_COMPONENT_END
