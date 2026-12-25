//
//  WaveformDatabaseUpkeepTests.cpp
//  foo_wave_seekbar_mac
//
//  The cache's upkeep on real files: what the size limit removes, the GPU
//  designs' features, files of older releases, a busy file, and use from
//  several threads.
//

#define _CRT_SECURE_NO_WARNINGS     // getenv
#include "common/tests/Check.h"
#include "common/tests/Fakes.h"
#include "wave_seekbar/WaveformDatabase.h"

#include <atomic>
#include <chrono>
#include <cstdio>
#include <cstdlib>
#include <fstream>
#include <functional>
#include <random>
#include <thread>

using namespace jl;
using namespace jl::wave_seekbar;

namespace {

constexpr int64_t kStart = 1760000000, kMB = 1024 * 1024;

const WaveformData& waveform() {
    static const WaveformData made = [] {
        WaveformData w;
        w.channelCount = 1;
        w.sampleRate = 1000;
        w.duration = 1.0;
        w.blockFrames = 100;
        w.hopFrames = 100;
        w.blockMin[0].assign(10, -0.5f);
        w.blockMax[0].assign(10, 0.5f);
        w.blockRms[0].assign(10, 0.25f);
        w.hopKms[0].assign(10, 0.1f);
        w.hopKmsSum.assign(10, 0.1f);
        w.hopMs[0].assign(10, 0.1f);
        for (auto& band : w.hopBand) band.assign(10, 0.1f);
        return w;
    }();
    return made;
}

const WaveformDetail& detail() {
    static const WaveformDetail made = [] {
        WaveformDetail d;
        d.channelCount = 1;
        d.sampleRate = 1000;
        d.blockFrames = 10;
        d.frames = 1000;
        d.blockMin[0].assign(100, -5);
        d.blockMax[0].assign(100, 5);
        d.blockRms[0].assign(100, 3);
        return d;
    }();
    return made;
}

const Bytes& features() {
    static const Bytes made(5000, 9);
    return made;
}

std::string newPath() {
    const char* folder = std::getenv("TMPDIR");
    if (!folder) folder = std::getenv("TEMP");
    std::random_device random;
    return std::string(folder ? folder : ".") + "/jl-upkeep-" + std::to_string(random()) + std::to_string(random()) + ".db";
}

// A plain connection beside the one under test
class Direct {
public:
    explicit Direct(const std::string& path) {
        auto opened = Database::open(path, Database::Mode::ReadWriteCreate);
        CHECK(opened);
        if (opened) m_db = std::move(opened.value());
        run("PRAGMA busy_timeout=5000");
    }
    bool run(const std::string& sql) { return m_db && m_db->execute(sql); }
    // The first column of every row, joined
    std::string text(const std::string& sql) {
        const auto statement = m_db->prepare(sql);
        if (!statement) return "error";
        std::string out;
        for (;;) {
            const Result<bool> row = statement.value()->step();
            if (!row) return "error";
            if (!row.value()) return out;
            out += statement.value()->text(0) + ";";
        }
    }
    long long number(const std::string& sql) { return std::atoll(text(sql).c_str()); }

private:
    std::unique_ptr<Database> m_db;
};

TrackIdentity song(const std::string& name) { return { "file:///m/" + name, 0, 100, 200 }; }

struct File {
    const std::string path = newPath();
    ~File() {
        for (const char* suffix : { "-journal", "-wal", "-shm", "" }) std::remove((path + suffix).c_str());
    }
};

struct Silent final : Log {
    void line(std::string_view) override {}
};

struct Bench {
    File file;
    std::shared_ptr<ManualClock> clock = std::make_shared<ManualClock>(WallTime(std::chrono::seconds(kStart)));
    std::shared_ptr<Log> errors = std::make_shared<Silent>();
    std::atomic<int> pauses{ 0 };
    std::shared_ptr<MemoryFiles> files = std::make_shared<MemoryFiles>();
    WaveformDatabase cache{ clock, files, errors, [this] {
        ++pauses;
        std::this_thread::sleep_for(std::chrono::milliseconds(2));
    } };
    ~Bench() { cache.close(); }

    bool open() { return cache.initialize(file.path); }
    bool store(const std::string& name) {
        return cache.storeWaveform(song(name), waveform()) && cache.storeFeatures(song(name), features()) &&
               cache.storeDetail(song(name), detail());
    }
    int64_t total() { return static_cast<int64_t>(cache.getStats().totalSizeBytes); }
};

// `count` rows named <prefix>1.. that say they take `size` bytes each, the
// first the oldest, all older than `age` seconds
void addRows(Direct& db, const std::string& table, const std::string& prefix, int count, long long size, long long age) {
    const std::string time = std::to_string(kStart - age - count) + " + i";
    const std::string rows = "WITH RECURSIVE n(i) AS (SELECT 1 UNION ALL SELECT i + 1 FROM n WHERE i < " +
                             std::to_string(count) + ") ";
    const std::string key = "'" + prefix + "' || i, ";
    if (table == "waveforms") {
        CHECK(db.run(rows + "INSERT INTO waveforms SELECT " + key + "'file:///m/' || i, 0, 1, 1000, 1.0, x'00', " +
                     std::to_string(size) + ", 0, " + time + " FROM n"));
    } else {
        CHECK(db.run(rows + "INSERT INTO " + table + " SELECT " + key + "x'00', " + std::to_string(size) + ", " + time + " FROM n"));
    }
}

// What the releases before the features made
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

}  // namespace

TEST(featuresBesideAWaveform) {
    Bench b;
    CHECK(b.open());
    CHECK(b.cache.getFeatures(song("a")).empty());
    CHECK(b.store("a"));
    CHECK(!b.cache.storeFeatures(song("b"), Bytes()));
    for (int opened = 0; opened < 2; ++opened) {
        CHECK(b.cache.getFeatures(song("a")) == features());
        b.cache.close();
        CHECK(b.cache.getFeatures(song("a")).empty());
        CHECK(b.open());
    }
    const auto stats = b.cache.getStats();
    CHECK(stats.entryCount == 1 && stats.detailCount == 1 && stats.featureCount == 1);
    CHECK_EQ(stats.totalSizeBytes, waveform().compress().size() + detail().compress().size() + features().size());
    CHECK(b.cache.removeWaveform(song("a")));
    CHECK(!b.cache.getDetail(song("a")) && b.cache.getFeatures(song("a")).empty());
    CHECK(b.store("a") && b.cache.clearCache());
    CHECK_EQ(b.cache.getStats().featureCount, 0u);
}

TEST(newFeaturesStayAtTheLimit) {
    Bench b;
    CHECK(b.open());
    Direct direct(b.file.path);
    addRows(direct, "waveforms", "t", 1000, 1000, 100);
    addRows(direct, "waveform_detail", "t", 1000, 2 * kMB, 100);
    CHECK(b.cache.storeWaveform(song("new"), waveform()) && b.cache.storeFeatures(song("new"), features()));
    const int64_t total = b.total();

    CHECK_EQ(b.cache.enforceSizeLimit(total), 0u);
    CHECK_EQ(b.cache.enforceSizeLimit(total - kMB), 1u);
    CHECK(!b.cache.getFeatures(song("new")).empty());
    CHECK_EQ(direct.number("SELECT COUNT(*) FROM waveform_detail WHERE cache_key = 't1'"), 0);
    CHECK_EQ(direct.number("SELECT COUNT(*) FROM waveforms"), 1001);
    CHECK_EQ(b.cache.enforceSizeLimit(total - kMB), 0u);
}

TEST(fiftyTracksAtTheLimit) {
    Bench b;
    CHECK(b.open());
    Direct direct(b.file.path);
    addRows(direct, "waveforms", "t", 1000, 1000, 100);
    addRows(direct, "waveform_detail", "t", 1000, 2 * kMB, 100);
    const int64_t limit = b.total();
    for (int i = 0; i < 50; ++i) {
        const std::string name = "new" + std::to_string(i);
        CHECK(b.store(name));
        b.cache.enforceSizeLimit(limit, song(name));
    }
    CHECK_EQ(direct.number("SELECT COUNT(*) FROM waveform_features"), 50);
    CHECK_EQ(direct.number("SELECT COUNT(*) FROM waveform_detail WHERE cache_key NOT LIKE 't%'"), 50);
    CHECK(b.total() <= limit);
}

TEST(detailAndFeaturesAreOneListByAge) {
    Bench b;
    CHECK(b.open());
    Direct direct(b.file.path);
    addRows(direct, "waveforms", "t", 100, 0, 0);
    addRows(direct, "waveform_features", "t", 20, 100, 1000);     // older than the detail
    addRows(direct, "waveform_detail", "t", 20, 100, 500);
    CHECK_EQ(b.cache.enforceSizeLimit(4000 - 2550), 26u);
    CHECK_EQ(b.pauses, 6);                                         // between batches of four
    CHECK_EQ(direct.number("SELECT COUNT(*) FROM waveform_features"), 0);
    CHECK_EQ(direct.number("SELECT COUNT(*) FROM waveform_detail"), 14);
    CHECK_EQ(direct.number("SELECT COUNT(*) FROM waveform_detail WHERE cache_key IN ('t1','t6')"), 0);
}

TEST(theTrackJustStoredStays) {
    Bench b;
    CHECK(b.open());
    Direct direct(b.file.path);
    const std::string kept = cacheKey(song("kept"));
    addRows(direct, "waveforms", "t", 30, 1000, 0);
    addRows(direct, "waveform_detail", "t", 30, 5000, 0);
    addRows(direct, "waveform_features", "t", 30, 5000, 0);
    // One second for all, as rows stored together have
    for (const char* table : { "waveforms", "waveform_detail", "waveform_features" }) {
        CHECK(direct.run(std::string("UPDATE ") + table + " SET accessed_at = 1000"));
        CHECK(direct.run(std::string("UPDATE ") + table + " SET cache_key = '" + kept + "' WHERE cache_key = 't1'"));
    }
    CHECK_EQ(b.cache.enforceSizeLimit(40000, song("kept")), 58u);
    CHECK_EQ(direct.text("SELECT cache_key FROM waveform_detail UNION ALL SELECT cache_key FROM waveform_features"),
             kept + ";" + kept + ";");
    CHECK_EQ(direct.number("SELECT COUNT(*) FROM waveforms"), 30);
    b.cache.enforceSizeLimit(1, song("kept"));
    CHECK_EQ(direct.text("SELECT cache_key FROM waveforms"), kept + ";");
    b.cache.enforceSizeLimit(1);
    const auto stats = b.cache.getStats();
    CHECK(stats.entryCount == 0 && stats.detailCount == 0 && stats.featureCount == 0);
}

TEST(waveformsGoLast) {
    Bench b;
    CHECK(b.open());
    Direct direct(b.file.path);
    addRows(direct, "waveforms", "t", 100, 1000, 0);
    addRows(direct, "waveform_detail", "t", 100, 1000, 0);
    CHECK_EQ(b.cache.enforceSizeLimit(50000), 151u);     // all the detail, then half the waveforms and one
    CHECK_EQ(direct.number("SELECT COUNT(*) FROM waveforms"), 49);
    CHECK_EQ(direct.number("SELECT MIN(CAST(substr(cache_key, 2) AS INTEGER)) FROM waveforms"), 52);
}

TEST(expiredEntriesGoInBatches) {
    Bench b;
    CHECK(b.open());
    Direct direct(b.file.path);
    const long long day = 24 * 60 * 60;
    addRows(direct, "waveforms", "old", 50, 1000, 3 * day);
    addRows(direct, "waveform_detail", "old", 50, 1000, 0);
    addRows(direct, "waveforms", "new", 5, 1000, 0);
    addRows(direct, "waveform_features", "new", 5, 1000, 3 * day);
    addRows(direct, "waveform_features", "gone", 5, 1000, 0);
    CHECK_EQ(b.cache.pruneOldEntries(2), 50u);
    CHECK_EQ(b.pauses, 13);
    const auto stats = b.cache.getStats();
    CHECK(stats.entryCount == 5 && stats.detailCount == 0 && stats.featureCount == 5);
}

TEST(missingFilesTakeTheirDetailAndFeatures) {
    Bench b;
    CHECK(b.open());
    Direct direct(b.file.path);
    addRows(direct, "waveforms", "t", 10, 1000, 0);
    addRows(direct, "waveform_detail", "t", 10, 100, 0);
    addRows(direct, "waveform_features", "t", 10, 10, 0);
    // The folder is there, none of its files is; two of them are asked about
    auto files = std::make_shared<MemoryFiles>();
    files->addFolder("/m");
    WaveformDatabase cache(b.clock, files, b.errors);
    CHECK(cache.initialize(b.file.path));
    const auto removed = cache.removeMissingFiles([](const std::string& p) -> std::optional<std::string> {
        if (p != "file:///m/1" && p != "file:///m/2") return std::nullopt;
        return p.substr(7);
    }, path::Style::Posix);
    CHECK(removed.entriesRemoved == 2 && removed.bytesRemoved == 2220);
    const auto stats = cache.getStats();
    CHECK(stats.entryCount == 8 && stats.detailCount == 8 && stats.featureCount == 8);
}

TEST(aDatabaseOfAnOlderRelease) {
    Bench b;
    Direct direct(b.file.path);
    CHECK(direct.run("PRAGMA journal_mode=WAL") && direct.run(kOldTables));
    addRows(direct, "waveforms", "t", 40, 1000, 100);
    addRows(direct, "waveform_detail", "t", 40, 1000, 100);
    const char* const rows = "SELECT cache_key || path || subsong || channels || sample_rate || duration || hex(data) || size_bytes "
                             "|| created_at || accessed_at FROM waveforms UNION ALL "
                             "SELECT cache_key || hex(data) || size_bytes || accessed_at FROM waveform_detail ORDER BY 1";
    const std::string before = direct.text(rows);

    CHECK(b.open());
    b.cache.upgradeIndexes();
    for (const char* index : { "idx_waveforms_accessed", "idx_detail_accessed", "idx_features_accessed" }) {
        CHECK_EQ(direct.text(std::string("SELECT name FROM pragma_index_info('") + index + "')"), "accessed_at;size_bytes;");
    }
    CHECK(direct.text(rows) == before);
    // The sums and the walk from the oldest read the indexes only
    const auto plan = [&](const std::string& sql) {
        const auto statement = Database::open(b.file.path, Database::Mode::ReadOnly).value()->prepare("EXPLAIN QUERY PLAN " + sql);
        std::string out;
        while (statement) {
            const Result<bool> row = statement.value()->step();
            if (!row || !row.value()) break;
            out += statement.value()->text(3) + ";";
        }
        return out;
    };
    for (const char* table : { "waveforms", "waveform_detail", "waveform_features" }) {
        CHECK(plan(std::string("SELECT COALESCE(SUM(size_bytes), 0) FROM ") + table).find("COVERING INDEX") != std::string::npos);
    }
    const std::string walk = plan(
        "SELECT 0, rowid, size_bytes, accessed_at FROM waveform_detail WHERE rowid IS NOT "
        "(SELECT rowid FROM waveform_detail WHERE cache_key = 'x') UNION ALL SELECT 1, rowid, size_bytes, accessed_at "
        "FROM waveform_features WHERE rowid IS NOT (SELECT rowid FROM waveform_features WHERE cache_key = 'x') "
        "ORDER BY 4 LIMIT 8");
    CHECK(walk.find("TEMP B-TREE") == std::string::npos);
    CHECK(walk.find("SCAN waveform_detail USING COVERING INDEX") != std::string::npos);

    CHECK(b.store("new"));
    b.cache.close();
    // The older release finds its indexes, builds none, and evicts with them
    const std::string schema = direct.text("SELECT sql FROM sqlite_master ORDER BY name");
    CHECK(direct.run(kOldTables) && direct.text("SELECT sql FROM sqlite_master ORDER BY name") == schema);
    CHECK(direct.run("DELETE FROM waveforms WHERE cache_key IN (SELECT cache_key FROM waveforms ORDER BY accessed_at ASC LIMIT 1)"));
    CHECK_EQ(direct.number("SELECT COUNT(*) FROM waveforms WHERE cache_key = 't1'"), 0);
    CHECK_EQ(direct.text("PRAGMA integrity_check"), "ok;");
}

TEST(theSizeLimitUpgradesFirst) {
    Bench b;
    Direct direct(b.file.path);
    CHECK(direct.run(kOldTables));
    addRows(direct, "waveforms", "t", 40, 1000, 100);
    addRows(direct, "waveform_detail", "t", 40, 1000, 100);
    CHECK(b.open());
    CHECK_EQ(b.cache.enforceSizeLimit(75000), 5u);
    CHECK_EQ(direct.number("SELECT COUNT(*) FROM pragma_index_info('idx_detail_accessed')"), 2);
}

TEST(lockedWhileOpening) {
    Bench b;
    Direct direct(b.file.path);
    CHECK(direct.run("PRAGMA journal_mode=WAL"));
    CHECK(direct.run("BEGIN IMMEDIATE"));
    CHECK(!b.open());                              // a new file can't get its tables
    CHECK(direct.run("COMMIT") && direct.run(kOldTables));
    addRows(direct, "waveforms", "t", 5, 1000, 0);
    CHECK(direct.run("BEGIN IMMEDIATE"));
    CHECK(b.open());                               // an older one works without its new table
    CHECK(direct.run("COMMIT"));
    const char* const table = "SELECT name FROM sqlite_master WHERE name = 'waveform_features'";
    CHECK_EQ(direct.text(table), "");
    // The features are kept until quit
    CHECK(b.cache.storeWaveform(song("a"), waveform()) && b.cache.storeFeatures(song("a"), features()));
    CHECK(!b.cache.getFeatures(song("a")).empty());
    CHECK(b.cache.getStats().entryCount == 6 && b.cache.getStats().featureCount == 1);
    b.cache.enforceSizeLimit(1000);
    CHECK_EQ(b.cache.getStats().featureCount, 0u);
    b.cache.close();
    CHECK(b.open());
    CHECK_EQ(direct.text(table), "waveform_features;");
}

TEST(theMainThreadDoesntWaitForAWriter) {
    Bench b;
    CHECK(b.open() && b.cache.storeWaveform(song("a"), waveform()));
    Direct direct(b.file.path);
    CHECK(direct.run("BEGIN IMMEDIATE"));          // as the index build does
    const auto start = std::chrono::steady_clock::now();
    CHECK(b.cache.getWaveform(song("a")));
    CHECK(!b.cache.storeWaveform(song("b"), waveform()));
    CHECK(std::chrono::steady_clock::now() - start < std::chrono::milliseconds(500));
    CHECK(direct.run("COMMIT"));
    CHECK(b.cache.storeWaveform(song("b"), waveform(), true) && b.cache.hasWaveform(song("b")));
}

TEST(theWriteAheadLogStaysSmall) {
    Bench b;
    CHECK(b.open() && b.cache.storeWaveform(song("a"), waveform()));
    Direct direct(b.file.path);
    // A hit, then a large write, over and over
    for (int i = 0; i < 100; ++i) {
        b.cache.hasWaveform(song("a"));
        b.cache.getWaveform(song("a"));
        CHECK(direct.run("INSERT INTO waveform_features VALUES ('k" + std::to_string(i) + "', randomblob(330000), 330000, 1)"));
    }
    const auto size = static_cast<int64_t>(std::ifstream(b.file.path + "-wal", std::ios::binary | std::ios::ate).tellg());
    CHECK(size > 0 && size < 12 * kMB);
}

TEST(severalThreads) {
    Bench b;
    {
        Direct direct(b.file.path);
        CHECK(direct.run("PRAGMA journal_mode=WAL") && direct.run(kOldTables));
        addRows(direct, "waveforms", "t", 300, 1000, 100);
        addRows(direct, "waveform_detail", "t", 300, 20000, 100);
        CHECK(direct.run("UPDATE waveform_detail SET data = randomblob(20000)"));
    }
    CHECK(b.open() && b.cache.storeWaveform(song("a"), waveform()));
    b.files->addFolder("/m");       // without any of its files
    CHECK(b.cache.storeWaveform(song("d5"), waveform()));
    std::atomic<bool> stop{ false };
    std::atomic<size_t> missing{ 0 };
    std::vector<std::thread> threads;
    threads.emplace_back([&] {
        b.cache.upgradeIndexes();
        b.cache.pruneOldEntries(20000);
        while (!stop) b.cache.enforceSizeLimit(3000000, song("a"));
    });
    threads.emplace_back([&] {
        for (int i = 0; !stop; ++i) {
            const TrackIdentity track = song("d" + std::to_string(i % 20));
            b.cache.storeWaveform(track, waveform(), true);
            b.cache.storeFeatures(track, features());
            b.cache.storeDetail(track, detail());
            b.cache.getFeatures(track);
            b.cache.getDetail(track);
        }
    });
    threads.emplace_back([&] {
        while (!stop) {
            b.cache.removeWaveform(song("d3"));
            missing += b.cache.removeMissingFiles([](const std::string& p) -> std::optional<std::string> {
                if (p != "file:///m/d5" && p != "file:///m/d7") return std::nullopt;
                return p.substr(7);
            }, path::Style::Posix).entriesRemoved;
            b.cache.getStats();
        }
    });
    int missed = 0;
    for (int i = 0; i < 300; ++i) {
        if (!b.cache.getWaveform(song("a"))) ++missed;
        b.cache.storeWaveform(song("m" + std::to_string(i % 10)), waveform());
        std::this_thread::sleep_for(std::chrono::milliseconds(1));
    }
    CHECK_EQ(missed, 0);
    CHECK(missing > 0);
    b.cache.close();     // with everything still running, as at quit
    std::this_thread::sleep_for(std::chrono::milliseconds(20));
    stop = true;
    for (std::thread& thread : threads) thread.join();
    CHECK(!b.cache.getWaveform(song("a")));
    CHECK_EQ(Direct(b.file.path).text("PRAGMA integrity_check"), "ok;");
}

TEST(quittingWhileTheIndexesAreBuilt) {
    Bench b;
    {
        Direct direct(b.file.path);
        CHECK(direct.run("PRAGMA journal_mode=WAL") && direct.run(kOldTables));
        addRows(direct, "waveforms", "t", 200000, 1000, 100);
    }
    CHECK(b.open());
    std::thread build([&] { b.cache.upgradeIndexes(); });
    std::this_thread::sleep_for(std::chrono::milliseconds(5));
    b.cache.close();
    build.join();
    // Built or not, never half
    Direct direct(b.file.path);
    const long long columns = direct.number("SELECT COUNT(*) FROM pragma_index_info('idx_waveforms_accessed')");
    CHECK(columns == 1 || columns == 2);
    CHECK_EQ(direct.text("PRAGMA integrity_check"), "ok;");
}
