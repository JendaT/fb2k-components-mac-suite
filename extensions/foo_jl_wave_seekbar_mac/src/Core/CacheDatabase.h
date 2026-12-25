//
//  CacheDatabase.h
//  foo_wave_seekbar_mac
//
//  The SQLite file behind WaveformCache: waveforms, their fine detail and the
//  GPU designs' features, by cache key. No foobar2000 SDK, so it is tested on
//  its own. Any thread may call it.
//
//  Two locks. m_mutex guards the connection; the main thread waits for it at
//  every track change, so nothing slow runs under it: blobs are packed and
//  unpacked outside, evictions let go of it between small batches. m_slowMutex
//  is taken first by everything meant for a background thread, and is held for
//  the whole of an index build, which uses a connection of its own.
//

#pragma once

#include "WaveformData.h"
#include "TrackFeatures.h"
#include <sqlite3.h>
#include <atomic>
#include <mutex>
#include <optional>
#include <string>
#include <utility>
#include <vector>

namespace waveseek {

class CacheDatabase {
public:
    CacheDatabase() = default;
    ~CacheDatabase();
    CacheDatabase(const CacheDatabase&) = delete;
    CacheDatabase& operator=(const CacheDatabase&) = delete;

    // Opens the file, creating what is missing. On failure the database stays
    // closed, every call below does nothing, and `error` says why.
    bool open(const std::string& path, std::string* error = nullptr);
    // Does not wait for an index build: that stops soon after
    void close();

    // --- Quick, for the main thread ---

    bool hasWaveform(const std::string& key) const;
    std::optional<WaveformData> getWaveform(const std::string& key) const;
    // Fails while the indexes are being built, unless `wait` (off the main
    // thread) lets it wait for them
    bool storeWaveform(const std::string& key, const std::string& path, uint32_t subsong,
                       const WaveformData& waveform, bool wait = false);
    bool removeWaveform(const std::string& key);
    // At the user's request, so it may wait
    bool clear();

    struct Stats {
        size_t entryCount = 0;
        size_t totalSizeBytes = 0;          // waveforms, detail and features
        size_t detailCount = 0;
        size_t featureCount = 0;
        double oldestAccessDays = 0;
    };
    Stats stats() const;

    // --- Off the main thread ---

    std::optional<WaveformDetail> getDetail(const std::string& key) const;
    bool storeDetail(const std::string& key, const WaveformDetail& detail);
    std::optional<gpu::TrackFeatures> getFeatures(const std::string& key) const;
    bool storeFeatures(const std::string& key, const gpu::TrackFeatures& features);

    // Gives a database of an older release the indexes that hold the sizes.
    // Once, about a second for 2 GB: reading a size otherwise means reading
    // the blob before it. The size limit does it too when it wasn't done.
    void upgradeIndexes();

    // Removes the waveforms last used before `cutoff`, with their detail and features
    size_t prune(int64_t cutoff);

    // Keeps waveforms, detail and features together within the limit. Detail
    // and features go first, as one list from the least recently used (they
    // are the bulk, and optional), then waveforms. Never the rows of `keepKey`,
    // the track just stored. Returns the rows removed.
    size_t enforceSizeLimit(int64_t maxSizeBytes, const std::string& keepKey = {});

    // Path and key of every waveform
    std::vector<std::pair<std::string, std::string>> entries() const;
    struct Removed {
        size_t entriesRemoved = 0;
        size_t bytesRemoved = 0;            // waveforms, their detail and features
    };
    Removed removeKeys(const std::vector<std::string>& keys);

private:
    // The rest needs m_mutex held
    bool createTables(std::string* error);
    bool prepareStatements();
    void closeLocked();
    void resetStatements();
    // Detail and features whose waveform is gone
    void deleteOrphans();
    // Single value of a query (0 when it fails)
    sqlite3_int64 scalar(const char* sql) const;
    std::vector<uint8_t> readBlob(sqlite3_stmt* get, const std::string& key) const;
    bool storeBlob(sqlite3_stmt* store, const std::string& key, const std::vector<uint8_t>& packed);
    // Marks an entry as used now. Gives up when the database is busy.
    void touch(sqlite3_stmt* stmt, const std::string& key) const;
    bool exec(const char* sql) const { return sqlite3_exec(m_db, sql, nullptr, nullptr, nullptr) == SQLITE_OK; }

    void upgradeIndexesLocked();            // needs m_slowMutex, not m_mutex

    mutable std::mutex m_slowMutex;         // before m_mutex, never after it
    mutable std::mutex m_mutex;
    sqlite3* m_db = nullptr;
    std::string m_path;
    std::atomic<bool> m_closing{false};
    bool m_indexesChecked = false;          // under m_slowMutex

    // Finalized by closeLocked
    enum Statement {
        Has, Get, Store, Remove, Touch, Prune,
        GetDetail, StoreDetail, TouchDetail,
        GetFeatures, StoreFeatures, TouchFeatures,
        StatementCount
    };
    sqlite3_stmt* m_statements[StatementCount] = {};
};

}  // namespace waveseek
