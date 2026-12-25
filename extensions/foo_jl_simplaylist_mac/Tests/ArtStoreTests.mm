//
//  ArtStoreTests.mm
//  foo_simplaylist_mac
//
//  The local art store, in a temporary directory, and the table of what an answer does to it. The files of
//  core/simplaylist/tests/fixtures/art-store are what users' disks
//  hold already: never record them again.
//

#import <Foundation/Foundation.h>
#import "../src/Core/ArtStore.h"
#import "TestHarness.h"

#include <atomic>

#include <dlfcn.h>
#include <fcntl.h>
#include <pthread.h>
#include <sys/mount.h>
#include <sys/stat.h>
#include <sys/time.h>
#include <unistd.h>

#include <fstream>
#include <functional>
#include <mutex>
#include <set>
#include <sstream>
#include <string>
#include <utility>
#include <vector>

using namespace simplaylist;
using namespace simplaylist::art;

// Who deletes what, and on which thread. ArtStore.mm links against these.
static std::mutex g_deletesMutex;
static std::vector<std::pair<std::string, pthread_t>> g_deletes;
static std::function<void()> g_onDelete;
static void noteDelete(const char *path) {
    std::function<void()> hook;
    {
        std::lock_guard<std::mutex> lock(g_deletesMutex);
        g_deletes.emplace_back(path, pthread_self());
        hook = g_onDelete;
    }
    if (hook) hook();
}
extern "C" int unlink(const char *path) {
    static const auto real = (int (*)(const char *))dlsym(RTLD_NEXT, "unlink");
    noteDelete(path);
    return real(path);
}
extern "C" int unlinkat(int fd, const char *path, int flags) {
    static const auto real = (int (*)(int, const char *, int))dlsym(RTLD_NEXT, "unlinkat");
    noteDelete(path);
    return real(fd, path, flags);
}

// The store's one way to the disk's free space, and a disk that won't say. ArtStore.mm links against this.
static bool g_statfsFails = false;
extern "C" int statfs(const char *path, struct statfs *into) {
    if (g_statfsFails) {
        errno = EIO;
        return -1;
    }
    const int fd = open(path, O_RDONLY | O_CLOEXEC);
    if (fd < 0) return -1;
    const int result = fstatfs(fd, into);
    close(fd);
    return result;
}

namespace {

std::string makeTempDirectory() {
    char pattern[] = "/tmp/spl_artstore_XXXXXX";
    const char *made = mkdtemp(pattern);
    return made ? made : "";
}

void removeAll(const std::string &path) {
    [[NSFileManager defaultManager] removeItemAtPath:@(path.c_str()) error:nil];
}

bool exists(const std::string &path) {
    struct stat info;
    return lstat(path.c_str(), &info) == 0;
}

std::vector<uint8_t> readBytes(const std::string &path) {
    std::ifstream file(path, std::ios::binary);
    return std::vector<uint8_t>((std::istreambuf_iterator<char>(file)), std::istreambuf_iterator<char>());
}

void writeBytes(const std::string &path, const std::vector<uint8_t> &bytes) {
    std::ofstream file(path, std::ios::binary | std::ios::trunc);
    file.write((const char *)bytes.data(), (std::streamsize)bytes.size());
}

// So many days ago.
void setAge(const std::string &path, int days) {
    struct timeval now;
    gettimeofday(&now, nullptr);
    now.tv_sec -= days * 24 * 60 * 60;
    struct timeval times[2] = {now, now};
    utimes(path.c_str(), times);
}

time_t modifiedAt(const std::string &path) {
    struct stat info;
    return stat(path.c_str(), &info) == 0 ? info.st_mtimespec.tv_sec : 0;
}

NSData *payloadOf(size_t length, uint8_t fill = 0x5A) {
    NSMutableData *data = [NSMutableData dataWithLength:length];
    memset(data.mutableBytes, fill, length);
    return data;
}

ArtEntry imageEntry(NSData *payload, uint64_t hash = 7, ArtKind kind = ArtKind::Jpeg) {
    ArtEntry entry;
    entry.kind = kind;
    entry.sourceHash = hash;
    entry.payload = payload;
    return entry;
}

ArtStore::Limits openLimits() {
    ArtStore::Limits limits;
    limits.minFreeBytes = 0;  // Whatever the disk running this has free.
    return limits;
}

// A store on a directory of its own, removed afterwards, with its log lines.
struct Box {
    std::string root = makeTempDirectory();
    std::string directory = root + "/art";
    ShutdownGate gate;
    std::vector<std::string> lines;
    std::unique_ptr<ArtStore> store;

    explicit Box(ArtStore::Limits limits = openLimits()) {
        store = std::make_unique<ArtStore>(directory, limits, gate, [this](const std::string &line) { lines.push_back(line); });
    }
    ~Box() {
        // A test that made it read-only.
        chmod(directory.c_str(), 0755);
        removeAll(root);
    }
};

void testKeys() {
    g_context = "keys";
    CHECK(artStoreKey("mac-volume://AAAA-1/music/a.flac", 0) == artStoreKey("mac-volume://BBBB-2/music/a.flac", 0),
          "two UUIDs of one share give one key");
    CHECK(artStoreKey("mac-volume://AAAA-1/music/a.flac", 0) == "v:music/a.flac#0", "the form");
    CHECK(artStoreKey("mac-volume://AAAA-1/music/a.flac", 0) != artStoreKey("mac-volume://AAAA-1/music/a.flac", 1),
          "a subsong is its own cover");
    CHECK(artStoreKey("mac-volume://AAAA-1/music/a.cue", 12) == "v:music/a.cue#12", "with its number");
    CHECK(artStoreKey("file:///Music/a.flac", 0) == "f:/Music/a.flac#0", "file:// keeps its path as it is");
    CHECK(artStoreKey("file:///Music/a%20b.flac", 0) == "f:/Music/a%20b.flac#0", "with nothing decoded");
    CHECK(artStoreKey("tidal://track/1", 0) == "o:tidal://track/1#0", "any other scheme, whole");
    CHECK(artStoreKey("/Music/a.flac", 0) == "o:/Music/a.flac#0", "a bare path");
    CHECK(artStoreKey("mac-volume://no-slash", 0) == "o:mac-volume://no-slash#0", "a volume with no path has nothing to drop");
    CHECK(artStoreKey(nullptr, 0) == "o:#0", "no path");

    // e + combining acute against the one code point: two names, as the disk has them.
    const std::string nfd = artStoreKey("mac-volume://A/caf\x65\xCC\x81.flac", 0);
    const std::string nfc = artStoreKey("mac-volume://A/caf\xC3\xA9.flac", 0);
    CHECK(nfd == "v:caf\x65\xCC\x81.flac#0", "NFD bytes stay");
    CHECK(nfd != nfc, "and aren't folded into NFC");
}

void testRoundTrip() {
    g_context = "round trip";
    Box box;
    const std::string jpeg = artStoreKey("mac-volume://A/j.flac", 0);
    const std::string png = artStoreKey("mac-volume://A/p.flac", 0);
    const std::string none = artStoreKey("mac-volume://A/n.flac", 0);

    CHECK(!box.store->read(jpeg), "nothing there yet");
    CHECK(!box.store->header(jpeg), "and no header");

    NSData *payload = payloadOf(1000);
    CHECK(box.store->write(jpeg, imageEntry(payload, 0x1122334455667788ull)), "a JPEG is written");
    CHECK(box.store->write(png, imageEntry(payloadOf(10), 9, ArtKind::Png)), "a PNG is written");
    ArtEntry noArt;
    noArt.sourceHash = 123;  // Means nothing here.
    noArt.payload = payloadOf(4);
    CHECK(box.store->write(none, noArt), "no art is written");

    const std::optional<ArtEntry> readBack = box.store->read(jpeg);
    CHECK(readBack.has_value(), "reads back");
    CHECK(readBack && readBack->kind == ArtKind::Jpeg, "its kind");
    CHECK(readBack && readBack->sourceHash == 0x1122334455667788ull, "its hash");
    CHECK(readBack && !readBack->noArtSeen, "no flag");
    CHECK(readBack && [readBack->payload isEqualToData:payload], "its payload");

    const std::optional<ArtEntry> png2 = box.store->read(png);
    CHECK(png2 && png2->kind == ArtKind::Png, "a PNG stays one");

    const std::optional<ArtEntry> none2 = box.store->read(none);
    CHECK(none2 && none2->kind == ArtKind::NoArt, "no art reads as that");
    CHECK(none2 && none2->payload == nil, "with no payload");
    CHECK(none2 && none2->sourceHash == 0, "and a hash of 0");
    CHECK_EQ(readBytes(box.store->pathForTesting(none)).size(), 24, "and is just the header");

    const std::optional<ArtStore::Header> header = box.store->header(jpeg);
    CHECK(header && header->kind == ArtKind::Jpeg && header->sourceHash == 0x1122334455667788ull, "the header alone");

    CHECK(box.store->write(jpeg, imageEntry(payloadOf(20, 1), 2)), "written again");
    const std::optional<ArtEntry> again = box.store->read(jpeg);
    CHECK(again && again->sourceHash == 2 && again->payload.length == 20, "the new one replaces it");

    box.store->remove(jpeg);
    CHECK(!box.store->read(jpeg), "removed");

    const std::string path = box.store->pathForTesting(png);
    const std::string name = path.substr(path.rfind('/') + 1);
    CHECK_EQ(name.size(), 36, "32 hex digits and .art");
    CHECK(path.compare(0, box.directory.size(), box.directory) == 0, "in the directory given");
    CHECK(box.lines.empty(), "nothing to log");
}

void testCorruption() {
    g_context = "corruption";
    Box box;
    const std::string key = artStoreKey("mac-volume://A/c.flac", 0);
    CHECK(box.store->write(key, imageEntry(payloadOf(100))), "written");
    const std::string path = box.store->pathForTesting(key);
    const std::vector<uint8_t> good = readBytes(path);

    const auto expectMiss = [&](const std::vector<uint8_t> &bytes, const char *what) {
        writeBytes(path, bytes);
        bool corrupt = false;
        CHECK(!box.store->read(key, &corrupt), what);
        CHECK(corrupt, "it says so");
        CHECK(!exists(path), "and the file is gone");
    };

    std::vector<uint8_t> bytes = good;
    bytes[0] = 'X';
    expectMiss(bytes, "bad magic");
    bytes = good;
    bytes[3] = '2';
    expectMiss(bytes, "another format");
    bytes = good;
    bytes[4] = 3;
    expectMiss(bytes, "bad kind");
    bytes = good;
    bytes[6] = 1;
    expectMiss(bytes, "reserved bytes set");
    bytes = good;
    bytes[bytes.size() - 1] ^= 0xFF;
    expectMiss(bytes, "a flipped payload byte");
    bytes = good;
    bytes[16] ^= 0xFF;
    expectMiss(bytes, "a flipped payload hash");
    bytes = good;
    bytes.resize(50);
    expectMiss(bytes, "cut short");
    bytes.resize(23);
    expectMiss(bytes, "shorter than a header");
    expectMiss({}, "empty");

    // A kind that needs a payload, with none. The hash of nothing is right, so only the kind can say.
    CHECK(box.store->write(key, imageEntry(nil)), "an image with no payload gets written");
    CHECK(!box.store->read(key), "and doesn't read");
    CHECK(!exists(path), "and goes");

    // No art with a payload of its own, in a file that hashes right.
    ArtEntry withPayload = imageEntry(payloadOf(8));
    CHECK(box.store->write(key, withPayload), "written");
    bytes = readBytes(path);
    bytes[4] = 0;
    writeBytes(path, bytes);
    CHECK(!box.store->read(key), "no art doesn't have a payload");
    CHECK(!exists(path), "and it goes");

    // A directory under that name isn't a file to hand out.
    mkdir(path.c_str(), 0755);
    bool corrupt = false;
    CHECK(!box.store->read(key, &corrupt), "a directory reads as nothing");

    // What the header alone can't see still reads as that header. read() is what removes the file.
    rmdir(path.c_str());
    CHECK(box.store->write(key, imageEntry(payloadOf(100))), "written");
    bytes = readBytes(path);
    bytes[bytes.size() - 1] ^= 0xFF;
    writeBytes(path, bytes);
    CHECK(box.store->header(key).has_value(), "the header is fine");
    CHECK(!box.store->read(key), "the whole file isn't");
    bytes = good;
    bytes[0] = 'X';
    writeBytes(path, bytes);
    CHECK(!box.store->header(key).has_value(), "and a header can be bad too");
    CHECK(box.lines.empty(), "none of this is worth a line");
}

void testFlag() {
    g_context = "the flag byte";
    Box box;
    const std::string key = artStoreKey("mac-volume://A/f.flac", 0);
    CHECK(box.store->write(key, imageEntry(payloadOf(64))), "written");
    const std::string path = box.store->pathForTesting(key);
    const std::vector<uint8_t> before = readBytes(path);

    box.store->setNoArtSeen(key, true);
    std::vector<uint8_t> after = readBytes(path);
    CHECK_EQ(after[5], 1, "bit 0 of byte 5");
    after[5] = before[5];
    CHECK(after == before, "and only that byte");
    const std::optional<ArtEntry> flagged = box.store->read(key);
    CHECK(flagged && flagged->noArtSeen, "reads as set, outside both hashes");
    CHECK(box.store->header(key)->noArtSeen, "in the header as well");

    box.store->setNoArtSeen(key, false);
    CHECK(readBytes(path) == before, "cleared, the file is as it was");
    const std::optional<ArtEntry> cleared = box.store->read(key);
    CHECK(cleared && !cleared->noArtSeen, "and reads as clear");

    box.store->setNoArtSeen(artStoreKey("mac-volume://A/nothing.flac", 0), true);
    CHECK(!exists(box.store->pathForTesting(artStoreKey("mac-volume://A/nothing.flac", 0))), "no file, none made");
}

void testTouch() {
    g_context = "a hit counts as a use";
    Box box;
    const std::string key = artStoreKey("mac-volume://A/t.flac", 0);
    CHECK(box.store->write(key, imageEntry(payloadOf(64))), "written");
    const std::string path = box.store->pathForTesting(key);

    struct timeval now;
    gettimeofday(&now, nullptr);
    setAge(path, 3);
    const time_t old = modifiedAt(path);
    CHECK(box.store->read(key).has_value(), "reads");
    CHECK(modifiedAt(path) > old + 2 * 24 * 60 * 60, "an old one is touched");

    // Under a day: no write for a hit.
    struct timeval recent = now;
    recent.tv_sec -= 3600;
    struct timeval times[2] = {recent, recent};
    utimes(path.c_str(), times);
    const time_t hourAgo = modifiedAt(path);
    CHECK(box.store->read(key).has_value(), "reads");
    CHECK_EQ(modifiedAt(path), hourAgo, "a recent one isn't");

    CHECK(box.store->header(key).has_value(), "a look at the header");
    setAge(path, 3);
    const time_t oldAgain = modifiedAt(path);
    (void)box.store->header(key);
    CHECK_EQ(modifiedAt(path), oldAgain, "isn't a use");
}

void testSweepOrder() {
    g_context = "sweep: the cap";
    ArtStore::Limits limits = openLimits();
    limits.maxBytes = 1 << 20;
    limits.floorBytes = 1 << 20;
    Box box(limits);
    std::vector<std::string> keys;
    for (int i = 0; i < 20; i++) {
        keys.push_back(artStoreKey(("mac-volume://A/" + std::to_string(i) + ".flac").c_str(), 0));
        CHECK(box.store->write(keys[i], imageEntry(payloadOf(64 * 1024))), "written");
        setAge(box.store->pathForTesting(keys[i]), 100 - i);  // keys[0] is the oldest
    }
    // Older than all of them, and not a thing the store made.
    const std::string foreign = box.directory + "/notes.txt";
    writeBytes(foreign, std::vector<uint8_t>(64 * 1024, 1));
    setAge(foreign, 1000);
    // The oldest but one is used, so it's the newest now, and the oldest goes in its place.
    CHECK(box.store->read(keys[1]).has_value(), "reads");
    const uint64_t before = box.store->bytesOnDisk();
    CHECK(before > limits.maxBytes, "over the cap to begin with");

    box.store->sweep();
    box.store->waitForBackgroundForTesting();
    const uint64_t after = box.store->bytesOnDisk();
    CHECK(after <= limits.maxBytes / 10 * 9, "down to 90% of the cap");
    CHECK(after > limits.maxBytes / 10 * 8, "and no further");
    CHECK(!exists(box.store->pathForTesting(keys[0])), "the oldest went");
    CHECK(exists(box.store->pathForTesting(keys[1])), "the one that was used stayed");
    CHECK(!exists(box.store->pathForTesting(keys[2])), "the next oldest went");
    CHECK(exists(box.store->pathForTesting(keys[19])), "the newest stayed");
    CHECK(exists(foreign), "and what isn't an entry is left alone, however old");

    box.store->sweep();
    box.store->waitForBackgroundForTesting();
    CHECK_EQ(box.store->bytesOnDisk(), after, "under the cap a sweep takes nothing");
}

void testSweepEntries() {
    g_context = "sweep: the entries";
    ArtStore::Limits limits = openLimits();
    limits.maxEntries = 5;
    Box box(limits);
    std::vector<std::string> keys;
    for (int i = 0; i < 8; i++) {
        keys.push_back(artStoreKey(("mac-volume://A/" + std::to_string(i) + ".flac").c_str(), 0));
        CHECK(box.store->write(keys[i], ArtEntry{}), "written");
        setAge(box.store->pathForTesting(keys[i]), 100 - i);
    }
    box.store->sweep();
    box.store->waitForBackgroundForTesting();
    for (int i = 0; i < 8; i++) {
        CHECK(exists(box.store->pathForTesting(keys[i])) == (i >= 3), "the oldest over the count");
    }
}

void testSweepLeftovers() {
    g_context = "sweep: temp files and trash";
    Box box;
    const std::string key = artStoreKey("mac-volume://A/l.flac", 0);
    CHECK(box.store->write(key, imageEntry(payloadOf(64))), "written");

    const std::string temp = box.directory + "/0123456789abcdef0123456789abcdef.tmp";
    writeBytes(temp, {1, 2, 3});
    const std::string foreign = box.directory + "/notes.txt";
    writeBytes(foreign, {1});
    const std::string trash = box.directory + ".trash.1.2";
    mkdir(trash.c_str(), 0755);
    writeBytes(trash + "/a.art", {1});
    const std::string neighbour = box.root + "/art.other";
    writeBytes(neighbour, {1});

    box.store->sweep();
    box.store->waitForBackgroundForTesting();
    CHECK(!exists(temp), "a temp file from a crash goes");
    CHECK(!exists(trash), "so does a clear's leftovers");
    CHECK(exists(box.store->pathForTesting(key)), "an entry stays");
    CHECK(exists(foreign), "as does a file that isn't ours");
    CHECK(exists(neighbour), "and a neighbour");

    Box empty;
    empty.store->sweep();
    empty.store->waitForBackgroundForTesting();
    CHECK(!exists(empty.directory), "no directory, none made");
}

// Unknown free space isn't none: with the cap at its floor, one failed call would evict about 90% of a full store.
void testSweepWithNoFreeSpaceToRead() {
    g_context = "sweep: a disk that won't say what's free";
    ArtStore::Limits limits = openLimits();
    limits.maxBytes = 1 << 20;
    limits.floorBytes = 1 << 20;
    limits.minFreeBytes = 1;
    Box box(limits);
    std::vector<std::string> keys;
    for (int i = 0; i < 20; i++) {
        keys.push_back(artStoreKey(("mac-volume://A/" + std::to_string(i) + ".flac").c_str(), 0));
        CHECK(box.store->write(keys[i], imageEntry(payloadOf(64 * 1024))), "written");
    }
    const uint64_t before = box.store->bytesOnDisk();
    CHECK(before > limits.maxBytes, "over the cap to begin with");
    const std::string temp = box.directory + "/0123456789abcdef0123456789abcdef.tmp";
    writeBytes(temp, {1});

    g_statfsFails = true;
    box.store->sweep();
    box.store->waitForBackgroundForTesting();
    const bool refused = !box.store->write(artStoreKey("mac-volume://A/new.flac", 0), imageEntry(payloadOf(64)));
    g_statfsFails = false;

    CHECK(!exists(temp), "what isn't eviction still goes");
    for (const std::string &key : keys) CHECK(exists(box.store->pathForTesting(key)), "every entry stays");
    CHECK(refused, "and a write's guard still says no");
    CHECK_EQ(box.lines.size(), 1, "with its line");

    box.store->sweep();
    box.store->waitForBackgroundForTesting();
    CHECK(box.store->bytesOnDisk() <= limits.maxBytes / 10 * 9, "the next sweep that can read it evicts");
}

// A store's readers wait on this thread, so what a sweep deletes in bulk is deleted off it. Temp files are few, and
// have to be on it, as that's where a write's temp file is known not to be live.
void testSweepDeletesOffThread() {
    g_context = "sweep: its bulk deletes";
    ArtStore::Limits limits = openLimits();
    limits.maxBytes = 1 << 20;
    limits.floorBytes = 1 << 20;
    Box box(limits);
    std::vector<std::string> keys;
    for (int i = 0; i < 20; i++) {
        keys.push_back(artStoreKey(("mac-volume://A/" + std::to_string(i) + ".flac").c_str(), 0));
        CHECK(box.store->write(keys[i], imageEntry(payloadOf(64 * 1024))), "written");
    }
    const std::string trash = box.directory + ".trash.1.2";
    mkdir(trash.c_str(), 0755);
    writeBytes(trash + "/a.art", {1});
    writeBytes(box.directory + "/0123456789abcdef0123456789abcdef.tmp", {1});

    {
        std::lock_guard<std::mutex> lock(g_deletesMutex);
        g_deletes.clear();
    }
    box.store->sweep();
    box.store->waitForBackgroundForTesting();
    size_t evictions = 0;
    size_t onThisThread = 0;
    {
        std::lock_guard<std::mutex> lock(g_deletesMutex);
        for (const auto &deleted : g_deletes) {
            if (deleted.first.find(".art") == std::string::npos) continue;
            evictions++;
            if (pthread_equal(deleted.second, pthread_self())) onThisThread++;
        }
    }
    CHECK(evictions > 2, "entries and the trash's file went");
    CHECK_EQ(onThisThread, 0, "off this thread");
    CHECK(!exists(trash), "the trash went");
    CHECK(box.store->bytesOnDisk() <= limits.maxBytes / 10 * 9, "and it's down to 90% of the cap");
}

// The wait at quit covers the deletes, and they stop at the next file.
void testSweepDeletesStopAtQuit() {
    g_context = "sweep: its bulk deletes at quit";
    ArtStore::Limits limits = openLimits();
    limits.maxBytes = 1 << 20;
    limits.floorBytes = 1 << 20;
    Box box(limits);
    size_t entries = 0;
    for (int i = 0; i < 20; i++) {
        CHECK(box.store->write(artStoreKey(("mac-volume://A/" + std::to_string(i) + ".flac").c_str(), 0), imageEntry(payloadOf(64 * 1024))), "written");
        entries++;
    }
    std::atomic<int> deletes{0};
    {
        std::lock_guard<std::mutex> lock(g_deletesMutex);
        g_onDelete = [&] {
            deletes++;
            box.gate.beginShutdown();
        };
    }
    box.store->sweep();
    box.store->waitForBackgroundForTesting();
    {
        std::lock_guard<std::mutex> lock(g_deletesMutex);
        g_onDelete = nullptr;
    }
    CHECK_EQ(deletes.load(), 1, "the one under way, and no more");
    NSArray<NSString *> *left = [[NSFileManager defaultManager] contentsOfDirectoryAtPath:@(box.directory.c_str()) error:nil];
    CHECK_EQ(left.count, entries - 1, "the rest stay");
}

// art.trash.* is removed by name, so a symlink called that mustn't take what it points at with it. The same for
// one that was the store's directory when a clear renamed it.
void testTrashSymlink() {
    g_context = "a symlink in the trash's name";
    Box box;
    CHECK(box.store->write(artStoreKey("mac-volume://A/l.flac", 0), imageEntry(payloadOf(64))), "written");

    const std::string target = box.root + "/elsewhere";
    mkdir(target.c_str(), 0755);
    writeBytes(target + "/precious.art", {1, 2, 3});
    const std::string link = box.directory + ".trash.1.2";
    CHECK(symlink(target.c_str(), link.c_str()) == 0, "made");

    box.store->sweep();
    box.store->waitForBackgroundForTesting();
    CHECK(exists(target + "/precious.art"), "what it points at stays");
    CHECK(exists(target), "and its directory");

    // A real one beside it still goes.
    const std::string trash = box.directory + ".trash.1.3";
    mkdir(trash.c_str(), 0755);
    writeBytes(trash + "/a.art", {1});
    const std::string inside = trash + "/link.art";
    CHECK(symlink((target + "/precious.art").c_str(), inside.c_str()) == 0, "made");
    box.store->sweep();
    box.store->waitForBackgroundForTesting();
    CHECK(!exists(trash), "a real one goes, the link in it too");
    CHECK(exists(target + "/precious.art"), "and that link's target stays");

    // The store's own directory, as a link: a clear renames the link and deletes nothing behind it.
    Box linked;
    const std::string elsewhere = linked.root + "/real";
    mkdir(elsewhere.c_str(), 0755);
    writeBytes(elsewhere + "/kept.art", {1});
    CHECK(symlink(elsewhere.c_str(), linked.directory.c_str()) == 0, "made");
    linked.store->clear();
    linked.store->waitForBackgroundForTesting();
    CHECK(exists(elsewhere + "/kept.art"), "a clear leaves what the link points at");
}

void testCapFormula() {
    g_context = "the cap";
    const ArtStore::Limits limits;
    const uint64_t GiB = 1ull << 30;
    const uint64_t MiB = 1ull << 20;
    CHECK_EQ(artStoreCap(100 * GiB, 0, limits), GiB, "a roomy disk stops at 1 GiB");
    CHECK_EQ(artStoreCap(11 * GiB, 0, limits), GiB, "11 GiB free would be 1.1, so 1 GiB");
    CHECK_EQ(artStoreCap(5 * GiB, 0, limits), 5 * GiB / 10, "5 GiB free: a tenth");
    CHECK_EQ(artStoreCap(5 * GiB, GiB, limits), 6 * GiB / 10, "what the store holds counts as free");
    CHECK_EQ(artStoreCap(100 * MiB, 0, limits), 128 * MiB, "the floor");
    CHECK_EQ(artStoreCap(0, 0, limits), 128 * MiB, "even with nothing free");
}

void testFreeSpaceGuard() {
    g_context = "the guard on free space";
    ArtStore::Limits limits = openLimits();
    limits.minFreeBytes = UINT64_MAX;
    Box box(limits);
    const std::string key = artStoreKey("mac-volume://A/g.flac", 0);
    CHECK(!box.store->write(key, imageEntry(payloadOf(64))), "no room, no write");
    CHECK(!exists(box.store->pathForTesting(key)), "no file");
    CHECK(!box.store->write(key, imageEntry(payloadOf(64))), "again");
    CHECK_EQ(box.lines.size(), 1, "and one line for all of them");
}

void testReadOnlyDirectory() {
    g_context = "a directory that refuses";
    Box box;
    const std::string first = artStoreKey("mac-volume://A/1.flac", 0);
    CHECK(box.store->write(first, imageEntry(payloadOf(64))), "written while it could");
    chmod(box.directory.c_str(), 0555);
    const std::string second = artStoreKey("mac-volume://A/2.flac", 0);
    CHECK(!box.store->write(second, imageEntry(payloadOf(64))), "refused");
    CHECK(!box.store->write(artStoreKey("mac-volume://A/3.flac", 0), imageEntry(payloadOf(64))), "refused again");
    CHECK_EQ(box.lines.size(), 1, "logs once");
    CHECK(box.store->read(first).has_value(), "what's there still reads");
    CHECK(!box.store->replace(first, imageEntry(payloadOf(32), 9)), "a replacement is refused too");
    CHECK(box.store->read(first).has_value(), "and can't take the row away, as the delete is refused as well");
}

// A recheck's other bytes that can't be written: the read that follows has to find nothing, or it brings
// the old cover back as up to date.
void testRefusedReplace() {
    g_context = "a replacement that's refused";
    Box box;
    const std::string key = artStoreKey("mac-volume://A/r.flac", 0);
    const std::string other = artStoreKey("mac-volume://A/s.flac", 0);
    CHECK(box.store->write(key, imageEntry(payloadOf(64), 1)), "the old row");
    CHECK(box.store->write(other, imageEntry(payloadOf(64), 2)), "another");
    CHECK(box.store->replace(key, imageEntry(payloadOf(32), 3)), "with room it's written");
    CHECK_EQ(box.store->read(key)->sourceHash, 3, "and read");

    ArtStore::Limits limits = openLimits();
    limits.minFreeBytes = UINT64_MAX;
    std::vector<std::string> lines;
    ArtStore full(box.directory, limits, box.gate, [&lines](const std::string &line) { lines.push_back(line); });
    CHECK(!full.replace(key, imageEntry(payloadOf(32), 4)), "with no room it isn't");
    CHECK(!full.read(key).has_value(), "and a read finds nothing");
    CHECK(!exists(box.store->pathForTesting(key)), "no file");
    CHECK(full.read(other).has_value(), "another row stays");
    CHECK(!full.replace(key, ArtEntry{}), "the same with nothing there");
    CHECK_EQ(lines.size(), 1, "one line for all of them");

    CHECK(box.store->write(key, imageEntry(payloadOf(64), 1)), "the row again");
    box.gate.beginShutdown();
    CHECK(!full.replace(key, imageEntry(payloadOf(32), 4)), "at quit it isn't written");
    CHECK(exists(box.store->pathForTesting(key)), "and what's there isn't touched, as nothing was refused");
}

// A write and a replace each take a place in the gate, and a quit can come between them. Then write says no with
// nothing refused, and that mustn't cost a good row. A test can't get in between those two, so this closes the gate
// at the next point it can reach, from the line a refused write logs.
void testGateClosesDuringReplace() {
    g_context = "the gate closing during a replacement";
    Box box;
    const std::string key = artStoreKey("mac-volume://A/g.flac", 0);
    CHECK(box.store->write(key, imageEntry(payloadOf(64), 1)), "the row");
    const std::vector<uint8_t> before = readBytes(box.store->pathForTesting(key));

    ArtStore::Limits limits = openLimits();
    limits.minFreeBytes = UINT64_MAX;
    ArtStore full(box.directory, limits, box.gate, [&box](const std::string &) { box.gate.beginShutdown(); });
    CHECK(!full.replace(key, imageEntry(payloadOf(32), 2)), "not written");
    CHECK(readBytes(box.store->pathForTesting(key)) == before, "and the row is as it was");
}

void testBackupExclusion() {
    g_context = "not in backups";
    Box box;
    CHECK(box.store->write(artStoreKey("mac-volume://A/b.flac", 0), imageEntry(payloadOf(64))), "written");
    NSURL *url = [NSURL fileURLWithPath:@(box.directory.c_str()) isDirectory:YES];
    NSNumber *excluded = nil;
    [url getResourceValue:&excluded forKey:NSURLIsExcludedFromBackupKey error:nil];
    CHECK(excluded.boolValue, "set when the directory is made");

    box.store->clear();
    box.store->waitForBackgroundForTesting();
    url = [NSURL fileURLWithPath:@(box.directory.c_str()) isDirectory:YES];
    excluded = nil;
    [url getResourceValue:&excluded forKey:NSURLIsExcludedFromBackupKey error:nil];
    CHECK(excluded.boolValue, "and when a clear makes it again");
}

void testClear() {
    g_context = "clear";
    Box box;
    std::vector<std::string> keys;
    for (int i = 0; i < 10; i++) {
        keys.push_back(artStoreKey(("mac-volume://A/" + std::to_string(i) + ".flac").c_str(), 0));
        CHECK(box.store->write(keys[i], imageEntry(payloadOf(4096))), "written");
    }
    CHECK(box.store->bytesOnDisk() >= 10 * 4096, "bytes counted");

    box.store->clear();
    CHECK(!box.store->read(keys[0]), "gone at once");
    CHECK_EQ(box.store->bytesOnDisk(), 0, "nothing counted");
    CHECK(box.store->write(keys[0], imageEntry(payloadOf(64))), "and it works from there");
    CHECK(box.store->read(keys[0]).has_value(), "and reads");

    box.store->waitForBackgroundForTesting();
    NSArray<NSString *> *left = [[NSFileManager defaultManager] contentsOfDirectoryAtPath:@(box.root.c_str()) error:nil];
    CHECK_EQ(left.count, 1, "the old directory is deleted, off the thread");

    Box never;
    never.store->clear();
    never.store->waitForBackgroundForTesting();
    CHECK(exists(never.directory), "a store with no directory yet ends up with one");
}

void testGateClosed() {
    g_context = "after quit has begun";
    Box box;
    const std::string key = artStoreKey("mac-volume://A/q.flac", 0);
    CHECK(box.store->write(key, imageEntry(payloadOf(64))), "written");
    const std::string temp = box.directory + "/0123456789abcdef0123456789abcdef.tmp";
    writeBytes(temp, {1});
    const std::vector<uint8_t> before = readBytes(box.store->pathForTesting(key));

    box.gate.beginShutdown();
    const std::string other = artStoreKey("mac-volume://A/r.flac", 0);
    CHECK(!box.store->write(other, imageEntry(payloadOf(64))), "no write");
    CHECK(!exists(box.store->pathForTesting(other)), "no file");
    box.store->setNoArtSeen(key, true);
    CHECK(readBytes(box.store->pathForTesting(key)) == before, "no flag");
    box.store->sweep();
    box.store->waitForBackgroundForTesting();
    CHECK(exists(temp), "no sweep");
    box.store->clear();
    box.store->waitForBackgroundForTesting();
    CHECK(box.store->read(key).has_value(), "no clear, and a read still works");
}

// What a user's disk holds already: read as it was meant, and written again to the byte.
void testOldStore() {
    g_context = "a store from an earlier version";
    const std::string here(__FILE__);
    const std::string fixture = here.substr(0, here.rfind('/')) + "/../../../core/simplaylist/tests/fixtures/art-store";
    Box box;
    CHECK([[NSFileManager defaultManager] copyItemAtPath:@(fixture.c_str()) toPath:@(box.directory.c_str()) error:nil], "copied");
    Box fresh;
    std::ifstream index(fixture + "/index.tsv");
    std::string line;
    int rows = 0;
    while (std::getline(index, line)) {
        rows++;
        std::vector<std::string> f;
        std::istringstream fields(line);
        for (std::string field; std::getline(fields, field, '\t');) f.push_back(field);
        CHECK_EQ(f.size(), 8, "the fixture's columns");
        const std::string key = artStoreKey(f[0].c_str(), (uint32_t)std::stoul(f[1]));
        CHECK(key == f[2], "the key");
        const std::string path = box.store->pathForTesting(key);
        CHECK(path == box.directory + "/" + f[3], "the file's name");
        const std::vector<uint8_t> before = readBytes(path);
        bool corrupt = false;
        const auto entry = box.store->read(key, &corrupt);
        CHECK(entry && !corrupt, "it reads");
        if (!entry) continue;
        CHECK_EQ((int)entry->kind, std::stoi(f[4]), "its kind");
        CHECK_EQ(entry->noArtSeen, f[5] == "1", "its flag");
        CHECK(entry->sourceHash == std::stoull(f[6], nullptr, 16), "its source");
        const auto header = box.store->header(key);
        CHECK(header && header->kind == entry->kind && header->noArtSeen == entry->noArtSeen && header->sourceHash == entry->sourceHash,
              "the header says the same");
        CHECK(readBytes(path) == before, "a read changes nothing in it");
        CHECK(fresh.store->write(key, *entry), "written");
        CHECK(readBytes(fresh.store->pathForTesting(key)) == before, "to the byte");
    }
    CHECK_EQ(rows, 4, "a JPEG, a PNG, one with the flag, and no art");
    box.store->sweep();
    box.store->waitForBackgroundForTesting();
    CHECK(box.store->read(artStoreKey("tidal://track/1001", 0)).has_value(), "a sweep keeps them");
}

// What the panel says about it in the console, and in the preferences.
void testWords() {
    g_context = "what it logs";
    const std::string key = artStoreKey("mac-volume://A/w.flac", 0);
    ArtStore::Limits limits = openLimits();
    limits.minFreeBytes = 5000000ull << 30;
    Box full(limits);
    CHECK(!full.store->write(key, ArtEntry{}), "refused");
    CHECK(full.lines == std::vector<std::string>{"album art cache isn't saving: under 5000000 GiB free on the disk"}, "too little free");
    Box silent;
    g_statfsFails = true;
    CHECK(!silent.store->write(key, ArtEntry{}), "refused");
    g_statfsFails = false;
    CHECK(silent.lines == std::vector<std::string>{"album art cache isn't saving: can't read the disk's free space"}, "none to be read");
    Box closed;
    CHECK(closed.store->write(key, ArtEntry{}), "written");
    chmod(closed.directory.c_str(), 0555);
    CHECK(!closed.store->write(key, ArtEntry{}), "refused");
    CHECK(closed.lines == std::vector<std::string>{"album art cache isn't saving to disk: Permission denied"}, "the system's words");
}

void testBytes() {
    g_context = "bytes on the disk";
    Box box;
    uint64_t blocks = 0;
    const auto add = [&](const std::string &path) {
        struct stat info;
        CHECK(stat(path.c_str(), &info) == 0, "there");
        blocks += (uint64_t)info.st_blocks * 512;
    };
    int i = 0;
    for (const size_t length : {(size_t)1, (size_t)4072, (size_t)4073, (size_t)70000, (size_t)300001}) {
        const std::string key = artStoreKey(("mac-volume://A/" + std::to_string(i++)).c_str(), 0);
        CHECK(box.store->write(key, imageEntry(payloadOf(length))), "written");
        add(box.store->pathForTesting(key));
    }
    writeBytes(box.directory + "/left.tmp", std::vector<uint8_t>(5000, 1));
    add(box.directory + "/left.tmp");
    writeBytes(box.directory + "/notes.txt", std::vector<uint8_t>(5000, 1));
    CHECK_EQ(box.store->bytesOnDisk(), blocks, "by blocks: entries and temp files, and nothing else");
}

void testDecisionTable() {
    g_context = "what an answer does";
    const uint64_t kHash = 42;
    const ArtStored none;
    ArtStored image;
    image.present = true;
    image.kind = ArtKind::Jpeg;
    image.sourceHash = kHash;
    ArtStored imageFlagged = image;
    imageFlagged.noArtSeen = true;
    ArtStored noArt;
    noArt.present = true;
    noArt.kind = ArtKind::NoArt;

    const struct {
        ArtAnswer answer;
        bool reachable;
        ArtStored stored;
        uint64_t hash;
        bool seenThisSession;
        ArtDecision::Write write;
        ArtDecision::Show show;
        const char *what;
    } kRows[] = {
        {ArtAnswer::Image, true, none, kHash, false, ArtDecision::WriteImage, ArtDecision::Image, "image, nothing stored"},
        {ArtAnswer::Image, true, image, kHash, false, ArtDecision::None, ArtDecision::Keep, "image, same hash"},
        {ArtAnswer::Image, true, imageFlagged, kHash, false, ArtDecision::ClearSeen, ArtDecision::Keep, "image, same hash, flag set"},
        {ArtAnswer::Image, true, imageFlagged, kHash, true, ArtDecision::ClearSeen, ArtDecision::Keep, "also when set this session"},
        {ArtAnswer::Image, true, image, kHash + 1, false, ArtDecision::WriteImage, ArtDecision::Image, "image, another hash"},
        {ArtAnswer::Image, true, imageFlagged, kHash + 1, false, ArtDecision::WriteImage, ArtDecision::Image, "another hash, flag set"},
        {ArtAnswer::Image, true, noArt, kHash, false, ArtDecision::WriteImage, ArtDecision::Image, "image, no art stored"},
        {ArtAnswer::Image, false, none, kHash, false, ArtDecision::WriteImage, ArtDecision::Image, "an image needs no reachability"},
        {ArtAnswer::NotFound, true, none, 0, false, ArtDecision::WriteNoArt, ArtDecision::Negative, "not found, nothing stored"},
        {ArtAnswer::NotFound, true, noArt, 0, false, ArtDecision::None, ArtDecision::Keep, "not found, no art stored"},
        {ArtAnswer::NotFound, true, image, 0, false, ArtDecision::SetSeen, ArtDecision::Keep, "not found, image: the first"},
        {ArtAnswer::NotFound, true, imageFlagged, 0, true, ArtDecision::None, ArtDecision::Keep, "the second, this session"},
        {ArtAnswer::NotFound, true, imageFlagged, 0, false, ArtDecision::WriteNoArt, ArtDecision::Negative, "the second, an earlier launch"},
        {ArtAnswer::NotFound, false, none, 0, false, ArtDecision::None, ArtDecision::RetryLater, "not reachable, nothing stored"},
        {ArtAnswer::NotFound, false, image, 0, false, ArtDecision::None, ArtDecision::Keep, "not reachable, image"},
        {ArtAnswer::NotFound, false, imageFlagged, 0, false, ArtDecision::None, ArtDecision::Keep, "not reachable, image, flag set"},
        {ArtAnswer::NotFound, false, noArt, 0, false, ArtDecision::None, ArtDecision::Keep, "not reachable, no art"},
        {ArtAnswer::Failed, true, none, 0, false, ArtDecision::None, ArtDecision::RetryLater, "failed, nothing stored"},
        {ArtAnswer::Failed, false, none, 0, false, ArtDecision::None, ArtDecision::RetryLater, "failed and not reachable"},
        {ArtAnswer::Failed, true, image, 0, false, ArtDecision::None, ArtDecision::Keep, "failed, image"},
        {ArtAnswer::Failed, true, imageFlagged, 0, false, ArtDecision::None, ArtDecision::Keep, "failed, image, flag set"},
        {ArtAnswer::Failed, true, noArt, 0, false, ArtDecision::None, ArtDecision::Keep, "failed, no art"},
        {ArtAnswer::Aborted, true, none, 0, false, ArtDecision::None, ArtDecision::Keep, "aborted, nothing stored"},
        {ArtAnswer::Aborted, true, image, 0, false, ArtDecision::None, ArtDecision::Keep, "aborted, image"},
        {ArtAnswer::Aborted, true, imageFlagged, 0, false, ArtDecision::None, ArtDecision::Keep, "aborted, image, flag set"},
        {ArtAnswer::Aborted, true, noArt, 0, false, ArtDecision::None, ArtDecision::Keep, "aborted, no art"},
    };
    for (const auto &row : kRows) {
        const ArtDecision decision = decideArtAction(row.answer, row.reachable, row.stored, row.hash, row.seenThisSession);
        CHECK(decision.write == row.write, row.what);
        CHECK(decision.show == row.show, row.what);
    }
}

}  // namespace

int main() {
    @autoreleasepool {
        testKeys();
        testRoundTrip();
        testCorruption();
        testFlag();
        testTouch();
        testSweepOrder();
        testSweepEntries();
        testSweepLeftovers();
        testSweepWithNoFreeSpaceToRead();
        testSweepDeletesOffThread();
        testSweepDeletesStopAtQuit();
        testTrashSymlink();
        testCapFormula();
        testFreeSpaceGuard();
        testReadOnlyDirectory();
        testRefusedReplace();
        testGateClosesDuringReplace();
        testBackupExclusion();
        testClear();
        testGateClosed();
        testOldStore();
        testWords();
        testBytes();
        testDecisionTable();
    }
    TEST_MAIN_END();
}
