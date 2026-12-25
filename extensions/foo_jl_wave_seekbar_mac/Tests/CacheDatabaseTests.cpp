//
//  CacheDatabaseTests.cpp
//  foo_jl_wave_seekbar_mac
//
//  The waveform cache's database on real SQLite files in a temporary folder:
//  what the size limit removes, failures at launch, databases of older
//  releases, and use from several threads. Standalone: no SDK, no Xcode.
//
// TEST_DEPS: src/Core/WaveformData.cpp src/Core/TrackFeatureCodec.cpp src/Core/TrackFeatureAnalyzer.cpp
// TEST_LIBS: -framework Accelerate -lsqlite3 -lz
//

#include "TestSupport.h"
#include "../src/Core/CacheDatabase.h"

#include <sys/stat.h>
#include <unistd.h>
#include <atomic>
#include <chrono>
#include <cstdlib>
#include <ctime>
#include <fstream>
#include <functional>
#include <thread>
#include <vector>

using namespace waveseek;

namespace {

constexpr int64_t kMB = 1024 * 1024;

std::string g_folder;

std::string newPath() {
    static int number = 0;
    return g_folder + "/" + std::to_string(++number) + ".db";
}

WaveformData waveform(float level = 0.5f) {
    WaveformData w;
    w.channelCount = 1;
    w.sampleRate = 1000;
    w.duration = 1.0;
    w.blockFrames = 100;
    w.hopFrames = 100;
    w.blockMin[0].assign(10, -level);
    w.blockMax[0].assign(10, level);
    w.blockRms[0].assign(10, level / 2);
    w.hopKms[0].assign(10, 0.1f);
    w.hopKmsSum.assign(10, 0.1f);
    w.hopMs[0].assign(10, 0.1f);
    for (auto& band : w.hopBand) band.assign(10, 0.1f);
    return w;
}

WaveformDetail detail() {
    WaveformDetail d;
    d.channelCount = 1;
    d.sampleRate = 1000;
    d.blockFrames = 10;
    d.frames = 1000;
    d.blockMin[0].assign(100, -5);
    d.blockMax[0].assign(100, 5);
    d.blockRms[0].assign(100, 3);
    return d;
}

const gpu::TrackFeatures& features() {
    static const gpu::TrackFeatures made = [] {
        using namespace gpu;
        TrackFeatures f;
        f.fineCount = 180;
        f.duration = 3.0;
        f.segmentCount = 1;
        f.track.assign(kTrackRows * kTrackColumns * 4, 0.25f);
        f.spec.assign(kSpecBands * kTrackColumns, 0.5f);
        f.chroma.assign(kChromaBands * kTrackColumns, 0.0f);
        f.ssm.assign(kSsmSize * kSsmSize, 0.5f);
        f.fineFeat.assign(f.fineCount * 4, 0.1f);
        f.fineSpec.assign(f.fineCount * kFineBands, 9);
        f.segments.assign(kMaxSegments * 4, 0.0f);
        return f;
    }();
    return made;
}

// A plain connection beside the one under test
class Direct {
public:
    explicit Direct(const std::string& path) {
        sqlite3_open(path.c_str(), &m_db);
        sqlite3_busy_timeout(m_db, 5000);
    }
    ~Direct() { sqlite3_close(m_db); }
    bool run(const std::string& sql) { return sqlite3_exec(m_db, sql.c_str(), nullptr, nullptr, nullptr) == SQLITE_OK; }
    // The rows' columns, joined
    std::string text(const std::string& sql) {
        std::string out;
        sqlite3_stmt* stmt = nullptr;
        if (sqlite3_prepare_v2(m_db, sql.c_str(), -1, &stmt, nullptr) != SQLITE_OK) return "error";
        while (sqlite3_step(stmt) == SQLITE_ROW) {
            for (int i = 0; i < sqlite3_column_count(stmt); ++i) {
                const auto* value = reinterpret_cast<const char*>(sqlite3_column_text(stmt, i));
                out += std::string(value ? value : "null") + ";";
            }
        }
        sqlite3_finalize(stmt);
        return out;
    }
    long long number(const std::string& sql) { return std::atoll(text(sql).c_str()); }

private:
    sqlite3* m_db = nullptr;
};

// `count` rows named <prefix>1.. that say they take `size` bytes each, the
// first the oldest, all older than `age` seconds
void addRows(Direct& db, const std::string& table, const std::string& prefix, int count, long long size, long long age) {
    const std::string time = std::to_string((long long)std::time(nullptr) - age - count) + " + i";
    const std::string rows = "WITH RECURSIVE n(i) AS (SELECT 1 UNION ALL SELECT i + 1 FROM n WHERE i < "
                             + std::to_string(count) + ") ";
    const std::string key = "'" + prefix + "' || i, ";
    if (table == "waveforms") {
        db.run(rows + "INSERT INTO waveforms SELECT " + key + "'file:///m/' || i, 0, 1, 1000, 1.0, x'00', "
               + std::to_string(size) + ", 0, " + time + " FROM n");
    } else {
        db.run(rows + "INSERT INTO " + table + " SELECT " + key + "x'00', " + std::to_string(size) + ", " + time + " FROM n");
    }
}

const char* const kOldTables = R"(
    CREATE TABLE IF NOT EXISTS waveforms (cache_key TEXT PRIMARY KEY, path TEXT NOT NULL, subsong INTEGER NOT NULL,
        channels INTEGER NOT NULL, sample_rate INTEGER NOT NULL, duration REAL NOT NULL, data BLOB NOT NULL,
        size_bytes INTEGER NOT NULL, created_at INTEGER NOT NULL, accessed_at INTEGER NOT NULL);
    CREATE INDEX IF NOT EXISTS idx_waveforms_accessed ON waveforms(accessed_at);
    CREATE INDEX IF NOT EXISTS idx_waveforms_path ON waveforms(path, subsong);
    CREATE TABLE IF NOT EXISTS waveform_detail (cache_key TEXT PRIMARY KEY, data BLOB NOT NULL,
        size_bytes INTEGER NOT NULL, accessed_at INTEGER NOT NULL);
    CREATE INDEX IF NOT EXISTS idx_detail_accessed ON waveform_detail(accessed_at);
)";

double secondsFor(const std::function<void()>& work) {
    const auto start = std::chrono::steady_clock::now();
    work();
    return std::chrono::duration<double>(std::chrono::steady_clock::now() - start).count();
}

void testRoundTrip() {
    TEST_CASE("round trip");
    const std::string path = newPath();
    CacheDatabase db;
    CHECK(!db.hasWaveform("a") && !db.getWaveform("a") && !db.storeWaveform("a", "p", 0, waveform()) && !db.getDetail("a")
          && !db.storeFeatures("a", features()) && !db.clear() && db.stats().entryCount == 0
          && db.enforceSizeLimit(1) == 0 && db.prune(1) == 0 && db.entries().empty(), "closed, nothing works or breaks");
    db.upgradeIndexes();
    CHECK(db.open(path) && db.open(path), "opens, twice too");
    CHECK(!db.getWaveform("a") && !db.getDetail("a") && !db.getFeatures("a"), "empty");
    CHECK(db.storeWaveform("a", "file:///m/a", 3, waveform()) && db.storeDetail("a", detail())
          && db.storeFeatures("a", features()), "stores");
    CHECK(!db.storeWaveform("", "p", 0, waveform()) && !db.storeDetail("", detail()) && !db.storeFeatures("", features())
          && !db.getWaveform("") && !db.storeWaveform("b", "p", 0, WaveformData()), "nothing without a key or data");
    db.close();
    CHECK(!db.getWaveform("a"), "closed");
    CHECK(db.open(path), "opens again");
    const auto w = db.getWaveform("a");
    CHECK(db.hasWaveform("a") && w && w->blockCount() == 10 && w->duration == 1.0, "the waveform");
    const auto d = db.getDetail("a");
    CHECK(d && d->blockMin[0] == detail().blockMin[0], "the detail");
    const auto f = db.getFeatures("a");
    CHECK(f && f->fineSpec == features().fineSpec, "the features");
    const auto stats = db.stats();
    CHECK(stats.entryCount == 1 && stats.detailCount == 1 && stats.featureCount == 1 && stats.totalSizeBytes > 0
          && stats.oldestAccessDays >= 0 && stats.oldestAccessDays < 0.01, "the statistics");
    CHECK(db.entries().size() == 1 && db.entries()[0].first == "file:///m/a" && db.entries()[0].second == "a", "the entries");

    CHECK(db.removeWaveform("a") && !db.hasWaveform("a") && !db.getDetail("a") && !db.getFeatures("a"), "removed with all it has");
    db.storeWaveform("a", "p", 0, waveform());
    db.storeDetail("a", detail());
    CHECK(db.clear() && db.stats().entryCount == 0 && db.stats().detailCount == 0, "cleared");
}

void testNewFeaturesStay() {
    TEST_CASE("new features at the limit");
    const std::string path = newPath();
    CacheDatabase db;
    db.open(path);
    Direct direct(path);
    addRows(direct, "waveforms", "t", 1000, 1000, 100);
    addRows(direct, "waveform_detail", "t", 1000, 2 * kMB, 100);
    db.storeWaveform("new", "p", 0, waveform());
    db.storeFeatures("new", features());
    const int64_t total = (int64_t)db.stats().totalSizeBytes;

    CHECK(db.enforceSizeLimit(total) == 0, "within the limit nothing goes");
    CHECK(db.enforceSizeLimit(total - kMB) == 1, "1 MB over takes one row");
    CHECK(db.getFeatures("new").has_value(), "the new features stay");
    CHECK(direct.number("SELECT COUNT(*) FROM waveform_detail WHERE cache_key = 't1'") == 0, "the oldest detail went");
    CHECK(direct.number("SELECT COUNT(*) FROM waveforms") == 1001, "every waveform stays");
    CHECK(db.enforceSizeLimit(total - kMB) == 0, "and it is enough");
}

void testFeaturesGather() {
    TEST_CASE("fifty tracks at the limit");
    const std::string path = newPath();
    CacheDatabase db;
    db.open(path);
    Direct direct(path);
    addRows(direct, "waveforms", "t", 1000, 1000, 100);
    addRows(direct, "waveform_detail", "t", 1000, 2 * kMB, 100);
    const int64_t limit = (int64_t)db.stats().totalSizeBytes;
    for (int i = 0; i < 50; ++i) {
        const std::string key = "new" + std::to_string(i);
        db.storeWaveform(key, "p", 0, waveform());
        db.storeFeatures(key, features());
        db.storeDetail(key, detail());
        db.enforceSizeLimit(limit, key);
    }
    CHECK(direct.number("SELECT COUNT(*) FROM waveform_features") == 50, "all fifty features");
    CHECK(direct.number("SELECT COUNT(*) FROM waveform_detail WHERE cache_key LIKE 'new%'") == 50, "and their detail");
    CHECK((int64_t)db.stats().totalSizeBytes <= limit, "within the limit");
}

void testOneList() {
    TEST_CASE("one list by age");
    const std::string path = newPath();
    CacheDatabase db;
    db.open(path);
    Direct direct(path);
    addRows(direct, "waveforms", "t", 100, 0, 0);
    addRows(direct, "waveform_features", "t", 20, 100, 1000);     // older than the detail
    addRows(direct, "waveform_detail", "t", 20, 100, 500);
    CHECK(db.enforceSizeLimit(4000 - 2550) == 26, "as many as it takes, over several batches");
    CHECK(direct.number("SELECT COUNT(*) FROM waveform_features") == 0
          && direct.number("SELECT COUNT(*) FROM waveform_detail") == 14
          && direct.number("SELECT COUNT(*) FROM waveform_detail WHERE cache_key IN ('t1','t6')") == 0, "the oldest of both");
}

void testKeptTrack() {
    TEST_CASE("the track just stored");
    const std::string path = newPath();
    CacheDatabase db;
    db.open(path);
    Direct direct(path);
    addRows(direct, "waveforms", "t", 30, 1000, 0);
    addRows(direct, "waveform_detail", "t", 30, 5000, 0);
    addRows(direct, "waveform_features", "t", 30, 5000, 0);
    // One second for all, as rows stored together have
    for (const char* table : { "waveforms", "waveform_detail", "waveform_features" }) {
        direct.run(std::string("UPDATE ") + table + " SET accessed_at = 1000");
    }
    CHECK(db.enforceSizeLimit(40000, "t1") == 58, "everything else optional goes");
    CHECK(direct.text("SELECT cache_key FROM waveform_detail UNION ALL SELECT cache_key FROM waveform_features") == "t1;t1;",
          "its own rows stay");
    CHECK(direct.number("SELECT COUNT(*) FROM waveforms") == 30, "waveforms that fit stay, whatever it takes");
    db.enforceSizeLimit(1, "t1");
    CHECK(direct.text("SELECT cache_key FROM waveforms") == "t1;", "alone at the smallest limit");
    db.enforceSizeLimit(1);
    CHECK(db.stats().entryCount == 0 && db.stats().detailCount == 0 && db.stats().featureCount == 0, "gone without that");
}

void testWaveformsLast() {
    TEST_CASE("waveforms last");
    const std::string path = newPath();
    CacheDatabase db;
    db.open(path);
    Direct direct(path);
    addRows(direct, "waveforms", "t", 100, 1000, 0);
    addRows(direct, "waveform_detail", "t", 100, 1000, 0);
    CHECK(db.enforceSizeLimit(50000) == 151, "all the detail, then half the waveforms and one");
    CHECK(direct.number("SELECT COUNT(*) FROM waveforms") == 49
          && direct.number("SELECT MIN(CAST(substr(cache_key, 2) AS INTEGER)) FROM waveforms") == 52, "the oldest went");
}

void testPrune() {
    TEST_CASE("expired entries");
    const std::string path = newPath();
    CacheDatabase db;
    db.open(path);
    Direct direct(path);
    addRows(direct, "waveforms", "old", 50, 1000, 100000);
    addRows(direct, "waveform_detail", "old", 50, 1000, 0);
    addRows(direct, "waveforms", "new", 5, 1000, 0);
    addRows(direct, "waveform_features", "new", 5, 1000, 100000);
    addRows(direct, "waveform_features", "gone", 5, 1000, 0);
    CHECK(db.prune(std::time(nullptr) - 50000) == 50, "all of them, over several batches");
    CHECK(db.stats().entryCount == 5 && db.stats().detailCount == 0 && db.stats().featureCount == 5, "with their detail");
}

void testRemoveKeys() {
    TEST_CASE("chosen entries");
    const std::string path = newPath();
    CacheDatabase db;
    db.open(path);
    Direct direct(path);
    addRows(direct, "waveforms", "t", 10, 1000, 0);
    addRows(direct, "waveform_detail", "t", 10, 100, 0);
    addRows(direct, "waveform_features", "t", 10, 10, 0);
    const auto removed = db.removeKeys({ "t1", "t2", "none" });
    CHECK(removed.entriesRemoved == 2 && removed.bytesRemoved == 2220, "counted");
    CHECK(db.stats().entryCount == 8 && db.stats().detailCount == 8 && db.stats().featureCount == 8, "removed");
}

void testOlderDatabase() {
    TEST_CASE("a database of an older release");
    const std::string path = newPath();
    Direct direct(path);
    direct.run("PRAGMA journal_mode=WAL");
    direct.run(kOldTables);
    addRows(direct, "waveforms", "t", 40, 1000, 100);
    addRows(direct, "waveform_detail", "t", 40, 1000, 100);
    const char* const rows = "SELECT * FROM waveforms UNION ALL SELECT cache_key, data, size_bytes, accessed_at, 0,0,0,0,0,0 "
                             "FROM waveform_detail ORDER BY 1";
    const std::string before = direct.text(rows);

    CacheDatabase db;
    CHECK(db.open(path), "opens");
    db.upgradeIndexes();
    for (const char* index : { "idx_waveforms_accessed", "idx_detail_accessed", "idx_features_accessed" }) {
        CHECK(direct.text(std::string("SELECT name FROM pragma_index_info('") + index + "')") == "accessed_at;size_bytes;",
              "the index holds the sizes");
    }
    CHECK(direct.text(rows) == before, "every row as it was");
    for (const char* table : { "waveforms", "waveform_detail", "waveform_features" }) {
        const std::string plan = direct.text(std::string("EXPLAIN QUERY PLAN SELECT COALESCE(SUM(size_bytes), 0) FROM ") + table);
        CHECK(plan.find("COVERING INDEX") != std::string::npos, "the sum reads the index only");
    }
    const std::string plan = direct.text(
        "EXPLAIN QUERY PLAN SELECT 0, rowid, size_bytes, accessed_at FROM waveform_detail WHERE rowid IS NOT "
        "(SELECT rowid FROM waveform_detail WHERE cache_key = 'x') UNION ALL SELECT 1, rowid, size_bytes, accessed_at "
        "FROM waveform_features WHERE rowid IS NOT (SELECT rowid FROM waveform_features WHERE cache_key = 'x') "
        "ORDER BY 4 LIMIT 8");
    CHECK(plan.find("TEMP B-TREE") == std::string::npos && plan.find("SCAN waveform_detail USING COVERING INDEX") != std::string::npos,
          "so does the walk from the oldest");

    db.storeWaveform("new", "p", 0, waveform());
    db.storeFeatures("new", features());
    db.close();
    const std::string schema = direct.text("SELECT sql FROM sqlite_master ORDER BY name");
    CHECK(direct.run(kOldTables) && direct.text("SELECT sql FROM sqlite_master ORDER BY name") == schema,
          "the older release finds its indexes and builds none");
    CHECK(direct.run("DELETE FROM waveforms WHERE cache_key IN (SELECT cache_key FROM waveforms ORDER BY accessed_at ASC LIMIT 1)")
          && direct.number("SELECT COUNT(*) FROM waveforms WHERE cache_key = 't1'") == 0, "and evicts with them");
    CHECK(direct.text("PRAGMA integrity_check") == "ok;", "a sound file");
}

void testLimitUpgrades() {
    TEST_CASE("the size limit before the upgrade");
    const std::string path = newPath();
    Direct direct(path);
    direct.run(kOldTables);
    addRows(direct, "waveforms", "t", 40, 1000, 100);
    addRows(direct, "waveform_detail", "t", 40, 1000, 100);
    CacheDatabase db;
    db.open(path);
    CHECK(db.enforceSizeLimit(75000) == 5, "works");
    CHECK(direct.number("SELECT COUNT(*) FROM pragma_index_info('idx_detail_accessed')") == 2, "and upgrades first");
}

void testFailedOpen() {
    TEST_CASE("a file that is no database");
    const std::string path = newPath();
    std::ofstream(path) << std::string(5000, 'x');
    CacheDatabase db;
    std::string error;
    // Used to wait for its own lock for ever; main's alarm ends that
    CHECK(!db.open(path, &error) && !error.empty(), "fails and says why");
    CHECK(!db.getWaveform("a") && !db.storeWaveform("a", "p", 0, waveform()), "and stays closed");
    CHECK(!db.open(g_folder, &error) && !db.open(g_folder + "/none/a.db", &error), "nor a folder, nor a missing one");
    CHECK(db.open(newPath()), "another file opens afterwards");
}

void testLockedAtLaunch() {
    TEST_CASE("locked while opening");
    const std::string path = newPath();
    Direct direct(path);
    direct.run("PRAGMA journal_mode=WAL");
    CacheDatabase db;
    direct.run("BEGIN IMMEDIATE");
    CHECK(!db.open(path), "a new file can't get its tables");
    direct.run("COMMIT");
    direct.run(kOldTables);
    addRows(direct, "waveforms", "t", 5, 1000, 0);
    direct.run("BEGIN IMMEDIATE");
    CHECK(db.open(path), "an older one works without its new table");
    direct.run("COMMIT");
    CHECK(direct.text("SELECT name FROM sqlite_master WHERE name = 'waveform_features'").empty(), "not made");
    CHECK(db.storeWaveform("a", "p", 0, waveform()) && db.storeFeatures("a", features()) && db.getFeatures("a"),
          "features are kept until quit");
    CHECK(db.stats().entryCount == 6 && db.stats().featureCount == 1, "and counted");
    db.enforceSizeLimit(1000);
    CHECK(db.stats().featureCount == 0, "and evicted");
    db.close();
    CHECK(db.open(path) && direct.text("SELECT name FROM sqlite_master WHERE name = 'waveform_features'") == "waveform_features;",
          "made at the next launch");
}

void testReadOnly() {
    TEST_CASE("a file that can't be written");
    const std::string path = newPath();
    {
        Direct direct(path);
        direct.run(kOldTables);
        addRows(direct, "waveforms", "t", 5, 1000, 0);
    }
    chmod(path.c_str(), 0444);
    CacheDatabase db;
    const bool opened = db.open(path);
    CHECK(!opened || db.stats().entryCount == 5, "read, or refused");
    db.storeWaveform("a", "p", 0, waveform());
    db.upgradeIndexes();
    db.enforceSizeLimit(1);
    CHECK(!opened || db.stats().entryCount == 5, "and left as it is");
}

void testBusy() {
    TEST_CASE("busy while running");
    const std::string path = newPath();
    CacheDatabase db;
    db.open(path);
    db.storeWaveform("a", "p", 0, waveform());
    Direct direct(path);
    direct.run("BEGIN IMMEDIATE");      // as the index build does
    bool read = false, stored = true;
    const double seconds = secondsFor([&] {
        read = db.getWaveform("a").has_value();
        stored = db.storeWaveform("b", "p", 0, waveform());
    });
    CHECK(read, "the main thread reads on");
    CHECK(!stored && seconds < 0.5, "and doesn't wait to write");
    direct.run("COMMIT");
    CHECK(db.storeWaveform("b", "p", 0, waveform(), true) && db.hasWaveform("b"), "it is written later");
}

void testLogStaysSmall() {
    TEST_CASE("the write-ahead log");
    const std::string path = newPath();
    CacheDatabase db;
    db.open(path);
    db.storeWaveform("a", "p", 0, waveform());
    Direct direct(path);
    // A hit, then a large write, over and over; the features here pack small,
    // so the write is a row of 330 KB made directly
    for (int i = 0; i < 100; ++i) {
        db.hasWaveform("a");
        db.getWaveform("a");
        direct.run("INSERT INTO waveform_features VALUES ('k" + std::to_string(i) + "', randomblob(330000), 330000, 1)");
    }
    struct stat st = {};
    stat((path + "-wal").c_str(), &st);
    CHECK(st.st_size > 0 && st.st_size < 12 * kMB, "is emptied again while the cache is read");
}

void testThreads() {
    TEST_CASE("several threads");
    const std::string path = newPath();
    {
        Direct direct(path);
        direct.run("PRAGMA journal_mode=WAL");
        direct.run(kOldTables);
        addRows(direct, "waveforms", "t", 300, 1000, 100);
        addRows(direct, "waveform_detail", "t", 300, 20000, 100);
        direct.run("UPDATE waveform_detail SET data = randomblob(20000)");
    }
    CacheDatabase db;
    db.open(path);
    db.storeWaveform("a", "p", 0, waveform());
    std::atomic<bool> stop{false};
    std::atomic<int> missed{0};
    std::vector<std::thread> threads;
    threads.emplace_back([&] {
        db.upgradeIndexes();
        db.prune(1);
        while (!stop) db.enforceSizeLimit(3000000, "a");
    });
    threads.emplace_back([&] {
        for (int i = 0; !stop; ++i) {
            const std::string key = "d" + std::to_string(i % 20);
            db.storeWaveform(key, "p", 0, waveform(), true);
            db.storeFeatures(key, features());
            db.storeDetail(key, detail());
            db.getFeatures(key);
            db.getDetail(key);
        }
    });
    threads.emplace_back([&] {
        while (!stop) {
            db.removeKeys({ "d3", "d4" });
            db.entries();
            db.stats();
        }
    });
    for (int i = 0; i < 300; ++i) {
        if (!db.getWaveform("a")) ++missed;
        db.storeWaveform("m" + std::to_string(i % 10), "p", 0, waveform());
        std::this_thread::sleep_for(std::chrono::milliseconds(1));
    }
    CHECK(missed == 0, "the main thread always gets its waveform");
    db.close();     // with everything still running, as at quit
    std::this_thread::sleep_for(std::chrono::milliseconds(20));
    stop = true;
    for (std::thread& thread : threads) thread.join();
    CHECK(!db.getWaveform("a"), "closed");
    Direct direct(path);
    CHECK(direct.text("PRAGMA integrity_check") == "ok;", "a sound file");
}

void testQuitDuringBuild() {
    TEST_CASE("quitting while the indexes are built");
    const std::string path = newPath();
    {
        Direct direct(path);
        direct.run("PRAGMA journal_mode=WAL");
        direct.run(kOldTables);
        addRows(direct, "waveforms", "t", 200000, 1000, 100);
    }
    CacheDatabase db;
    db.open(path);
    std::thread build([&] { db.upgradeIndexes(); });
    std::this_thread::sleep_for(std::chrono::milliseconds(5));
    db.close();
    build.join();
    // Built or not, never half
    Direct direct(path);
    const long long columns = direct.number("SELECT COUNT(*) FROM pragma_index_info('idx_waveforms_accessed')");
    CHECK(columns == 1 || columns == 2, "the old index or the new one");
    CHECK(direct.text("PRAGMA integrity_check") == "ok;", "a sound file");
}

}  // namespace

int main() {
    alarm(300);     // a deadlock fails the run instead of hanging it
    const char* base = std::getenv("TMPDIR");
    std::string folder = std::string(base ? base : "/tmp") + "/CacheDatabaseTests.XXXXXX";
    if (!mkdtemp(folder.data())) {
        printf("FAIL no temporary folder\n");
        return 1;
    }
    g_folder = folder;
    testRoundTrip();
    testNewFeaturesStay();
    testFeaturesGather();
    testOneList();
    testKeptTrack();
    testWaveformsLast();
    testPrune();
    testRemoveKeys();
    testOlderDatabase();
    testLimitUpgrades();
    testFailedOpen();
    testLockedAtLaunch();
    testReadOnly();
    testBusy();
    testLogStaysSmall();
    testThreads();
    testQuitDuringBuild();
    const int result = testsupport::summarize("CacheDatabase");
    std::system(("rm -rf '" + g_folder + "'").c_str());
    return result;
}
