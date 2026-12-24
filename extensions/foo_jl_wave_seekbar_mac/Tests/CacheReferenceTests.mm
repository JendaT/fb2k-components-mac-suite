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
// TEST_DEPS: src/Core/WaveformData.cpp
// TEST_LIBS: -lsqlite3 -lz
//

#include "FakeHost.h"
#include "TestSupport.h"

#import <Foundation/Foundation.h>
#include <CommonCrypto/CommonDigest.h>
#include <sys/stat.h>
#include <zlib.h>
#include <algorithm>
#include <cerrno>
#include <ctime>
#include <mutex>
#include <optional>

static time_t g_now = 1760000000;
namespace std { static time_t standingTime(time_t *) { return g_now; } }
#define time standingTime
#include "../src/Core/WaveformCache.cpp"
#undef time

namespace {

class Track : public metadb_handle {
public:
    Track(const char *path, t_uint32 subsong, t_filesize size, t_filetimestamp stamp) : _location(path, subsong) {
        _stats.m_size = size;
        _stats.m_timestamp = stamp;
    }
    const playable_location &get_location() const override { return _location; }
    t_filestats get_filestats() const override { return _stats; }

    bool format_title(titleformat_hook *, pfc::string_base &, const service_ptr_t<titleformat_object> &, titleformat_text_filter *) override { return false; }
    void metadb_lock() override {}
    void metadb_unlock() override {}
    bool is_info_loaded() const override { return false; }
    bool get_info(file_info &) const override { return false; }
    bool get_info_locked(const file_info *&) const override { return false; }
    bool is_info_loaded_async() const override { return false; }
    bool get_info_async(file_info &) const override { return false; }
    bool get_info_async_locked(const file_info *&) const override { return false; }
    void format_title_from_external_info(const file_info &, titleformat_hook *, pfc::string_base &, const service_ptr_t<titleformat_object> &, titleformat_text_filter *) override {}
    bool format_title_nonlocking(titleformat_hook *, pfc::string_base &, const service_ptr_t<titleformat_object> &, titleformat_text_filter *) override { return false; }
    void format_title_from_external_info_nonlocking(const file_info &, titleformat_hook *, pfc::string_base &, const service_ptr_t<titleformat_object> &, titleformat_text_filter *) override {}
    bool get_browse_info(file_info &, t_filetimestamp &) const override { return false; }
    bool get_browse_info_locked(const file_info *&, t_filetimestamp &) const override { return false; }
    bool get_info_ref(metadb_info_container::ptr &) const override { return false; }
    bool get_async_info_ref(metadb_info_container::ptr &) const override { return false; }
    void get_browse_info_ref(metadb_info_container::ptr &, metadb_info_container::ptr &) const override {}
    metadb_info_container::ptr get_info_ref() const override { return nullptr; }
    metadb_info_container::ptr get_async_info_ref() const override { return nullptr; }

private:
    playable_location_impl _location;
    t_filestats _stats;
};

metadb_handle_ptr track(const char *path, t_uint32 subsong, t_filesize size, t_filetimestamp stamp) {
    return new service_impl_t<Track>(path, subsong, size, stamp);
}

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

}  // namespace

int main() {
    @autoreleasepool {
        fakehost::start();
        NSData *data = analysisFixture(@"waveform.bin");
        NSData *detail = analysisFixture(@"detail.bin");
        const auto w = WaveformData::decompress((const uint8_t *)data.bytes, data.length);
        const auto d = WaveformDetail::decompress((const uint8_t *)detail.bytes, detail.length);
        CHECK(w && d, "the recorded analysis reads");
        if (w && d) testCache(*w, *d);
    }
    return testsupport::summarize("CacheReferenceTests");
}
