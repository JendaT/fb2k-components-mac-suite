//
//  WaveformDatabaseTests.cpp
//  foo_wave_seekbar_mac
//
//  The cache in a real database file, with a clock and a disk of the test's
//  own. The rows a released version left are in the Mac's CacheReferenceTests.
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
#include <iterator>
#include <random>
#include <system_error>
#include <thread>

using namespace jl;
using namespace jl::wave_seekbar;

namespace {

constexpr int64_t kStart = 1760000000;

Bytes fixture(const char* name) {
    std::ifstream in(std::string(JL_FIXTURES "/") + name, std::ios::binary);
    return { std::istreambuf_iterator<char>(in), {} };
}
const WaveformData& waveform() {
    static const Bytes blob = fixture("waveform.bin");
    static const WaveformData made = WaveformData::decompress(blob.data(), blob.size()).value();
    return made;
}
const WaveformDetail& detail() {
    static const Bytes blob = fixture("detail.bin");
    static const WaveformDetail made = WaveformDetail::decompress(blob.data(), blob.size()).value();
    return made;
}

struct Lines final : Log {
    std::vector<std::string> lines;
    void line(std::string_view text) override { lines.emplace_back(text); }
};

std::string newDatabasePath() {
    const char* folder = std::getenv("TMPDIR");
    if (!folder) folder = std::getenv("TEMP");
    std::random_device random;
    return std::string(folder ? folder : ".") + "/jl-waveforms-" + std::to_string(random()) + std::to_string(random()) + ".db";
}

// A database file of its own, deleted at the end
struct Bench {
    std::string path = newDatabasePath();
    std::shared_ptr<ManualClock> clock = std::make_shared<ManualClock>(WallTime(std::chrono::seconds(kStart)));
    std::shared_ptr<MemoryFiles> files = std::make_shared<MemoryFiles>();
    std::shared_ptr<Lines> errors = std::make_shared<Lines>();
    WaveformDatabase cache{ clock, files, errors };

    Bench() {
        CHECK(cache.initialize(path));
    }
    ~Bench() {
        cache.close();
        for (const char* suffix : { "-journal", "-wal", "-shm", "" }) std::remove((path + suffix).c_str());
    }
    void days(int count) { clock->sleep(std::chrono::hours(24 * count)); }

    // Past the cache, while it is closed
    void change(const char* sql) {
        cache.close();
        auto db = Database::open(path, Database::Mode::ReadWrite);
        CHECK(db && db.value()->execute(sql));
        if (db) db.value().reset();
        CHECK(cache.initialize(path));
    }
    std::vector<std::string> column(const char* sql) {
        std::vector<std::string> out;
        auto db = Database::open(path, Database::Mode::ReadWrite);
        CHECK(db);
        if (!db) return out;
        auto statement = db.value()->prepare(sql);
        CHECK(statement);
        while (statement) {
            const Result<bool> row = statement.value()->step();
            if (!row || !row.value()) break;
            out.push_back(statement.value()->text(0));
        }
        return out;
    }
    size_t removeMissing() {
        return cache.removeMissingFiles([](const std::string& p) -> std::optional<std::string> {
            if (p.find("no native") != std::string::npos) return std::nullopt;
            return p.substr(7);
        }, path::Style::Posix).entriesRemoved;
    }
};

TrackIdentity song(const std::string& name, uint32_t subsong = 0) { return { "file:///Music/" + name, subsong, 100, 200 }; }

bool same(const WaveformData& a, const WaveformData& b) {
    return a.blockMin[0] == b.blockMin[0] && a.hopBand[2] == b.hopBand[2] && a.clipRunFrames == b.clipRunFrames &&
           a.duration == b.duration;
}

}  // namespace

TEST(whatIsStoredComesBack) {
    Bench b;
    const TrackIdentity track{ "file:///Example/Music/First Artist/01 One.flac", 0, 31234567, 133500000000000000 };
    CHECK(!b.cache.hasWaveform(track));
    CHECK(!b.cache.getWaveform(track));
    CHECK(b.cache.storeWaveform(track, waveform()));
    CHECK(b.cache.storeDetail(track, detail()));
    for (int opened = 0; opened < 2; ++opened) {
        CHECK(b.cache.hasWaveform(track));
        const auto got = b.cache.getWaveform(track);
        CHECK(got && same(*got, waveform()));
        const auto fine = b.cache.getDetail(track);
        CHECK(fine && fine->blockRms[1] == detail().blockRms[1]);
        b.cache.close();
        CHECK(b.cache.initialize(b.path));
        CHECK(b.cache.initialize(b.path));
    }
    // The key every stored cache has
    CHECK_EQ(b.column("SELECT cache_key FROM waveforms").at(0), "c658ac0807e2fdf8d4c6334f9aee4589bafaab1da8529b9bcbe2fb7d79e58190");
    CHECK_EQ(b.column("PRAGMA journal_mode").at(0), "wal");
}

TEST(everyPartOfTheIdentityCounts) {
    Bench b;
    const TrackIdentity track{ "file:///Music/a.flac", 1, 100, 200 };
    CHECK(b.cache.storeWaveform(track, waveform()));
    CHECK(!b.cache.hasWaveform({ "file:///Music/A.flac", 1, 100, 200 }));
    CHECK(!b.cache.hasWaveform({ "file:///Music/a.flac", 2, 100, 200 }));
    CHECK(!b.cache.hasWaveform({ "file:///Music/a.flac", 1, 101, 200 }));
    CHECK(!b.cache.hasWaveform({ "file:///Music/a.flac", 1, 100, 201 }));
    // No size and no time, as foobar2000 says it: -1
    CHECK(b.cache.storeWaveform({ "https://radio.example/stream?a=1&b=2", 0, -1, 0 }, waveform()));
    CHECK(b.cache.hasWaveform({ "https://radio.example/stream?a=1&b=2", 0, -1, 0 }));
    // A subsong beyond 31 bits is stored as SQLite's signed one
    CHECK(b.cache.storeWaveform({ "file:///Music/a.flac", 0xFFFFFFFF, 100, 200 }, waveform()));
    CHECK_EQ(b.column("SELECT subsong FROM waveforms ORDER BY subsong").at(0), "-1");
}

TEST(damagedOnesAreNotKnown) {
    Bench b;
    CHECK(b.cache.storeWaveform(song("a"), waveform()));
    CHECK(b.cache.storeDetail(song("a"), detail()));
    b.days(1);
    b.change("UPDATE waveforms SET data = x'0102030405060708'; UPDATE waveform_detail SET data = x'';");
    CHECK(b.cache.hasWaveform(song("a")));
    CHECK(!b.cache.getWaveform(song("a")));
    CHECK(!b.cache.getDetail(song("a")));
    b.cache.close();
    CHECK_EQ(b.column("SELECT accessed_at FROM waveforms").at(0), std::to_string(kStart));     // not read, so no newer
}

TEST(readingKeepsATrack) {
    Bench b;
    for (const char* name : { "a", "b", "c" }) {
        CHECK(b.cache.storeWaveform(song(name), waveform()));
        CHECK(b.cache.storeDetail(song(name), detail()));
    }
    b.days(10);
    CHECK_NEAR(b.cache.getStats().oldestAccessDays, 10.0, 1e-9);
    CHECK(b.cache.getWaveform(song("b")));
    CHECK(b.cache.hasWaveform(song("c")));     // asking isn't reading
    CHECK_EQ(b.cache.pruneOldEntries(0), 0u);
    CHECK_EQ(b.cache.pruneOldEntries(-1), 0u);
    CHECK_EQ(b.cache.pruneOldEntries(10), 0u);
    CHECK_EQ(b.cache.pruneOldEntries(9), 2u);
    CHECK(b.cache.hasWaveform(song("b")));
    const auto stats = b.cache.getStats();
    CHECK_EQ(stats.entryCount, 1u);
    CHECK_EQ(stats.detailCount, 1u);
    CHECK_EQ(stats.oldestAccessDays, 0.0);
    CHECK_EQ(stats.totalSizeBytes, waveform().compress().size() + detail().compress().size());
}

TEST(detailGoesFirstWhenItIsTooLarge) {
    Bench b;
    for (const char* name : { "a", "b", "c", "d" }) {
        CHECK(b.cache.storeWaveform(song(name), waveform()));
        b.days(1);
    }
    CHECK(b.cache.storeDetail(song("a"), detail()));
    b.days(1);
    CHECK(b.cache.storeDetail(song("d"), detail()));
    b.change("UPDATE waveforms SET size_bytes = 786432; UPDATE waveform_detail SET size_bytes = 786432;");
    CHECK_EQ(b.cache.getStats().totalSizeBytes, 6u * 786432);
    CHECK_EQ(b.cache.enforceSizeLimit(0), 0u);
    CHECK_EQ(b.cache.enforceSizeLimit(5), 0u);
    CHECK_EQ(b.cache.enforceSizeLimit(4), 1u);
    CHECK(!b.cache.getDetail(song("a")) && b.cache.getDetail(song("d")));
    CHECK(b.cache.getWaveform(song("a")));     // read now, so the newest
    CHECK_EQ(b.cache.enforceSizeLimit(2), 3u);
    CHECK_EQ(b.cache.getStats().detailCount, 0u);
    CHECK(b.cache.hasWaveform(song("a")) && !b.cache.hasWaveform(song("b")) && !b.cache.hasWaveform(song("c")) &&
          b.cache.hasWaveform(song("d")));
}

TEST(missingFilesGoAndTheRestStays) {
    Bench b;
    b.files->addFile("/Music/here", "x");
    b.files->addFolder("/Volumes/share");
    b.files->addFolder("/Volumes/other");
    b.files->setInfo("/Volumes/share", [](FileInfo& i) { i.volume = 7; });
    const TrackIdentity radio{ "https://radio.example/a", 0, -1, 0 }, mounted{ "file:///Volumes/share/gone", 0, 1, 1 },
        unmounted{ "file:///Volumes/other/gone", 0, 1, 1 }, out{ "file:///Off/a", 0, 1, 1 };
    for (const TrackIdentity& t : { song("here"), song("gone", 1), song("gone", 2), song("no native"), radio, mounted, unmounted, out }) {
        CHECK(b.cache.storeWaveform(t, waveform()));
    }
    CHECK(b.cache.storeDetail(song("gone", 2), detail()));
    b.files->addFolder("/Off");
    b.files->setUnreachable("/Off", true);
    // A lookup may be left on a row
    CHECK(b.cache.getWaveform(song("here")));
    CHECK_EQ(b.removeMissing(), 3u);
    CHECK(!b.cache.hasWaveform(song("gone", 1)) && !b.cache.hasWaveform(song("gone", 2)) && !b.cache.hasWaveform(mounted));
    for (const TrackIdentity& t : { song("here"), song("no native"), radio, unmounted, out }) CHECK(b.cache.hasWaveform(t));
    CHECK_EQ(b.cache.getStats().detailCount, 0u);
    CHECK_EQ(b.removeMissing(), 0u);
}

TEST(clearing) {
    Bench b;
    CHECK(b.cache.storeWaveform(song("a"), waveform()));
    CHECK(b.cache.storeWaveform(song("b"), waveform()));
    CHECK(b.cache.storeDetail(song("a"), detail()));
    CHECK(b.cache.removeWaveform(song("a")));
    CHECK(b.cache.removeWaveform(song("a")));      // nothing to remove is fine
    CHECK(!b.cache.getDetail(song("a")));
    const auto pages = [&] { return std::stoi(b.column("PRAGMA page_count").at(0)); };
    const int before = pages();
    CHECK(b.cache.hasWaveform(song("b")));         // left on a row, which VACUUM wouldn't stand
    CHECK(b.cache.clearCache());
    CHECK_EQ(b.cache.getStats().entryCount, 0u);
    CHECK(pages() < before);
    CHECK(b.cache.storeWaveform(song("b"), waveform()) && b.cache.hasWaveform(song("b")));
}

TEST(withoutAFile) {
    auto clock = std::make_shared<ManualClock>();
    auto errors = std::make_shared<Lines>();
    WaveformDatabase cache(clock, std::make_shared<MemoryFiles>(), errors);
    const auto nothing = [&] {
        CHECK(!cache.hasWaveform(song("a")) && !cache.getWaveform(song("a")) && !cache.getDetail(song("a")));
        CHECK(!cache.storeWaveform(song("a"), waveform()) && !cache.storeDetail(song("a"), detail()));
        CHECK(!cache.removeWaveform(song("a")) && !cache.clearCache());
        CHECK_EQ(cache.pruneOldEntries(1) + cache.enforceSizeLimit(1) + cache.getStats().entryCount, 0u);
    };
    nothing();
    CHECK(!cache.initialize(std::string(JL_FIXTURES "/no such folder/a.db")));
    CHECK_EQ(errors->lines.size(), 1u);
    CHECK_EQ(errors->lines.at(0), "Failed to open cache database");
    nothing();
}

// A defect: when the tables can't be made, initialize() locks its mutex once
// more. The Mac waits for ever; Microsoft's runtime notices and throws.
TEST(aFileThatIsNoDatabase) {
    enum Outcome { Running, Returned, Deadlock, OtherError };
    struct Said final : Log {
        std::atomic<bool> tables = false;
        void line(std::string_view text) override { tables = text == "Failed to create tables: file is not a database"; }
    };
    struct Shared {
        std::string path = newDatabasePath();
        std::shared_ptr<Said> errors = std::make_shared<Said>();
        WaveformDatabase cache{ std::make_shared<ManualClock>(), std::make_shared<MemoryFiles>(), errors };
        std::atomic<Outcome> outcome = Running;
    };
    auto* shared = new Shared;      // the thread may stay until the program ends, and what it uses too
    std::ofstream(shared->path, std::ios::binary) << std::string(4096, 'x');
    std::thread([shared] {
        try {
            shared->cache.initialize(shared->path);
            shared->outcome = Returned;
        } catch (const std::system_error& e) {
            shared->outcome = e.code() == std::errc::resource_deadlock_would_occur ? Deadlock : OtherError;
        }
    }).detach();
    const auto wait = [](int tenths, auto done) {
        for (int i = 0; i < tenths && !done(); ++i) std::this_thread::sleep_for(std::chrono::milliseconds(100));
    };
    wait(300, [&] { return shared->errors->tables.load(); });
    CHECK(shared->errors->tables);
    wait(20, [&] { return shared->outcome != Running; });
    const Outcome outcome = shared->outcome;
    std::printf("no database: %s\n", outcome == Running ? "waits for ever" : outcome == Deadlock ? "throws" : "something else");
    CHECK(outcome == Running || outcome == Deadlock);
    if (outcome == Deadlock) shared->cache.close();
    std::remove(shared->path.c_str());
}
