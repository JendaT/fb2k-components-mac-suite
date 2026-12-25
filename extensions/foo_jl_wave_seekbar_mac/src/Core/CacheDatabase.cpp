//
//  CacheDatabase.cpp
//  foo_wave_seekbar_mac
//

#include "CacheDatabase.h"
#include "CachePolicy.h"
#include "TrackFeatureCodec.h"
#include <algorithm>
#include <chrono>
#include <ctime>
#include <thread>

namespace waveseek {

namespace {

// A write transaction elsewhere (another copy of the app closing) is waited
// for while opening only. Later the main thread may be the one waiting.
constexpr int kOpenTimeoutMs = 1000;
constexpr int kBuildTimeoutMs = 5000;

// Rows removed under one hold of the lock (about 1.5 MB each at worst), and
// the pause that lets the main thread have it in between
constexpr int kRowsPerBatch = 4;
constexpr std::chrono::milliseconds kBatchPause{2};

// The indexes hold size_bytes as well: the sums and the walk from the oldest
// entry then never touch the rows, whose sizes lie behind the blobs. Older
// releases made them on accessed_at alone, under the same names, which they
// keep using; upgradeIndexes replaces those.
const char* const kTablesSql = R"(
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
    CREATE INDEX IF NOT EXISTS idx_waveforms_accessed ON waveforms(accessed_at, size_bytes);
    CREATE INDEX IF NOT EXISTS idx_waveforms_path ON waveforms(path, subsong);

    CREATE TABLE IF NOT EXISTS waveform_detail (
        cache_key TEXT PRIMARY KEY,
        data BLOB NOT NULL,
        size_bytes INTEGER NOT NULL,
        accessed_at INTEGER NOT NULL
    );
    CREATE INDEX IF NOT EXISTS idx_detail_accessed ON waveform_detail(accessed_at, size_bytes);
)";

const char* const kFeaturesSql = R"(
    CREATE TABLE IF NOT EXISTS waveform_features (
        cache_key TEXT PRIMARY KEY,
        data BLOB NOT NULL,
        size_bytes INTEGER NOT NULL,
        accessed_at INTEGER NOT NULL
    );
    CREATE INDEX IF NOT EXISTS idx_features_accessed ON waveform_features(accessed_at, size_bytes);
)";

// When the file can't take the new table (disk full, read-only): one that
// lasts until quit, so nothing else has to know
const char* const kSessionFeaturesSql = R"(
    CREATE TEMP TABLE IF NOT EXISTS waveform_features (
        cache_key TEXT PRIMARY KEY,
        data BLOB NOT NULL,
        size_bytes INTEGER NOT NULL,
        accessed_at INTEGER NOT NULL
    );
    CREATE INDEX IF NOT EXISTS temp.idx_features_accessed ON waveform_features(accessed_at, size_bytes);
)";

sqlite3_int64 now() {
    return static_cast<sqlite3_int64>(std::time(nullptr));
}

void bindText(sqlite3_stmt* stmt, int index, const std::string& text) {
    sqlite3_bind_text(stmt, index, text.c_str(), -1, SQLITE_STATIC);
}

// A prepared statement in use. Left on a row it would keep its read
// transaction open, and the write-ahead log could never be emptied.
class Use {
public:
    explicit Use(sqlite3_stmt* stmt) : m_stmt(stmt) { sqlite3_reset(stmt); }
    ~Use() {
        sqlite3_reset(m_stmt);
        sqlite3_clear_bindings(m_stmt);
    }
    Use(const Use&) = delete;
    Use& operator=(const Use&) = delete;

private:
    sqlite3_stmt* m_stmt;
};

}  // namespace

CacheDatabase::~CacheDatabase() {
    close();
}

bool CacheDatabase::open(const std::string& path, std::string* error) {
    std::lock_guard<std::mutex> lock(m_mutex);
    if (m_db) return true;

    const int rc = sqlite3_open_v2(path.c_str(), &m_db,
                                   SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX, nullptr);
    if (rc != SQLITE_OK) {
        if (error) *error = "Failed to open cache database";
        closeLocked();
        return false;
    }
    m_path = path;
    m_closing = false;
    sqlite3_busy_timeout(m_db, kOpenTimeoutMs);

    // WAL: the main thread reads while another connection writes
    exec("PRAGMA journal_mode=WAL;");
    exec("PRAGMA synchronous=NORMAL;");
    exec("PRAGMA cache_size=-2000;");   // 2 MB

    if (!createTables(error)) {
        closeLocked();
        return false;
    }
    if (!prepareStatements()) {
        if (error) *error = std::string("Failed to read the cache database: ") + sqlite3_errmsg(m_db);
        closeLocked();
        return false;
    }
    sqlite3_busy_timeout(m_db, 0);
    return true;
}

bool CacheDatabase::createTables(std::string* error) {
    char* message = nullptr;
    if (sqlite3_exec(m_db, kTablesSql, nullptr, nullptr, &message) != SQLITE_OK) {
        if (error) *error = std::string("Failed to create tables: ") + (message ? message : "unknown error");
        sqlite3_free(message);
        return false;
    }
    if (!exec(kFeaturesSql) && !exec(kSessionFeaturesSql)) {
        if (error) *error = std::string("Failed to create tables: ") + sqlite3_errmsg(m_db);
        return false;
    }
    return true;
}

bool CacheDatabase::prepareStatements() {
    const std::pair<Statement, const char*> sources[] = {
        { Has, "SELECT 1 FROM waveforms WHERE cache_key = ? LIMIT 1" },
        { Get, "SELECT data FROM waveforms WHERE cache_key = ?" },
        { Store, "INSERT OR REPLACE INTO waveforms "
                 "(cache_key, path, subsong, channels, sample_rate, duration, data, size_bytes, created_at, accessed_at) "
                 "VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)" },
        { Remove, "DELETE FROM waveforms WHERE cache_key = ?" },
        { Touch, "UPDATE waveforms SET accessed_at = ? WHERE cache_key = ?" },
        { Prune, "DELETE FROM waveforms WHERE rowid IN (SELECT rowid FROM waveforms WHERE accessed_at < ? LIMIT ?)" },
        { GetDetail, "SELECT data FROM waveform_detail WHERE cache_key = ?" },
        { StoreDetail, "INSERT OR REPLACE INTO waveform_detail (cache_key, data, size_bytes, accessed_at) "
                       "VALUES (?, ?, ?, ?)" },
        { TouchDetail, "UPDATE waveform_detail SET accessed_at = ? WHERE cache_key = ?" },
        { GetFeatures, "SELECT data FROM waveform_features WHERE cache_key = ?" },
        { StoreFeatures, "INSERT OR REPLACE INTO waveform_features (cache_key, data, size_bytes, accessed_at) "
                         "VALUES (?, ?, ?, ?)" },
        { TouchFeatures, "UPDATE waveform_features SET accessed_at = ? WHERE cache_key = ?" },
    };
    static_assert(std::size(sources) == StatementCount);
    for (const auto& [statement, sql] : sources) {
        if (sqlite3_prepare_v2(m_db, sql, -1, &m_statements[statement], nullptr) != SQLITE_OK) return false;
    }
    return true;
}

void CacheDatabase::resetStatements() {
    for (sqlite3_stmt* stmt : m_statements) {
        if (stmt) sqlite3_reset(stmt);
    }
}

void CacheDatabase::close() {
    m_closing = true;
    std::lock_guard<std::mutex> lock(m_mutex);
    closeLocked();
}

void CacheDatabase::closeLocked() {
    for (sqlite3_stmt*& stmt : m_statements) {
        sqlite3_finalize(stmt);
        stmt = nullptr;
    }
    sqlite3_close(m_db);
    m_db = nullptr;
}

// --- Entries ---------------------------------------------------------------

bool CacheDatabase::hasWaveform(const std::string& key) const {
    std::lock_guard<std::mutex> lock(m_mutex);
    if (!m_db || key.empty()) return false;
    Use use(m_statements[Has]);
    bindText(m_statements[Has], 1, key);
    return sqlite3_step(m_statements[Has]) == SQLITE_ROW;
}

std::vector<uint8_t> CacheDatabase::readBlob(sqlite3_stmt* get, const std::string& key) const {
    std::vector<uint8_t> packed;
    Use use(get);
    bindText(get, 1, key);
    if (sqlite3_step(get) == SQLITE_ROW) {
        const auto* blob = static_cast<const uint8_t*>(sqlite3_column_blob(get, 0));
        const int size = sqlite3_column_bytes(get, 0);
        if (blob && size > 0) packed.assign(blob, blob + size);
    }
    return packed;
}

void CacheDatabase::touch(sqlite3_stmt* stmt, const std::string& key) const {
    Use use(stmt);
    sqlite3_bind_int64(stmt, 1, now());
    bindText(stmt, 2, key);
    sqlite3_step(stmt);
}

std::optional<WaveformData> CacheDatabase::getWaveform(const std::string& key) const {
    std::vector<uint8_t> packed;
    {
        std::lock_guard<std::mutex> lock(m_mutex);
        if (!m_db || key.empty()) return std::nullopt;
        packed = readBlob(m_statements[Get], key);
        if (!packed.empty()) touch(m_statements[Touch], key);
    }
    if (packed.empty()) return std::nullopt;
    return WaveformData::decompress(packed.data(), packed.size());
}

bool CacheDatabase::storeWaveform(const std::string& key, const std::string& path, uint32_t subsong,
                                  const WaveformData& waveform, bool wait) {
    if (key.empty()) return false;
    const std::vector<uint8_t> packed = waveform.compress();
    if (packed.empty()) return false;

    std::unique_lock<std::mutex> slow(m_slowMutex, std::defer_lock);
    if (wait) slow.lock();
    std::lock_guard<std::mutex> lock(m_mutex);
    if (!m_db) return false;
    sqlite3_stmt* stmt = m_statements[Store];
    const sqlite3_int64 time = now();
    Use use(stmt);
    bindText(stmt, 1, key);
    bindText(stmt, 2, path);
    sqlite3_bind_int(stmt, 3, static_cast<int>(subsong));
    sqlite3_bind_int(stmt, 4, static_cast<int>(waveform.channelCount));
    sqlite3_bind_int(stmt, 5, static_cast<int>(waveform.sampleRate));
    sqlite3_bind_double(stmt, 6, waveform.duration);
    sqlite3_bind_blob(stmt, 7, packed.data(), static_cast<int>(packed.size()), SQLITE_STATIC);
    sqlite3_bind_int64(stmt, 8, static_cast<sqlite3_int64>(packed.size()));
    sqlite3_bind_int64(stmt, 9, time);
    sqlite3_bind_int64(stmt, 10, time);
    return sqlite3_step(stmt) == SQLITE_DONE;
}

bool CacheDatabase::storeBlob(sqlite3_stmt* store, const std::string& key, const std::vector<uint8_t>& packed) {
    Use use(store);
    bindText(store, 1, key);
    sqlite3_bind_blob(store, 2, packed.data(), static_cast<int>(packed.size()), SQLITE_STATIC);
    sqlite3_bind_int64(store, 3, static_cast<sqlite3_int64>(packed.size()));
    sqlite3_bind_int64(store, 4, now());
    return sqlite3_step(store) == SQLITE_DONE;
}

std::optional<WaveformDetail> CacheDatabase::getDetail(const std::string& key) const {
    std::vector<uint8_t> packed;
    {
        std::lock_guard<std::mutex> lock(m_mutex);
        if (!m_db || key.empty()) return std::nullopt;
        packed = readBlob(m_statements[GetDetail], key);
        if (!packed.empty()) touch(m_statements[TouchDetail], key);
    }
    if (packed.empty()) return std::nullopt;
    return WaveformDetail::decompress(packed.data(), packed.size());
}

bool CacheDatabase::storeDetail(const std::string& key, const WaveformDetail& detail) {
    if (key.empty()) return false;
    const std::vector<uint8_t> packed = detail.compress();
    if (packed.empty()) return false;
    std::lock_guard<std::mutex> slow(m_slowMutex);
    std::lock_guard<std::mutex> lock(m_mutex);
    return m_db && storeBlob(m_statements[StoreDetail], key, packed);
}

std::optional<gpu::TrackFeatures> CacheDatabase::getFeatures(const std::string& key) const {
    std::vector<uint8_t> packed;
    {
        std::lock_guard<std::mutex> lock(m_mutex);
        if (!m_db || key.empty()) return std::nullopt;
        packed = readBlob(m_statements[GetFeatures], key);
        if (!packed.empty()) touch(m_statements[TouchFeatures], key);
    }
    if (packed.empty()) return std::nullopt;
    return gpu::decodeFeatures(packed.data(), packed.size());
}

bool CacheDatabase::storeFeatures(const std::string& key, const gpu::TrackFeatures& features) {
    if (key.empty()) return false;
    const std::vector<uint8_t> packed = gpu::encodeFeatures(features);
    if (packed.empty()) return false;
    std::lock_guard<std::mutex> slow(m_slowMutex);
    std::lock_guard<std::mutex> lock(m_mutex);
    return m_db && storeBlob(m_statements[StoreFeatures], key, packed);
}

sqlite3_int64 CacheDatabase::scalar(const char* sql) const {
    sqlite3_stmt* stmt = nullptr;
    sqlite3_int64 value = 0;
    if (sqlite3_prepare_v2(m_db, sql, -1, &stmt, nullptr) == SQLITE_OK) {
        if (sqlite3_step(stmt) == SQLITE_ROW) value = sqlite3_column_int64(stmt, 0);
        sqlite3_finalize(stmt);
    }
    return value;
}

void CacheDatabase::deleteOrphans() {
    exec("DELETE FROM waveform_detail WHERE cache_key NOT IN (SELECT cache_key FROM waveforms);"
         "DELETE FROM waveform_features WHERE cache_key NOT IN (SELECT cache_key FROM waveforms);");
}

bool CacheDatabase::removeWaveform(const std::string& key) {
    std::lock_guard<std::mutex> lock(m_mutex);
    if (!m_db || key.empty()) return false;
    bool success = false;
    {
        Use use(m_statements[Remove]);
        bindText(m_statements[Remove], 1, key);
        success = sqlite3_step(m_statements[Remove]) == SQLITE_DONE;
    }
    deleteOrphans();
    return success;
}

bool CacheDatabase::clear() {
    std::lock_guard<std::mutex> slow(m_slowMutex);
    std::lock_guard<std::mutex> lock(m_mutex);
    if (!m_db) return false;
    if (!exec("DELETE FROM waveforms; DELETE FROM waveform_detail; DELETE FROM waveform_features;")) return false;
    // Vacuum to reclaim space (it fails while a lookup is left on a row)
    resetStatements();
    exec("VACUUM");
    return true;
}

// --- Upkeep ----------------------------------------------------------------

void CacheDatabase::upgradeIndexes() {
    std::lock_guard<std::mutex> slow(m_slowMutex);
    upgradeIndexesLocked();
}

void CacheDatabase::upgradeIndexesLocked() {
    if (m_indexesChecked) return;
    std::string path;
    {
        std::lock_guard<std::mutex> lock(m_mutex);
        if (!m_db) return;
        path = m_path;
    }
    m_indexesChecked = true;    // a failure is tried again at the next launch

    // On its own connection: the main thread reads on through the build
    sqlite3* db = nullptr;
    if (sqlite3_open_v2(path.c_str(), &db, SQLITE_OPEN_READWRITE | SQLITE_OPEN_FULLMUTEX, nullptr) == SQLITE_OK) {
        sqlite3_busy_timeout(db, kBuildTimeoutMs);
        sqlite3_exec(db, "PRAGMA synchronous=NORMAL;", nullptr, nullptr, nullptr);
        // Quitting stops it: nonzero interrupts, and the transaction is undone
        sqlite3_progress_handler(db, 100, [](void* closing) {
            return static_cast<std::atomic<bool>*>(closing)->load() ? 1 : 0;
        }, &m_closing);

        const std::pair<const char*, const char*> indexes[] = {
            { "idx_waveforms_accessed", "waveforms" },
            { "idx_detail_accessed", "waveform_detail" },
            { "idx_features_accessed", "waveform_features" },
        };
        for (const auto& [index, table] : indexes) {
            const std::string name = index;
            sqlite3_stmt* columns = nullptr;
            int count = 0;
            if (sqlite3_prepare_v2(db, ("PRAGMA index_info(" + name + ")").c_str(), -1, &columns, nullptr) == SQLITE_OK) {
                while (sqlite3_step(columns) == SQLITE_ROW) ++count;
            }
            sqlite3_finalize(columns);
            if (count != 1) continue;   // current already, or no such table

            const std::string sql = "BEGIN IMMEDIATE; DROP INDEX " + name + "; CREATE INDEX " + name + " ON " + table
                                  + "(accessed_at, size_bytes); COMMIT;";
            if (sqlite3_exec(db, sql.c_str(), nullptr, nullptr, nullptr) != SQLITE_OK) {
                if (!sqlite3_get_autocommit(db)) sqlite3_exec(db, "ROLLBACK", nullptr, nullptr, nullptr);
                break;
            }
        }
    }
    sqlite3_close(db);
}

size_t CacheDatabase::prune(int64_t cutoff) {
    std::lock_guard<std::mutex> slow(m_slowMutex);
    size_t removed = 0;
    for (;;) {
        {
            std::lock_guard<std::mutex> lock(m_mutex);
            if (!m_db) return removed;
            int changes = 0;
            {
                Use use(m_statements[Prune]);
                sqlite3_bind_int64(m_statements[Prune], 1, cutoff);
                sqlite3_bind_int(m_statements[Prune], 2, kRowsPerBatch);
                if (sqlite3_step(m_statements[Prune]) == SQLITE_DONE) changes = sqlite3_changes(m_db);
            }
            deleteOrphans();
            if (changes <= 0) return removed;
            removed += static_cast<size_t>(changes);
        }
        std::this_thread::sleep_for(kBatchPause);
    }
}

size_t CacheDatabase::enforceSizeLimit(int64_t maxSizeBytes, const std::string& keepKey) {
    if (maxSizeBytes <= 0) return 0;
    std::lock_guard<std::mutex> slow(m_slowMutex);
    upgradeIndexesLocked();

    sqlite3_int64 waveformSize = 0, excess = 0;
    {
        std::lock_guard<std::mutex> lock(m_mutex);
        if (!m_db) return 0;
        waveformSize = scalar("SELECT COALESCE(SUM(size_bytes), 0) FROM waveforms");
        excess = waveformSize + scalar("SELECT COALESCE(SUM(size_bytes), 0) FROM waveform_detail")
               + scalar("SELECT COALESCE(SUM(size_bytes), 0) FROM waveform_features") - maxSizeBytes;
    }

    // Detail and features. IS NOT also holds when the kept track has no row.
    size_t removed = 0;
    while (excess > 0) {
        {
            std::lock_guard<std::mutex> lock(m_mutex);
            if (!m_db) return removed;
            struct Row { bool features; sqlite3_int64 id, size; };
            std::vector<Row> oldest;
            sqlite3_stmt* walk = nullptr;
            if (sqlite3_prepare_v2(m_db, R"(
                SELECT 0, rowid, size_bytes, accessed_at FROM waveform_detail
                    WHERE rowid IS NOT (SELECT rowid FROM waveform_detail WHERE cache_key = ?1)
                UNION ALL
                SELECT 1, rowid, size_bytes, accessed_at FROM waveform_features
                    WHERE rowid IS NOT (SELECT rowid FROM waveform_features WHERE cache_key = ?1)
                ORDER BY 4 LIMIT ?2
            )", -1, &walk, nullptr) == SQLITE_OK) {
                bindText(walk, 1, keepKey);
                sqlite3_bind_int(walk, 2, kRowsPerBatch);
                sqlite3_int64 left = excess;
                while (left > 0 && sqlite3_step(walk) == SQLITE_ROW) {
                    oldest.push_back({ sqlite3_column_int(walk, 0) == 1, sqlite3_column_int64(walk, 1),
                                       std::max<sqlite3_int64>(0, sqlite3_column_int64(walk, 2)) });
                    left -= oldest.back().size;
                }
            }
            sqlite3_finalize(walk);
            if (oldest.empty()) break;

            if (!exec("BEGIN IMMEDIATE")) break;
            bool ok = true;
            for (const Row& row : oldest) {
                const std::string sql = std::string("DELETE FROM ")
                    + (row.features ? "waveform_features" : "waveform_detail") + " WHERE rowid = " + std::to_string(row.id);
                ok = ok && exec(sql.c_str());
            }
            if (!ok || !exec("COMMIT")) {
                exec("ROLLBACK");
                break;
            }
            for (const Row& row : oldest) excess -= row.size;
            removed += oldest.size();
        }
        if (excess > 0) std::this_thread::sleep_for(kBatchPause);
    }

    // Then waveforms, proportionally: see evictionCount
    if (waveformSize <= maxSizeBytes) return removed;
    std::unique_lock<std::mutex> lock(m_mutex);
    if (!m_db) return removed;
    int64_t count = evictionCount(waveformSize, maxSizeBytes, scalar("SELECT COUNT(*) FROM waveforms"));
    while (m_db && count > 0) {
        sqlite3_stmt* evict = nullptr;
        int changes = 0;
        if (sqlite3_prepare_v2(m_db, R"(
            DELETE FROM waveforms WHERE rowid IN (SELECT rowid FROM waveforms
                WHERE rowid IS NOT (SELECT rowid FROM waveforms WHERE cache_key = ?1) ORDER BY accessed_at LIMIT ?2)
        )", -1, &evict, nullptr) == SQLITE_OK) {
            bindText(evict, 1, keepKey);
            sqlite3_bind_int64(evict, 2, std::min<int64_t>(count, kRowsPerBatch));
            if (sqlite3_step(evict) == SQLITE_DONE) changes = sqlite3_changes(m_db);
        }
        sqlite3_finalize(evict);
        if (changes <= 0) break;
        count -= changes;
        removed += static_cast<size_t>(changes);
        lock.unlock();
        std::this_thread::sleep_for(kBatchPause);
        lock.lock();
    }
    if (m_db) deleteOrphans();
    return removed;
}

std::vector<std::pair<std::string, std::string>> CacheDatabase::entries() const {
    std::vector<std::pair<std::string, std::string>> result;
    std::lock_guard<std::mutex> lock(m_mutex);
    if (!m_db) return result;
    sqlite3_stmt* stmt = nullptr;
    if (sqlite3_prepare_v2(m_db, "SELECT path, cache_key FROM waveforms", -1, &stmt, nullptr) != SQLITE_OK) {
        return result;
    }
    while (sqlite3_step(stmt) == SQLITE_ROW) {
        const auto* path = reinterpret_cast<const char*>(sqlite3_column_text(stmt, 0));
        const auto* key = reinterpret_cast<const char*>(sqlite3_column_text(stmt, 1));
        if (path && key) result.emplace_back(path, key);
    }
    sqlite3_finalize(stmt);
    return result;
}

CacheDatabase::Removed CacheDatabase::removeKeys(const std::vector<std::string>& keys) {
    Removed result;
    if (keys.empty()) return result;
    std::lock_guard<std::mutex> slow(m_slowMutex);
    std::lock_guard<std::mutex> lock(m_mutex);
    if (!m_db) return result;
    sqlite3_stmt* sizeStmt = nullptr;
    if (sqlite3_prepare_v2(m_db, R"(
        SELECT w.size_bytes + COALESCE(d.size_bytes, 0) + COALESCE(f.size_bytes, 0) FROM waveforms w
        LEFT JOIN waveform_detail d ON d.cache_key = w.cache_key
        LEFT JOIN waveform_features f ON f.cache_key = w.cache_key WHERE w.cache_key = ?
    )", -1, &sizeStmt, nullptr) != SQLITE_OK) {
        return result;
    }
    if (!exec("BEGIN IMMEDIATE")) {
        sqlite3_finalize(sizeStmt);
        return result;
    }

    bool ok = true;
    for (const std::string& key : keys) {
        // A row the size limit evicted meanwhile is skipped
        sqlite3_reset(sizeStmt);
        bindText(sizeStmt, 1, key);
        const int rc = sqlite3_step(sizeStmt);
        if (rc == SQLITE_DONE) continue;
        if (rc != SQLITE_ROW) { ok = false; break; }
        const sqlite3_int64 bytes = sqlite3_column_int64(sizeStmt, 0);

        Use use(m_statements[Remove]);
        bindText(m_statements[Remove], 1, key);
        if (sqlite3_step(m_statements[Remove]) != SQLITE_DONE) { ok = false; break; }
        const int changes = sqlite3_changes(m_db);
        if (changes > 0) {
            result.entriesRemoved += static_cast<size_t>(changes);
            result.bytesRemoved += static_cast<size_t>(std::max<sqlite3_int64>(0, bytes));
        }
    }
    sqlite3_finalize(sizeStmt);
    if (ok) deleteOrphans();

    if (!ok || !exec("COMMIT")) {
        exec("ROLLBACK");
        return {};
    }
    // No VACUUM: it rewrites the whole database under the lock, and the main
    // thread reads the cache at every track change. New entries reuse the
    // freed pages.
    return result;
}

CacheDatabase::Stats CacheDatabase::stats() const {
    std::lock_guard<std::mutex> lock(m_mutex);
    Stats stats;
    if (!m_db) return stats;

    stats.entryCount = static_cast<size_t>(scalar("SELECT COUNT(*) FROM waveforms"));
    stats.detailCount = static_cast<size_t>(scalar("SELECT COUNT(*) FROM waveform_detail"));
    stats.featureCount = static_cast<size_t>(scalar("SELECT COUNT(*) FROM waveform_features"));
    stats.totalSizeBytes = static_cast<size_t>(scalar("SELECT COALESCE(SUM(size_bytes), 0) FROM waveforms")
                                             + scalar("SELECT COALESCE(SUM(size_bytes), 0) FROM waveform_detail")
                                             + scalar("SELECT COALESCE(SUM(size_bytes), 0) FROM waveform_features"));
    if (stats.entryCount > 0) {
        stats.oldestAccessDays = daysSince(now(), scalar("SELECT MIN(accessed_at) FROM waveforms"));
    }
    return stats;
}

}  // namespace waveseek
