//
//  WaveformDatabase.cpp
//  foo_wave_seekbar_mac
//

#include "wave_seekbar/WaveformDatabase.h"
#include "wave_seekbar/CachePolicy.h"

#include <algorithm>
#include <chrono>
#include <iterator>
#include <utility>
#include <vector>

JL_COMPONENT_BEGIN(wave_seekbar)

namespace {

// A write transaction elsewhere (another copy of the app closing) is waited
// for while opening only. Later the main thread may be the one waiting.
constexpr const char* kOpenTimeout = "PRAGMA busy_timeout=1000;";
constexpr const char* kNoTimeout = "PRAGMA busy_timeout=0;";
constexpr const char* kBuildTimeout = "PRAGMA busy_timeout=5000;";

// Rows removed under one hold of the lock (about 1.5 MB each at worst)
constexpr int64_t kRowsPerBatch = 4;

// The indexes hold size_bytes as well: the sums and the walk from the oldest
// entry then never touch the rows, whose sizes lie behind the blobs. Older
// releases made them on accessed_at alone, under the same names, which they
// keep using; upgradeIndexes replaces those.
constexpr const char* kTablesSql = R"(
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

constexpr const char* kFeaturesSql = R"(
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
constexpr const char* kSessionFeaturesSql = R"(
    CREATE TEMP TABLE IF NOT EXISTS waveform_features (
        cache_key TEXT PRIMARY KEY,
        data BLOB NOT NULL,
        size_bytes INTEGER NOT NULL,
        accessed_at INTEGER NOT NULL
    );
    CREATE INDEX IF NOT EXISTS temp.idx_features_accessed ON waveform_features(accessed_at, size_bytes);
)";

bool isRow(const Result<bool>& step) { return step && step.value(); }
bool isDone(const Result<bool>& step) { return step && !step.value(); }

// SQLite's own integers of 32 bits, as they have been stored
int64_t asStored(uint32_t value) { return static_cast<int32_t>(value); }

// A prepared statement in use. Left on a row it would keep its read
// transaction open, and the write-ahead log could never be emptied.
class Use {
public:
    explicit Use(Database::Statement& statement) : m_statement(statement) { statement.reset(); }
    ~Use() { m_statement.reset(); }
    Use(const Use&) = delete;
    Use& operator=(const Use&) = delete;

private:
    Database::Statement& m_statement;
};

}  // namespace

std::string cacheKey(const TrackIdentity& track) {
    const std::string input = cacheKeyInput(track.path, track.subsong, track.fileSize, track.fileTimestamp);
    return hexLower(sha256(ByteView(reinterpret_cast<const uint8_t*>(input.data()), input.size())));
}

WaveformDatabase::WaveformDatabase(std::shared_ptr<Clock> clock, std::shared_ptr<Files> files, std::shared_ptr<Log> errors,
                                   std::function<void()> pause)
    : m_clock(std::move(clock)), m_files(std::move(files)), m_errors(std::move(errors)), m_pause(std::move(pause)) {}

WaveformDatabase::~WaveformDatabase() {
    close();
}

int64_t WaveformDatabase::now() const {
    return std::chrono::floor<std::chrono::seconds>(m_clock->wall()).time_since_epoch().count();
}

bool WaveformDatabase::initialize(const std::string& path) {
    std::lock_guard<std::mutex> lock(m_mutex);
    if (m_db) return true;

    auto opened = Database::open(path, Database::Mode::ReadWriteCreate);
    if (!opened) {
        m_errors->line("Failed to open cache database");
        return false;
    }
    m_db = std::move(opened.value());
    m_path = path;
    m_closing = false;
    m_db->execute(kOpenTimeout);

    // WAL: the main thread reads while another connection writes
    m_db->execute("PRAGMA journal_mode=WAL;");
    m_db->execute("PRAGMA synchronous=NORMAL;");
    m_db->execute("PRAGMA cache_size=-2000;");   // 2 MB

    if (!createTables() || !prepareStatements()) {
        closeLocked();
        return false;
    }
    m_db->execute(kNoTimeout);
    return true;
}

bool WaveformDatabase::createTables() {
    Status made = m_db->execute(kTablesSql);
    if (made && !m_db->execute(kFeaturesSql)) made = m_db->execute(kSessionFeaturesSql);
    if (!made) m_errors->line("Failed to create tables: " + made.error().message);
    return static_cast<bool>(made);
}

bool WaveformDatabase::prepareStatements() {
    const std::pair<Prepared, const char*> sources[] = {
        { Has, "SELECT 1 FROM waveforms WHERE cache_key = ? LIMIT 1" },
        { Get, "SELECT data FROM waveforms WHERE cache_key = ?" },
        { Store, "INSERT OR REPLACE INTO waveforms "
                 "(cache_key, path, subsong, channels, sample_rate, duration, data, size_bytes, created_at, accessed_at) "
                 "VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)" },
        { Remove, "DELETE FROM waveforms WHERE cache_key = ?" },
        { Touch, "UPDATE waveforms SET accessed_at = ? WHERE cache_key = ?" },
        { Prune, "DELETE FROM waveforms WHERE rowid IN (SELECT rowid FROM waveforms WHERE accessed_at < ? LIMIT ?)" },
        { GetDetail, "SELECT data FROM waveform_detail WHERE cache_key = ?" },
        { StoreDetail, "INSERT OR REPLACE INTO waveform_detail (cache_key, data, size_bytes, accessed_at) VALUES (?, ?, ?, ?)" },
        { TouchDetail, "UPDATE waveform_detail SET accessed_at = ? WHERE cache_key = ?" },
        { GetFeatures, "SELECT data FROM waveform_features WHERE cache_key = ?" },
        { StoreFeatures, "INSERT OR REPLACE INTO waveform_features (cache_key, data, size_bytes, accessed_at) VALUES (?, ?, ?, ?)" },
        { TouchFeatures, "UPDATE waveform_features SET accessed_at = ? WHERE cache_key = ?" },
    };
    static_assert(std::size(sources) == PreparedCount);
    for (const auto& [statement, sql] : sources) {
        auto prepared = m_db->prepare(sql);
        if (!prepared) {
            m_errors->line("Failed to read the cache database: " + prepared.error().message);
            return false;
        }
        m_statements[statement] = std::move(prepared.value());
    }
    return true;
}

void WaveformDatabase::close() {
    m_closing = true;
    std::lock_guard<std::mutex> lock(m_mutex);
    closeLocked();
}

void WaveformDatabase::closeLocked() {
    for (Statement& statement : m_statements) statement.reset();
    m_db.reset();
}

// --- Entries ---------------------------------------------------------------

bool WaveformDatabase::hasWaveform(const TrackIdentity& track) const {
    const std::string key = cacheKey(track);
    std::lock_guard<std::mutex> lock(m_mutex);
    if (!m_db) return false;
    Use use(*m_statements[Has]);
    m_statements[Has]->bind(1, std::string_view(key));
    return isRow(m_statements[Has]->step());
}

// Marks what it read as used now, unless the database is busy
Bytes WaveformDatabase::readBlob(Prepared get, Prepared touch, const std::string& key) const {
    std::lock_guard<std::mutex> lock(m_mutex);
    if (!m_db) return {};
    Bytes packed;
    {
        Use use(*m_statements[get]);
        m_statements[get]->bind(1, std::string_view(key));
        if (isRow(m_statements[get]->step())) packed = m_statements[get]->blob(0);
    }
    if (packed.empty()) return packed;
    Use use(*m_statements[touch]);
    m_statements[touch]->bind(1, now());
    m_statements[touch]->bind(2, std::string_view(key));
    m_statements[touch]->step();
    return packed;
}

std::optional<WaveformData> WaveformDatabase::getWaveform(const TrackIdentity& track) const {
    const Bytes packed = readBlob(Get, Touch, cacheKey(track));
    if (packed.empty()) return std::nullopt;
    return WaveformData::decompress(packed.data(), packed.size());
}

bool WaveformDatabase::storeWaveform(const TrackIdentity& track, const WaveformData& waveform, bool wait) {
    const std::string key = cacheKey(track);
    const Bytes packed = waveform.compress();
    if (packed.empty()) return false;

    std::unique_lock<std::mutex> slow(m_slowMutex, std::defer_lock);
    if (wait) slow.lock();
    std::lock_guard<std::mutex> lock(m_mutex);
    if (!m_db) return false;
    Database::Statement& store = *m_statements[Store];
    const int64_t at = now();
    Use use(store);
    store.bind(1, std::string_view(key));
    store.bind(2, std::string_view(track.path));
    store.bind(3, asStored(track.subsong));
    store.bind(4, asStored(waveform.channelCount));
    store.bind(5, asStored(waveform.sampleRate));
    store.bind(6, waveform.duration);
    store.bind(7, ByteView(packed));
    store.bind(8, static_cast<int64_t>(packed.size()));
    store.bind(9, at);
    store.bind(10, at);
    return isDone(store.step());
}

bool WaveformDatabase::storeBlob(Prepared statement, const std::string& key, ByteView packed) {
    if (packed.empty()) return false;
    std::lock_guard<std::mutex> slow(m_slowMutex);
    std::lock_guard<std::mutex> lock(m_mutex);
    if (!m_db) return false;
    Database::Statement& store = *m_statements[statement];
    Use use(store);
    store.bind(1, std::string_view(key));
    store.bind(2, packed);
    store.bind(3, static_cast<int64_t>(packed.size()));
    store.bind(4, now());
    return isDone(store.step());
}

std::optional<WaveformDetail> WaveformDatabase::getDetail(const TrackIdentity& track) const {
    const Bytes packed = readBlob(GetDetail, TouchDetail, cacheKey(track));
    if (packed.empty()) return std::nullopt;
    return WaveformDetail::decompress(packed.data(), packed.size());
}

bool WaveformDatabase::storeDetail(const TrackIdentity& track, const WaveformDetail& detail) {
    return storeBlob(StoreDetail, cacheKey(track), detail.compress());
}

Bytes WaveformDatabase::getFeatures(const TrackIdentity& track) const {
    return readBlob(GetFeatures, TouchFeatures, cacheKey(track));
}

bool WaveformDatabase::storeFeatures(const TrackIdentity& track, ByteView packed) {
    return storeBlob(StoreFeatures, cacheKey(track), packed);
}

int64_t WaveformDatabase::scalar(const char* sql) const {
    const auto statement = m_db->prepare(sql);
    return statement && isRow(statement.value()->step()) ? statement.value()->integer(0) : 0;
}

void WaveformDatabase::deleteOrphans() {
    m_db->execute("DELETE FROM waveform_detail WHERE cache_key NOT IN (SELECT cache_key FROM waveforms);"
                  "DELETE FROM waveform_features WHERE cache_key NOT IN (SELECT cache_key FROM waveforms);");
}

bool WaveformDatabase::removeWaveform(const TrackIdentity& track) {
    const std::string key = cacheKey(track);
    std::lock_guard<std::mutex> lock(m_mutex);
    if (!m_db) return false;
    bool success = false;
    {
        Use use(*m_statements[Remove]);
        m_statements[Remove]->bind(1, std::string_view(key));
        success = isDone(m_statements[Remove]->step());
    }
    deleteOrphans();
    return success;
}

bool WaveformDatabase::clearCache() {
    std::lock_guard<std::mutex> slow(m_slowMutex);
    std::lock_guard<std::mutex> lock(m_mutex);
    if (!m_db) return false;
    if (!m_db->execute("DELETE FROM waveforms; DELETE FROM waveform_detail; DELETE FROM waveform_features;")) return false;
    // To reclaim the space
    m_db->execute("VACUUM");
    return true;
}

// --- Upkeep ----------------------------------------------------------------

void WaveformDatabase::upgradeIndexes() {
    std::lock_guard<std::mutex> slow(m_slowMutex);
    upgradeIndexesLocked();
}

void WaveformDatabase::upgradeIndexesLocked() {
    if (m_indexesChecked) return;
    std::string path;
    {
        std::lock_guard<std::mutex> lock(m_mutex);
        if (!m_db) return;
        path = m_path;
    }
    m_indexesChecked = true;    // a failure is tried again at the next launch

    // On its own connection: the main thread reads on through the build
    auto opened = Database::open(path, Database::Mode::ReadWrite);
    if (!opened) return;
    Database& db = *opened.value();
    db.execute(kBuildTimeout);
    db.execute("PRAGMA synchronous=NORMAL;");
    db.interruptWhile(&m_closing);      // quitting

    const std::pair<const char*, const char*> indexes[] = {
        { "idx_waveforms_accessed", "waveforms" },
        { "idx_detail_accessed", "waveform_detail" },
        { "idx_features_accessed", "waveform_features" },
    };
    for (const auto& [index, table] : indexes) {
        const std::string name = index;
        int count = 0;
        if (const auto columns = db.prepare("PRAGMA index_info(" + name + ")")) {
            while (isRow(columns.value()->step())) ++count;
        }
        if (count != 1) continue;   // current already, or no such table

        if (!db.execute("BEGIN IMMEDIATE; DROP INDEX " + name + "; CREATE INDEX " + name + " ON " + table +
                        "(accessed_at, size_bytes); COMMIT;")) {
            db.execute("ROLLBACK");
            return;
        }
    }
}

size_t WaveformDatabase::pruneOldEntries(int maxAgeDays) {
    if (maxAgeDays <= 0) return 0;
    const int64_t cutoff = pruneCutoffTimestamp(now(), maxAgeDays);
    std::lock_guard<std::mutex> slow(m_slowMutex);
    size_t removed = 0;
    for (;;) {
        {
            std::lock_guard<std::mutex> lock(m_mutex);
            if (!m_db) return removed;
            int64_t changes = 0;
            {
                Database::Statement& prune = *m_statements[Prune];
                Use use(prune);
                prune.bind(1, cutoff);
                prune.bind(2, kRowsPerBatch);
                if (isDone(prune.step())) changes = m_db->changes();
            }
            deleteOrphans();
            if (changes <= 0) return removed;
            removed += static_cast<size_t>(changes);
        }
        pause();
    }
}

size_t WaveformDatabase::enforceSizeLimit(int64_t maxSizeBytes, const std::optional<TrackIdentity>& keep) {
    if (maxSizeBytes <= 0) return 0;
    const std::string keepKey = keep ? cacheKey(*keep) : std::string();
    std::lock_guard<std::mutex> slow(m_slowMutex);
    upgradeIndexesLocked();

    int64_t waveformSize = 0, excess = 0;
    {
        std::lock_guard<std::mutex> lock(m_mutex);
        if (!m_db) return 0;
        waveformSize = scalar("SELECT COALESCE(SUM(size_bytes), 0) FROM waveforms");
        excess = waveformSize + scalar("SELECT COALESCE(SUM(size_bytes), 0) FROM waveform_detail") +
                 scalar("SELECT COALESCE(SUM(size_bytes), 0) FROM waveform_features") - maxSizeBytes;
    }

    // Detail and features. IS NOT also holds when the kept track has no row.
    size_t removed = 0;
    while (excess > 0) {
        {
            std::lock_guard<std::mutex> lock(m_mutex);
            if (!m_db) return removed;
            struct Row { bool features; int64_t id, size; };
            std::vector<Row> oldest;
            if (const auto walk = m_db->prepare(R"(
                SELECT 0, rowid, size_bytes, accessed_at FROM waveform_detail
                    WHERE rowid IS NOT (SELECT rowid FROM waveform_detail WHERE cache_key = ?1)
                UNION ALL
                SELECT 1, rowid, size_bytes, accessed_at FROM waveform_features
                    WHERE rowid IS NOT (SELECT rowid FROM waveform_features WHERE cache_key = ?1)
                ORDER BY 4 LIMIT ?2
            )")) {
                Database::Statement& row = *walk.value();
                row.bind(1, std::string_view(keepKey));
                row.bind(2, kRowsPerBatch);
                int64_t left = excess;
                while (left > 0 && isRow(row.step())) {
                    oldest.push_back({ row.integer(0) == 1, row.integer(1), std::max<int64_t>(0, row.integer(2)) });
                    left -= oldest.back().size;
                }
            }
            if (oldest.empty()) break;

            if (!m_db->execute("BEGIN IMMEDIATE")) break;
            bool ok = true;
            for (const Row& row : oldest) {
                ok = ok && m_db->execute(std::string("DELETE FROM ") + (row.features ? "waveform_features" : "waveform_detail") +
                                         " WHERE rowid = " + std::to_string(row.id));
            }
            if (!ok || !m_db->execute("COMMIT")) {
                m_db->execute("ROLLBACK");
                break;
            }
            for (const Row& row : oldest) excess -= row.size;
            removed += oldest.size();
        }
        if (excess > 0) pause();
    }

    // Then waveforms, proportionally: see evictionCount
    if (waveformSize <= maxSizeBytes) return removed;
    std::unique_lock<std::mutex> lock(m_mutex);
    if (!m_db) return removed;
    int64_t count = evictionCount(waveformSize, maxSizeBytes, scalar("SELECT COUNT(*) FROM waveforms"));
    while (m_db && count > 0) {
        int64_t changes = 0;
        if (const auto evict = m_db->prepare(R"(
            DELETE FROM waveforms WHERE rowid IN (SELECT rowid FROM waveforms
                WHERE rowid IS NOT (SELECT rowid FROM waveforms WHERE cache_key = ?1) ORDER BY accessed_at LIMIT ?2)
        )")) {
            evict.value()->bind(1, std::string_view(keepKey));
            evict.value()->bind(2, std::min(count, kRowsPerBatch));
            if (isDone(evict.value()->step())) changes = m_db->changes();
        }
        if (changes <= 0) break;
        count -= changes;
        removed += static_cast<size_t>(changes);
        lock.unlock();
        pause();
        lock.lock();
    }
    if (m_db) deleteOrphans();
    return removed;
}

WaveformDatabase::MissingFilesResult WaveformDatabase::removeMissingFiles(const NativePath& nativePath, path::Style style) {
    // The entries' paths, read under the lock
    std::vector<std::pair<std::string, std::string>> entries;   // path, cache_key
    {
        std::lock_guard<std::mutex> lock(m_mutex);
        if (!m_db) return {};
        const auto stored = m_db->prepare("SELECT path, cache_key FROM waveforms");
        if (!stored) return {};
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
    return removeKeys(missingKeys);
}

WaveformDatabase::MissingFilesResult WaveformDatabase::removeKeys(const std::vector<std::string>& keys) {
    MissingFilesResult result;
    if (keys.empty()) return result;
    std::lock_guard<std::mutex> slow(m_slowMutex);
    std::lock_guard<std::mutex> lock(m_mutex);
    if (!m_db) return result;
    auto prepared = m_db->prepare(R"(
        SELECT w.size_bytes + COALESCE(d.size_bytes, 0) + COALESCE(f.size_bytes, 0) FROM waveforms w
        LEFT JOIN waveform_detail d ON d.cache_key = w.cache_key
        LEFT JOIN waveform_features f ON f.cache_key = w.cache_key WHERE w.cache_key = ?
    )");
    if (!prepared) return result;
    Statement size = std::move(prepared.value());
    if (!m_db->execute("BEGIN IMMEDIATE")) return result;

    bool ok = true;
    for (const std::string& key : keys) {
        // A row the size limit evicted meanwhile is skipped
        size->reset();
        size->bind(1, std::string_view(key));
        const Result<bool> found = size->step();
        if (isDone(found)) continue;
        if (!isRow(found)) { ok = false; break; }
        const int64_t bytes = size->integer(0);

        Use use(*m_statements[Remove]);
        m_statements[Remove]->bind(1, std::string_view(key));
        if (!isDone(m_statements[Remove]->step())) { ok = false; break; }
        const int64_t changes = m_db->changes();
        if (changes > 0) {
            result.entriesRemoved += static_cast<size_t>(changes);
            result.bytesRemoved += static_cast<size_t>(std::max<int64_t>(0, bytes));
        }
    }
    size.reset();
    if (ok) deleteOrphans();

    if (!ok || !m_db->execute("COMMIT")) {
        m_db->execute("ROLLBACK");
        return {};
    }
    // No VACUUM: it rewrites the whole database under the lock, and the main
    // thread reads the cache at every track change. New entries reuse the
    // freed pages.
    return result;
}

WaveformDatabase::CacheStats WaveformDatabase::getStats() const {
    std::lock_guard<std::mutex> lock(m_mutex);
    CacheStats stats;
    if (!m_db) return stats;

    stats.entryCount = static_cast<size_t>(scalar("SELECT COUNT(*) FROM waveforms"));
    stats.detailCount = static_cast<size_t>(scalar("SELECT COUNT(*) FROM waveform_detail"));
    stats.featureCount = static_cast<size_t>(scalar("SELECT COUNT(*) FROM waveform_features"));
    stats.totalSizeBytes = static_cast<size_t>(scalar("SELECT COALESCE(SUM(size_bytes), 0) FROM waveforms") +
                                               scalar("SELECT COALESCE(SUM(size_bytes), 0) FROM waveform_detail") +
                                               scalar("SELECT COALESCE(SUM(size_bytes), 0) FROM waveform_features"));
    if (stats.entryCount > 0) {
        stats.oldestAccessDays = daysSince(now(), scalar("SELECT MIN(accessed_at) FROM waveforms"));
    }
    return stats;
}

JL_COMPONENT_END
