//
//  CacheReferenceTests.mm
//  foo_wave_seekbar_mac
//
//  The cache against a database recorded in Tests/fixtures/reference, as a
//  released version leaves it: every track in it hits, and what is stored now
//  gives the same rows. Then what goes and what stays when it is cleaned.
//  Tracks and paths are invented; the clock stands still.
//
//  WAVESEEK_RECORD=1 build/tests/CacheReferenceTests records anew.
//
// TEST_SDK: yes
// TEST_DEPS: src/Core/WaveformData.cpp ../../core/fb2k/SdkServices.cpp ../../shared/mac/MacClock.cpp ../../shared/mac/MacExecutor.mm ../../shared/mac/MacFiles.cpp
// TEST_LIBS: -lsqlite3 -lz
//

#include "FakeHost.h"
#include "FakeServices.h"
#include "TestSupport.h"

#import <Foundation/Foundation.h>
#include <CommonCrypto/CommonDigest.h>
#include <sqlite3.h>
#include <sys/stat.h>
#include <zlib.h>
#include <atomic>
#include <chrono>
#include <thread>

#include "wave_seekbar/fb2k/WaveformCache.cpp"
#include "../src/Core/SdkNames.h"

using jl::wave_seekbar::WaveformCache;

static int64_t g_now = 1760000000;
struct StandingClock final : jl::Clock {
    // Late in the second: it is cut off, not rounded
    jl::WallTime wall() const override { return jl::WallTime(std::chrono::seconds(g_now) + std::chrono::milliseconds(900)); }
    jl::MonoTime awake() const override { return {}; }
    jl::MonoTime continuous() const override { return {}; }
};
std::string jl::wave_seekbar::temporaryFolder() { return NSTemporaryDirectory().UTF8String; }

namespace {

using fakehost::track;

NSString *referencePath(NSString *name) {
    NSString *here = [@(__FILE__) stringByDeletingLastPathComponent];
    return [[here stringByAppendingPathComponent:@"fixtures/reference"] stringByAppendingPathComponent:name];
}

// The analysis of SyntheticTrack.h, recorded beside core's tests
NSData *analysisFixture(NSString *name) {
    NSString *here = [@(__FILE__) stringByDeletingLastPathComponent];
    return [NSData dataWithContentsOfFile:[[here stringByAppendingPathComponent:@"../../../core/wave_seekbar/tests/fixtures"]
                                              stringByAppendingPathComponent:name]];
}

// A profile folder for one test, and the database in it
struct Profile {
    NSString *folder;
    Profile() {
        folder = [NSTemporaryDirectory() stringByAppendingPathComponent:NSUUID.UUID.UUIDString];
        [NSFileManager.defaultManager createDirectoryAtPath:[folder stringByAppendingPathComponent:@"waveform_cache"]
                                withIntermediateDirectories:YES attributes:nil error:nil];
        fakehost::profile = std::string("file://") + folder.UTF8String;
    }
    ~Profile() { [NSFileManager.defaultManager removeItemAtPath:folder error:nil]; }
    NSString *database() const { return [folder stringByAppendingPathComponent:@"waveform_cache/waveforms.db"]; }
};

// Every row of a query, a blob as the length and SHA-256 of what is packed in
// it: another zlib may pack it differently. Read from a copy:
// opening a database with a write-ahead log writes beside it.
std::vector<std::string> rows(NSString *original, const char *sql) {
    std::vector<std::string> out;
    NSString *database = [NSTemporaryDirectory() stringByAppendingPathComponent:NSUUID.UUID.UUIDString];
    [NSFileManager.defaultManager copyItemAtPath:original toPath:database error:nil];
    sqlite3 *db = nullptr;
    sqlite3_stmt *stmt = nullptr;
    if (sqlite3_open_v2(database.fileSystemRepresentation, &db, SQLITE_OPEN_READWRITE, nullptr) == SQLITE_OK &&
        sqlite3_prepare_v2(db, sql, -1, &stmt, nullptr) == SQLITE_OK) {
        while (sqlite3_step(stmt) == SQLITE_ROW) {
            std::string row;
            for (int c = 0; c < sqlite3_column_count(stmt); ++c) {
                if (c) row += "|";
                if (sqlite3_column_type(stmt, c) == SQLITE_BLOB) {
                    const auto *blob = (const uint8_t *)sqlite3_column_blob(stmt, c);
                    uint32_t size = 0;
                    memcpy(&size, blob, 4);
                    std::vector<uint8_t> payload(size);
                    uLongf made = size;
                    if (uncompress(payload.data(), &made, blob + 4, sqlite3_column_bytes(stmt, c) - 4) != Z_OK) made = 0;
                    unsigned char hash[CC_SHA256_DIGEST_LENGTH];
                    CC_SHA256(payload.data(), (CC_LONG)made, hash);
                    row += std::to_string(made) + ":";
                    char hex[3];
                    for (unsigned char h : hash) { snprintf(hex, sizeof hex, "%02x", h); row += hex; }
                } else if (const auto *text = sqlite3_column_text(stmt, c)) {
                    row += (const char *)text;
                }
            }
            out.push_back(row);
        }
    }
    sqlite3_finalize(stmt);
    sqlite3_close(db);
    [NSFileManager.defaultManager removeItemAtPath:database error:nil];
    return out;
}

const char *const kSchema = "SELECT type, name, tbl_name, sql FROM sqlite_master ORDER BY name";
const char *const kWaveforms = "SELECT cache_key, path, subsong, channels, sample_rate, duration, data, size_bytes = length(data), "
                               "created_at, accessed_at FROM waveforms ORDER BY cache_key";
const char *const kDetails = "SELECT cache_key, data, size_bytes = length(data), accessed_at FROM waveform_detail ORDER BY cache_key";

struct Tracks {
    metadb_handle_ptr first = track("file:///Example/Music/First Artist/01 One.flac", 0, 31234567, 133500000000000000);
    metadb_handle_ptr subsong = track("file:///Example/Music/First Artist/Album.cue", 3, 4711, 133500000010000000);
    metadb_handle_ptr unicode = track("file:///Example/Music/Žluťoučký kůň/02 \xE6\x97\xA5\xE6\x9C\xAC %20 #.m4a", 0, 0, 0);
    metadb_handle_ptr remote = track("https://radio.example/stream?a=1&b=2", 0, filesize_invalid, filetimestamp_invalid);
};

void storeAll(WaveformCache &cache, const Tracks &t, const WaveformData &w, const WaveformDetail &d) {
    g_now = 1760000000;
    for (const metadb_handle_ptr &p : { t.first, t.subsong, t.unicode, t.remote }) {
        CHECK(cache.storeWaveform(p, w), "stored");
        g_now += 86400;
    }
    CHECK(cache.storeDetail(t.first, d), "detail stored");
}

void testCache(const WaveformData &w, const WaveformDetail &d) {
    const Tracks t;
    NSString *recorded = referencePath(@"waveforms.db");
    if (getenv("WAVESEEK_RECORD")) {
        const Profile p;
        {
            WaveformCache cache;
            CHECK(cache.initialize(), "a new cache opens");
            storeAll(cache, t, w, d);
        }
        [NSFileManager.defaultManager removeItemAtPath:recorded error:nil];
        [NSFileManager.defaultManager copyItemAtPath:p.database() toPath:recorded error:nil];
    }

    {
        TEST_CASE("the recorded cache hits");
        const Profile p;
        CHECK([NSFileManager.defaultManager copyItemAtPath:recorded toPath:p.database() error:nil], "copied");
        WaveformCache cache;
        CHECK(cache.initialize(), "it opens");
        g_now = 1770000000;
        for (const metadb_handle_ptr &h : { t.first, t.subsong, t.unicode, t.remote }) {
            CHECK(cache.hasWaveform(h), "known");
            const auto got = cache.getWaveform(h);
            CHECK(got && got->blockMin[0] == w.blockMin[0] && got->hopBand[2] == w.hopBand[2] &&
                      got->clipRunFrames == w.clipRunFrames && got->summary.integrated == w.summary.integrated,
                  "with the analysis recorded");
        }
        const auto detail = cache.getDetail(t.first);
        CHECK(detail && detail->blockRms[1] == d.blockRms[1] && detail->frames == d.frames, "and the detail");
        CHECK(!cache.getDetail(t.subsong), "none for a track without");
        CHECK(!cache.hasWaveform(track("file:///Example/Music/First Artist/Album.cue", 4, 4711, 133500000010000000)),
              "another subsong misses");
        CHECK(!cache.hasWaveform(track("file:///Example/Music/First Artist/01 One.flac", 0, 31234568, 133500000000000000)),
              "another size misses");
        CHECK(!cache.hasWaveform(track("file:///Example/Music/First Artist/01 One.flac", 0, 31234567, 133500000000000001)),
              "another time misses");
        const WaveformCache::CacheStats stats = cache.getStats();
        CHECK(stats.entryCount == 4 && stats.detailCount == 1, "counted");
        CHECK(stats.oldestAccessDays == 0.0, "all read just now");
        cache.close();
        for (const std::string &row : rows(p.database(), "SELECT created_at, accessed_at FROM waveforms")) {
            CHECK(row.size() == 21 && row.substr(row.find('|')) == "|1770000000", "reading notes the time");
        }
    }
    {
        TEST_CASE("storing gives the recorded rows");
        const Profile p;
        {
            WaveformCache cache;
            CHECK(cache.initialize(), "a new cache opens");
            storeAll(cache, t, w, d);
        }
        CHECK(rows(recorded, kSchema).size() >= 5 && rows(p.database(), kSchema) == rows(recorded, kSchema), "schema");
        CHECK(rows(recorded, kWaveforms).size() == 4 && rows(p.database(), kWaveforms) == rows(recorded, kWaveforms),
              "waveforms");
        CHECK(rows(recorded, kDetails).size() == 1 && rows(p.database(), kDetails) == rows(recorded, kDetails), "detail");
        CHECK(rows(p.database(), "PRAGMA journal_mode") == std::vector<std::string>{ "wal" }, "write-ahead log");
    }
    {
        TEST_CASE("cleaning");
        const Profile p;
        CHECK([NSFileManager.defaultManager copyItemAtPath:recorded toPath:p.database() error:nil], "copied");
        WaveformCache cache;
        CHECK(cache.initialize(), "it opens");
        g_now = 1760000000 + 10 * 86400;
        CHECK_NEAR(cache.getStats().oldestAccessDays, 10.0, 1e-9, "age of the oldest");
        CHECK(cache.pruneOldEntries(0) == 0, "no age, no pruning");
        // Ages 10, 9, 8 and 7 days
        CHECK(cache.pruneOldEntries(9) == 1, "older than nine days: one");
        CHECK(!cache.hasWaveform(t.first) && cache.hasWaveform(t.subsong), "the oldest one");
        CHECK(!cache.getDetail(t.first), "its detail with it");
        CHECK(cache.enforceSizeLimit(0) == 0 && cache.enforceSizeLimit(1) == 0, "within the limit nothing goes");
        CHECK(cache.removeWaveform(t.subsong) && !cache.hasWaveform(t.subsong), "removed by hand");

        // One file that is gone, one that exists; what isn't local stays
        NSString *here = [p.folder stringByAppendingPathComponent:@"here.flac"];
        [NSData.data writeToFile:here atomically:YES];
        const metadb_handle_ptr exists = track((std::string("file://") + here.UTF8String).c_str(), 0, 1, 1);
        const metadb_handle_ptr gone = track((std::string("file://") + p.folder.UTF8String + "/gone.flac").c_str(), 0, 1, 1);
        CHECK(cache.storeWaveform(exists, w) && cache.storeWaveform(gone, w) && cache.storeDetail(gone, d), "stored");
        const WaveformCache::MissingFilesResult missing = cache.removeMissingFiles();
        CHECK(!cache.hasWaveform(gone) && !cache.getDetail(gone), "the missing file's entry goes");
        CHECK(cache.hasWaveform(exists) && cache.hasWaveform(t.remote), "a file and a stream stay");
        CHECK(missing.entriesRemoved == 2 && missing.bytesRemoved == 2 * w.compress().size() + d.compress().size(),
              "counted: this one and the recorded one with an invented path");
        CHECK(cache.clearCache() && cache.getStats().entryCount == 0 && cache.getStats().detailCount == 0, "cleared");
    }
}

// Changes the database without the cache
void change(NSString *database, const char *sql) {
    sqlite3 *db = nullptr;
    CHECK(sqlite3_open_v2(database.fileSystemRepresentation, &db, SQLITE_OPEN_READWRITE, nullptr) == SQLITE_OK &&
              sqlite3_exec(db, sql, nullptr, nullptr, nullptr) == SQLITE_OK, sql);
    sqlite3_close(db);
}

void testSizeLimit(const WaveformData &w, const WaveformDetail &d) {
    TEST_CASE("size limit");
    const Tracks t;
    const Profile p;
    {
        WaveformCache cache;
        CHECK(cache.initialize(), "a new cache opens");
        storeAll(cache, t, w, d);
        g_now += 86400;
        CHECK(cache.storeDetail(t.remote, d), "newer detail");
        cache.close();
    }
    // Three quarters of a megabyte each: 3 MB of waveforms and 1.5 MB of detail
    change(p.database(), "UPDATE waveforms SET size_bytes = 786432; UPDATE waveform_detail SET size_bytes = 786432;");
    WaveformCache cache;
    CHECK(cache.initialize(), "it opens again");
    CHECK(cache.getStats().totalSizeBytes == 6 * 786432, "waveforms and detail count");
    CHECK(cache.enforceSizeLimit(5) == 0, "all of it fits");
    CHECK(cache.enforceSizeLimit(4) == 1, "too large by half a megabyte: one goes");
    CHECK(!cache.getDetail(t.first) && cache.getDetail(t.remote), "the older detail");
    CHECK(cache.getStats().entryCount == 4, "before any waveform");
    CHECK(cache.enforceSizeLimit(2) == 3, "then the rest of the detail and the oldest waveforms");
    CHECK(cache.getStats().detailCount == 0 && !cache.hasWaveform(t.first) && !cache.hasWaveform(t.subsong) &&
              cache.hasWaveform(t.unicode) && cache.hasWaveform(t.remote), "by when they were read");
}

void testMissing(const WaveformData &w) {
    TEST_CASE("missing or only out of reach");
    const Profile p;
    WaveformCache cache;
    CHECK(cache.initialize(), "a new cache opens");
    const std::string folder = p.folder.UTF8String;
    [NSFileManager.defaultManager createDirectoryAtPath:[p.folder stringByAppendingPathComponent:@"locked"]
                            withIntermediateDirectories:YES attributes:nil error:nil];
    [NSData.data writeToFile:[p.folder stringByAppendingPathComponent:@"file.flac"] atomically:YES];
    const auto stored = [&](const std::string &path, t_uint32 subsong = 0) {
        const metadb_handle_ptr h = track(path.c_str(), subsong, 1, 1);
        CHECK(cache.storeWaveform(h, w), "stored");
        return h;
    };
    const metadb_handle_ptr through = stored("file://" + folder + "/file.flac/inside.flac");
    const metadb_handle_ptr locked = stored("file://" + folder + "/locked/a.flac");
    const metadb_handle_ptr volume = stored("file:///Volumes/No such volume 4711/a.flac");
    const metadb_handle_ptr volumeAnyCase = stored("file:///volumes/No such volume 4711/a.flac");
    const metadb_handle_ptr member = stored("unpack://zip|1|file://" + folder + "/gone.zip|a.flac");
    const metadb_handle_ptr one = stored("file://" + folder + "/gone 100%25.cue", 1), two = stored("file://" + folder + "/gone 100%25.cue", 2);
    const metadb_handle_ptr percent = stored("file://" + folder + "/file%2Eflac");
    chmod((folder + "/locked").c_str(), 0);
    const WaveformCache::MissingFilesResult missing = cache.removeMissingFiles();
    chmod((folder + "/locked").c_str(), 0755);
    CHECK(!cache.hasWaveform(through), "a path through a file is gone");
    CHECK(!cache.hasWaveform(one) && !cache.hasWaveform(two), "so are both subsongs of a file");
    CHECK(!cache.hasWaveform(percent), "escapes aren't resolved");
    CHECK(cache.hasWaveform(locked), "a folder that may not be read stays");
    CHECK(cache.hasWaveform(volume) && cache.hasWaveform(volumeAnyCase), "a volume that isn't there stays");
    CHECK(cache.hasWaveform(member), "an archive's member stays");
    CHECK(missing.entriesRemoved == 4, "counted");
    CHECK(cache.removeMissingFiles().entriesRemoved == 1 && !cache.hasWaveform(locked), "now that the folder can be read it goes");
    CHECK(cache.removeMissingFiles().entriesRemoved == 0, "then nothing");
}

// What the cache does when its file can't be used
void testUnusable(const WaveformData &w) {
    const Tracks t;
    {
        TEST_CASE("a folder in its place");
        const Profile p;
        [NSFileManager.defaultManager createDirectoryAtPath:p.database() withIntermediateDirectories:YES attributes:nil error:nil];
        fakehost::consoleLines.lines.clear();
        WaveformCache cache;
        CHECK(!cache.initialize(), "it doesn't open");
        CHECK(fakehost::consoleLines.lines == std::vector<std::string>{ "Error: [WaveSeek] Failed to open cache database" }, "the console says so");
        CHECK(!cache.hasWaveform(t.first) && !cache.getWaveform(t.first) && !cache.getDetail(t.first), "it knows nothing");
        CHECK(!cache.storeWaveform(t.first, w) && !cache.removeWaveform(t.first) && !cache.clearCache(), "it stores nothing");
        CHECK(cache.pruneOldEntries(1) == 0 && cache.enforceSizeLimit(1) == 0 && cache.removeMissingFiles().entriesRemoved == 0 &&
                  cache.getStats().entryCount == 0, "it counts nothing");
        cache.close();
    }
    {
        // A defect: initialize() waits for itself when the tables can't be
        // made. The thread stays until the program ends, and all it uses too.
        TEST_CASE("a file that isn't a database");
        const auto *p = new Profile;
        [[@"no database, but long enough for SQLite to look at what it is: " stringByPaddingToLength:4096 withString:@"x" startingAtIndex:0]
            writeToFile:p->database() atomically:YES encoding:NSUTF8StringEncoding error:nil];
        fakehost::consoleLines.lines.clear();
        fakehost::consoleLines.lines.reserve(8);
        auto *cache = new WaveformCache;
        auto *returned = new std::atomic<bool>(false);
        std::thread([=] {
            cache->initialize();
            *returned = true;
        }).detach();
        for (int i = 0; i < 20 && !*returned; ++i) std::this_thread::sleep_for(std::chrono::milliseconds(100));
        CHECK(!*returned, "initialize doesn't return");
        CHECK(fakehost::consoleLines.lines == std::vector<std::string>{ "Error: [WaveSeek] Failed to create tables: file is not a database" },
              "it said why");
        [NSFileManager.defaultManager removeItemAtPath:p->folder error:nil];
    }
}

}  // namespace

int main() {
    @autoreleasepool {
        fakehost::start();
        fakeservices::clock = std::make_shared<StandingClock>();
        fakeservices::files = jl::makeFiles();
        NSData *data = analysisFixture(@"waveform.bin");
        NSData *detail = analysisFixture(@"detail.bin");
        const auto w = WaveformData::decompress((const uint8_t *)data.bytes, data.length);
        const auto d = WaveformDetail::decompress((const uint8_t *)detail.bytes, detail.length);
        CHECK(w && d, "the recorded analysis reads");
        if (w && d) {
            testCache(*w, *d);
            testSizeLimit(*w, *d);
            testMissing(*w);
            testUnusable(*w);
        }
    }
    return testsupport::summarize("CacheReferenceTests");
}
