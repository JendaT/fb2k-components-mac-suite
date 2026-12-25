//
//  WaveformDatabase.h
//  foo_wave_seekbar_mac
//
//  The analysed tracks between runs, in an SQLite file: a waveform per track
//  and, beside it under the same key, the fine detail for deep zoom. Any
//  thread; one lock serves all of it.
//

#pragma once

#include "common/DateTime.h"
#include "common/Files.h"
#include "common/Log.h"
#include "common/Path.h"
#include "common/sqlite/Database.h"
#include "wave_seekbar/WaveformData.h"

#include <functional>
#include <memory>
#include <mutex>
#include <optional>
#include <string>

JL_COMPONENT_BEGIN(wave_seekbar)

// What a track is known by: its place, and what changes when its file does
struct TrackIdentity {
    std::string path;       // as foobar2000 writes it, byte for byte
    uint32_t subsong = 0;
    int64_t fileSize = 0;
    int64_t fileTimestamp = 0;
};

class WaveformDatabase {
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

    // `errors` gets a line when the file can't be used
    WaveformDatabase(std::shared_ptr<Clock> clock, std::shared_ptr<Files> files, std::shared_ptr<Log> errors);
    ~WaveformDatabase();

    // Opens the file, making it and its tables if needed. Until then, and
    // after close(), nothing is known and nothing is stored.
    bool initialize(const std::string& path);
    void close();

    bool hasWaveform(const TrackIdentity& track) const;
    std::optional<WaveformData> getWaveform(const TrackIdentity& track) const;
    bool storeWaveform(const TrackIdentity& track, const WaveformData& waveform);
    std::optional<WaveformDetail> getDetail(const TrackIdentity& track) const;
    bool storeDetail(const TrackIdentity& track, const WaveformDetail& detail);
    // With its detail
    bool removeWaveform(const TrackIdentity& track);
    bool clearCache();

    // Remove the entries of local files that no longer exist (see
    // MissingFileCheck). Slow on a network share: call it off the main
    // thread. The file checks run without the lock. `nativePath` turns a
    // stored path into the system's, or into nothing.
    using NativePath = std::function<std::optional<std::string>(const std::string&)>;
    MissingFilesResult removeMissingFiles(const NativePath& nativePath, path::Style style = path::kNative);

    // By access time
    size_t pruneOldEntries(int maxAgeDays);

    // Over waveforms and detail together: the oldest detail goes first (it
    // is the bulk, and optional), then the oldest waveforms
    size_t enforceSizeLimit(size_t maxSizeMB);

    CacheStats getStats() const;

private:
    using Statement = std::unique_ptr<Database::Statement>;

    // From here on the caller holds m_mutex
    bool createTables();
    bool prepareStatements();
    void finalizeStatements();
    // VACUUM fails while one is left on a row
    void resetStatements();
    void touchEntry(const std::string& key) const;
    // Single value of a query (0 when it fails)
    int64_t scalar(const char* sql) const;
    // Detail whose waveform is gone
    void deleteOrphanedDetail();
    int64_t now() const;

    const std::shared_ptr<Clock> m_clock;
    const std::shared_ptr<Files> m_files;
    const std::shared_ptr<Log> m_errors;
    mutable std::mutex m_mutex;
    bool m_initialized = false;
    std::unique_ptr<Database> m_db;
    Statement m_stmtHas, m_stmtGet, m_stmtStore, m_stmtRemove, m_stmtTouch, m_stmtPrune, m_stmtGetDetail, m_stmtStoreDetail,
        m_stmtTouchDetail;
};

JL_COMPONENT_END
