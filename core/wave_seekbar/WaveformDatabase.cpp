//
//  WaveformDatabase.cpp
//  foo_wave_seekbar_mac
//

#include "wave_seekbar/WaveformDatabase.h"
#include "wave_seekbar/CachePolicy.h"

#include <algorithm>
#include <chrono>
#include <utility>
#include <vector>

JL_COMPONENT_BEGIN(wave_seekbar)

namespace {

std::string cacheKey(const TrackIdentity& track) {
    const std::string input = cacheKeyInput(track.path, track.subsong, track.fileSize, track.fileTimestamp);
    return hexLower(sha256(ByteView(reinterpret_cast<const uint8_t*>(input.data()), input.size())));
}

bool isRow(const Result<bool>& step) { return step && step.value(); }
bool isDone(const Result<bool>& step) { return step && !step.value(); }

// SQLite's own integers of 32 bits, as they have been stored
int64_t asStored(uint32_t value) { return static_cast<int32_t>(value); }

}  // namespace

WaveformDatabase::WaveformDatabase(std::shared_ptr<Clock> clock, std::shared_ptr<Files> files, std::shared_ptr<Log> errors)
    : m_clock(std::move(clock)), m_files(std::move(files)), m_errors(std::move(errors)) {}

WaveformDatabase::~WaveformDatabase() {
    close();
}

int64_t WaveformDatabase::now() const {
    return std::chrono::floor<std::chrono::seconds>(m_clock->wall()).time_since_epoch().count();
}

bool WaveformDatabase::initialize(const std::string& path) {
    std::lock_guard<std::mutex> lock(m_mutex);

    if (m_initialized) {
        return true;
    }

    auto opened = Database::open(path, Database::Mode::ReadWriteCreate);
    if (!opened) {
        m_errors->line("Failed to open cache database");
        return false;
    }
    m_db = std::move(opened.value());

    // A write-ahead log for better concurrent performance
    m_db->execute("PRAGMA journal_mode=WAL;");
    m_db->execute("PRAGMA synchronous=NORMAL;");
    m_db->execute("PRAGMA cache_size=-2000;");   // 2MB cache

    if (!createTables()) {
        close();
        return false;
    }

    if (!prepareStatements()) {
        close();
        return false;
    }

    m_initialized = true;
    return true;
}

bool WaveformDatabase::createTables() {
    const Status made = m_db->execute(R"(
        CREATE TABLE IF NOT EXISTS waveforms (
            cache_key TEXT PRIMARY KEY,
            path TEXT NOT NULL,
            subsong INTEGER NOT NULL,
            channels INTEGER NOT NULL,
            sample_rate INTEGER NOT NULL,
            duration REAL NOT NULL,
            data BLOB NOT NULL,
            size_bytes INTEGER NOT NULL,
            created_at INTEGER NOT NULL,
            accessed_at INTEGER NOT NULL
        );

        CREATE INDEX IF NOT EXISTS idx_waveforms_accessed ON waveforms(accessed_at);
        CREATE INDEX IF NOT EXISTS idx_waveforms_path ON waveforms(path, subsong);

        CREATE TABLE IF NOT EXISTS waveform_detail (
            cache_key TEXT PRIMARY KEY,
            data BLOB NOT NULL,
            size_bytes INTEGER NOT NULL,
            accessed_at INTEGER NOT NULL
        );
        CREATE INDEX IF NOT EXISTS idx_detail_accessed ON waveform_detail(accessed_at);
    )");
    if (!made) m_errors->line("Failed to create tables: " + made.error().message);
    return static_cast<bool>(made);
}

bool WaveformDatabase::prepareStatements() {
    auto prepare = [this](const char* sql, Statement& statement) {
        auto prepared = m_db->prepare(sql);
        if (prepared) statement = std::move(prepared.value());
        return static_cast<bool>(prepared);
    };

    return prepare("SELECT 1 FROM waveforms WHERE cache_key = ? LIMIT 1", m_stmtHas) &&
           prepare("SELECT data FROM waveforms WHERE cache_key = ?", m_stmtGet) &&
           prepare(R"(
        INSERT OR REPLACE INTO waveforms
        (cache_key, path, subsong, channels, sample_rate, duration, data, size_bytes, created_at, accessed_at)
        VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
    )", m_stmtStore) &&
           prepare("DELETE FROM waveforms WHERE cache_key = ?", m_stmtRemove) &&
           prepare("UPDATE waveforms SET accessed_at = ? WHERE cache_key = ?", m_stmtTouch) &&
           prepare("DELETE FROM waveforms WHERE accessed_at < ?", m_stmtPrune) &&
           prepare("SELECT data FROM waveform_detail WHERE cache_key = ?", m_stmtGetDetail) &&
           prepare(R"(
        INSERT OR REPLACE INTO waveform_detail (cache_key, data, size_bytes, accessed_at) VALUES (?, ?, ?, ?)
    )", m_stmtStoreDetail) &&
           prepare("UPDATE waveform_detail SET accessed_at = ? WHERE cache_key = ?", m_stmtTouchDetail);
}

void WaveformDatabase::finalizeStatements() {
    for (Statement* s : { &m_stmtHas, &m_stmtGet, &m_stmtStore, &m_stmtRemove, &m_stmtTouch, &m_stmtPrune, &m_stmtGetDetail,
                          &m_stmtStoreDetail, &m_stmtTouchDetail }) {
        s->reset();
    }
}

void WaveformDatabase::resetStatements() {
    for (const Statement* s : { &m_stmtHas, &m_stmtGet, &m_stmtStore, &m_stmtRemove, &m_stmtTouch, &m_stmtPrune,
                                &m_stmtGetDetail, &m_stmtStoreDetail, &m_stmtTouchDetail }) {
        if (*s) (*s)->reset();
    }
}

void WaveformDatabase::close() {
    std::lock_guard<std::mutex> lock(m_mutex);

    finalizeStatements();
    m_db.reset();
    m_initialized = false;
}

bool WaveformDatabase::hasWaveform(const TrackIdentity& track) const {
    std::lock_guard<std::mutex> lock(m_mutex);
    if (!m_db || !m_stmtHas) return false;

    m_stmtHas->reset();
    m_stmtHas->bind(1, std::string_view(cacheKey(track)));
    return isRow(m_stmtHas->step());
}

std::optional<WaveformData> WaveformDatabase::getWaveform(const TrackIdentity& track) const {
    std::lock_guard<std::mutex> lock(m_mutex);
    if (!m_db || !m_stmtGet) return std::nullopt;
    const std::string key = cacheKey(track);

    m_stmtGet->reset();
    m_stmtGet->bind(1, std::string_view(key));
    std::optional<WaveformData> result;
    if (isRow(m_stmtGet->step())) {
        const Bytes blob = m_stmtGet->blob(0);
        if (!blob.empty()) result = WaveformData::decompress(blob.data(), blob.size());
        if (result) touchEntry(key);
    }
    return result;
}

void WaveformDatabase::touchEntry(const std::string& key) const {
    if (!m_stmtTouch) return;
    m_stmtTouch->reset();
    m_stmtTouch->bind(1, now());
    m_stmtTouch->bind(2, std::string_view(key));
    m_stmtTouch->step();
}

bool WaveformDatabase::storeWaveform(const TrackIdentity& track, const WaveformData& waveform) {
    std::lock_guard<std::mutex> lock(m_mutex);
    if (!m_db || !m_stmtStore) return false;

    const Bytes compressed = waveform.compress();
    if (compressed.empty()) return false;

    const int64_t at = now();
    m_stmtStore->reset();
    m_stmtStore->bind(1, std::string_view(cacheKey(track)));
    m_stmtStore->bind(2, std::string_view(track.path));
    m_stmtStore->bind(3, asStored(track.subsong));
    m_stmtStore->bind(4, asStored(waveform.channelCount));
    m_stmtStore->bind(5, asStored(waveform.sampleRate));
    m_stmtStore->bind(6, waveform.duration);
    m_stmtStore->bind(7, ByteView(compressed));
    m_stmtStore->bind(8, static_cast<int64_t>(compressed.size()));
    m_stmtStore->bind(9, at);
    m_stmtStore->bind(10, at);
    return isDone(m_stmtStore->step());
}

std::optional<WaveformDetail> WaveformDatabase::getDetail(const TrackIdentity& track) const {
    std::lock_guard<std::mutex> lock(m_mutex);
    if (!m_db || !m_stmtGetDetail) return std::nullopt;
    const std::string key = cacheKey(track);

    std::optional<WaveformDetail> result;
    m_stmtGetDetail->reset();
    m_stmtGetDetail->bind(1, std::string_view(key));
    if (isRow(m_stmtGetDetail->step())) {
        const Bytes blob = m_stmtGetDetail->blob(0);
        if (!blob.empty()) result = WaveformDetail::decompress(blob.data(), blob.size());
    }
    m_stmtGetDetail->reset();

    if (result && m_stmtTouchDetail) {
        m_stmtTouchDetail->reset();
        m_stmtTouchDetail->bind(1, now());
        m_stmtTouchDetail->bind(2, std::string_view(key));
        m_stmtTouchDetail->step();
    }
    return result;
}

bool WaveformDatabase::storeDetail(const TrackIdentity& track, const WaveformDetail& detail) {
    std::lock_guard<std::mutex> lock(m_mutex);
    if (!m_db || !m_stmtStoreDetail) return false;

    const Bytes compressed = detail.compress();
    if (compressed.empty()) return false;

    m_stmtStoreDetail->reset();
    m_stmtStoreDetail->bind(1, std::string_view(cacheKey(track)));
    m_stmtStoreDetail->bind(2, ByteView(compressed));
    m_stmtStoreDetail->bind(3, static_cast<int64_t>(compressed.size()));
    m_stmtStoreDetail->bind(4, now());
    return isDone(m_stmtStoreDetail->step());
}

int64_t WaveformDatabase::scalar(const char* sql) const {
    const auto statement = m_db->prepare(sql);
    return statement && isRow(statement.value()->step()) ? statement.value()->integer(0) : 0;
}

void WaveformDatabase::deleteOrphanedDetail() {
    m_db->execute("DELETE FROM waveform_detail WHERE cache_key NOT IN (SELECT cache_key FROM waveforms)");
}

bool WaveformDatabase::removeWaveform(const TrackIdentity& track) {
    std::lock_guard<std::mutex> lock(m_mutex);
    if (!m_db || !m_stmtRemove) return false;

    m_stmtRemove->reset();
    m_stmtRemove->bind(1, std::string_view(cacheKey(track)));
    const bool success = isDone(m_stmtRemove->step());
    deleteOrphanedDetail();
    return success;
}

bool WaveformDatabase::clearCache() {
    std::lock_guard<std::mutex> lock(m_mutex);
    if (!m_db) return false;

    if (!m_db->execute("DELETE FROM waveforms; DELETE FROM waveform_detail;")) return false;

    // Vacuum to reclaim space (it fails while a lookup is left on a row)
    resetStatements();
    m_db->execute("VACUUM");
    return true;
}

WaveformDatabase::MissingFilesResult WaveformDatabase::removeMissingFiles(const NativePath& nativePath, path::Style style) {
    MissingFilesResult result;

    // The entries' paths, read under the lock
    std::vector<std::pair<std::string, std::string>> entries;   // path, cache_key
    {
        std::lock_guard<std::mutex> lock(m_mutex);
        if (!m_db) return result;
        const auto stored = m_db->prepare("SELECT path, cache_key FROM waveforms");
        if (!stored) return result;
        Database::Statement& row = *stored.value();
        while (isRow(row.step())) {
            if (!row.isNull(0) && !row.isNull(1)) entries.emplace_back(row.text(0), row.text(1));
        }
    }

    // The file checks without it, once per path (subsongs share one)
    std::sort(entries.begin(), entries.end());
    MissingFileCheck check(*m_files, style);
    std::vector<std::string> missingKeys;
    for (size_t i = 0; i < entries.size();) {
        const std::string& path = entries[i].first;
        size_t end = i + 1;
        while (end < entries.size() && entries[end].first == path) ++end;
        if (isLocalFilePath(path)) {
            const std::optional<std::string> native = nativePath(path);
            if (native && check.isMissing(*native)) {
                for (size_t k = i; k < end; ++k) missingKeys.push_back(entries[k].second);
            }
        }
        i = end;
    }
    if (missingKeys.empty()) return result;

    // Their removal, in one transaction under the lock again
    std::lock_guard<std::mutex> lock(m_mutex);
    if (!m_db || !m_stmtRemove) return result;
    auto prepared = m_db->prepare(R"(
        SELECT w.size_bytes + COALESCE(d.size_bytes, 0) FROM waveforms w
        LEFT JOIN waveform_detail d ON d.cache_key = w.cache_key WHERE w.cache_key = ?
    )");
    if (!prepared) return result;
    Statement size = std::move(prepared.value());
    if (!m_db->execute("BEGIN IMMEDIATE")) return result;

    bool ok = true;
    for (const std::string& key : missingKeys) {
        // A row the size limit evicted meanwhile is skipped
        size->reset();
        size->bind(1, std::string_view(key));
        const Result<bool> found = size->step();
        if (isDone(found)) continue;
        if (!isRow(found)) { ok = false; break; }
        const int64_t bytes = size->integer(0);

        m_stmtRemove->reset();
        m_stmtRemove->bind(1, std::string_view(key));
        const bool removed = isDone(m_stmtRemove->step());
        const int64_t changes = m_db->changes();
        if (!removed) { ok = false; break; }
        if (changes > 0) {
            result.entriesRemoved += static_cast<size_t>(changes);
            result.bytesRemoved += static_cast<size_t>(std::max<int64_t>(0, bytes));
        }
    }
    size.reset();
    if (ok) deleteOrphanedDetail();

    if (!ok || !m_db->execute("COMMIT")) {
        m_db->execute("ROLLBACK");
        return {};
    }
    // No VACUUM: it rewrites the whole database under the lock, and the main
    // thread reads the cache at every track change. New entries reuse the
    // freed pages.
    return result;
}

size_t WaveformDatabase::pruneOldEntries(int maxAgeDays) {
    std::lock_guard<std::mutex> lock(m_mutex);
    if (!m_db || !m_stmtPrune || maxAgeDays <= 0) return 0;

    m_stmtPrune->reset();
    m_stmtPrune->bind(1, pruneCutoffTimestamp(now(), maxAgeDays));
    m_stmtPrune->step();
    const int64_t changes = m_db->changes();
    deleteOrphanedDetail();
    return static_cast<size_t>(std::max<int64_t>(0, changes));
}

size_t WaveformDatabase::enforceSizeLimit(size_t maxSizeMB) {
    std::lock_guard<std::mutex> lock(m_mutex);
    if (!m_db || maxSizeMB == 0) return 0;

    const int64_t maxSizeBytes = bytesFromMegabytes(static_cast<int64_t>(maxSizeMB));
    const int64_t waveformSize = scalar("SELECT COALESCE(SUM(size_bytes), 0) FROM waveforms");
    int64_t detailSize = scalar("SELECT COALESCE(SUM(size_bytes), 0) FROM waveform_detail");
    if (waveformSize + detailSize <= maxSizeBytes) return 0;

    // Deletes the `count` least recently used rows of `table`
    auto evictOldest = [this](const std::string& table, int64_t count) -> size_t {
        if (count <= 0) return 0;
        const auto statement = m_db->prepare("DELETE FROM " + table + " WHERE cache_key IN (SELECT cache_key FROM " + table +
                                             " ORDER BY accessed_at ASC LIMIT ?)");
        if (!statement) return 0;
        statement.value()->bind(1, count);
        statement.value()->step();
        return static_cast<size_t>(std::max<int64_t>(0, m_db->changes()));
    };

    // Detail first: shrink it by the excess, all of it if need be
    size_t removed = 0;
    if (detailSize > 0) {
        const int64_t excess = waveformSize + detailSize - maxSizeBytes;
        const int64_t detailCount = scalar("SELECT COUNT(*) FROM waveform_detail");
        removed += evictOldest("waveform_detail", evictionCount(detailSize, std::max<int64_t>(0, detailSize - excess), detailCount));
        detailSize = scalar("SELECT COALESCE(SUM(size_bytes), 0) FROM waveform_detail");
    }

    // Then waveforms, proportionally: see evictionCount
    if (waveformSize + detailSize > maxSizeBytes) {
        const int64_t entryCount = scalar("SELECT COUNT(*) FROM waveforms");
        removed += evictOldest("waveforms", evictionCount(waveformSize, std::max<int64_t>(0, maxSizeBytes - detailSize), entryCount));
        deleteOrphanedDetail();
    }
    return removed;
}

WaveformDatabase::CacheStats WaveformDatabase::getStats() const {
    std::lock_guard<std::mutex> lock(m_mutex);
    CacheStats stats;
    if (!m_db) return stats;

    stats.detailCount = static_cast<size_t>(scalar("SELECT COUNT(*) FROM waveform_detail"));
    const size_t detailBytes = static_cast<size_t>(scalar("SELECT COALESCE(SUM(size_bytes), 0) FROM waveform_detail"));

    if (const auto count = m_db->prepare("SELECT COUNT(*), COALESCE(SUM(size_bytes), 0) FROM waveforms");
        count && isRow(count.value()->step())) {
        stats.entryCount = static_cast<size_t>(count.value()->integer(0));
        stats.totalSizeBytes = static_cast<size_t>(count.value()->integer(1)) + detailBytes;
    }
    if (const auto oldest = m_db->prepare("SELECT MIN(accessed_at) FROM waveforms");
        oldest && isRow(oldest.value()->step()) && !oldest.value()->isNull(0)) {
        stats.oldestAccessDays = daysSince(now(), oldest.value()->integer(0));
    }
    return stats;
}

JL_COMPONENT_END
