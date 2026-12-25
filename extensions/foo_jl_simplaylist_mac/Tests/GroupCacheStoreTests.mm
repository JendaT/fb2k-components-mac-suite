//
//  GroupCacheStoreTests.mm
//  foo_simplaylist_mac
//
//  The LRU and the files, in a temporary directory, with a real queue. A hook holds the queue
//  still where a test needs a write to be on its way.
//
// TEST_DEPS: src/Core/GroupCacheCodec.mm
// TEST_DEPS: src/Core/GroupLists.mm ../../shared/mac/MacBridge.mm
// TEST_CFLAGS: -DJL_OBJC_PREFIX=foo_jl_simplaylist
// TEST_FRAMEWORKS: AppKit

#import <Foundation/Foundation.h>
#import "../src/Core/GroupCacheCodec.h"
#import "../src/Core/GroupCacheStore.h"
#import "TestHarness.h"

#include "../src/Core/AtomicFile.h"

#include <chrono>
#include <fstream>
#include <set>
#include <sstream>
#include <string>
#include <sys/stat.h>
#include <sys/time.h>
#include <unistd.h>
#include <vector>

using namespace simplaylist;

namespace {

const std::string kSpec = std::string("H\0S\0" "1", 5);
const std::string kOtherSpec = std::string("X\0S\0" "1", 5);

PlaylistRef refNumbered(int n) {
    PlaylistRef ref;
    ref.bytes[0] = (uint8_t)(n + 1);
    ref.bytes[15] = (uint8_t)(n + 1);
    return ref;
}

GroupLayoutPtr layoutOf(size_t itemCount, uint64_t fingerprint = 1, const std::string &spec = kSpec, size_t groupSize = 5) {
    std::vector<int64_t> starts;
    std::vector<std::string> headers;
    std::vector<double> durations;
    for (size_t i = 0; i < itemCount; i += groupSize) {
        starts.push_back(i);
        headers.push_back("Album " + std::to_string(i));
        durations.push_back(120.5);
    }
    GroupLayout layout = makeGroupLayout(itemCount, itemCount, starts, headers, {}, {});
    layout.groupDurations = durations;
    layout.specKey = spec;
    layout.fingerprint = fingerprint;
    return std::make_shared<const GroupLayout>(std::move(layout));
}

std::string readText(const std::string &path) {
    std::ifstream file(path);
    std::stringstream text;
    text << file.rdbuf();
    return text.str();
}

void writeText(const std::string &path, const std::string &text) {
    std::ofstream file(path);
    file << text;
}

bool fileExists(const std::string &path) {
    struct stat info;
    return stat(path.c_str(), &info) == 0;
}

time_t modifiedTime(const std::string &path) {
    struct stat info;
    return stat(path.c_str(), &info) == 0 ? info.st_mtime : -1;
}

void setModified(const std::string &path, time_t when) {
    struct timeval times[2] = {{when, 0}, {when, 0}};
    utimes(path.c_str(), times);
}

// A directory of its own per test, gone at the end.
struct Sandbox {
    std::string directory;
    ShutdownGate gate;
    std::vector<std::string> logged;

    Sandbox() {
        NSString *path = [NSTemporaryDirectory() stringByAppendingPathComponent:[NSUUID UUID].UUIDString];
        directory = std::string(path.UTF8String) + "/simplaylist_layout";
    }
    ~Sandbox() {
        [[NSFileManager defaultManager] removeItemAtPath:@(directory.c_str()).stringByDeletingLastPathComponent error:nil];
    }
    std::unique_ptr<GroupCacheStore> store(GroupCacheStore::Limits limits = {}) {
        return std::make_unique<GroupCacheStore>(directory, limits, gate, [this](const std::string &line) { logged.push_back(line); });
    }
    std::string path(const PlaylistRef &ref) const { return directory + "/" + ref.toString() + ".json"; }
    void makeDirectory() {
        [[NSFileManager defaultManager] createDirectoryAtPath:@(directory.c_str()) withIntermediateDirectories:YES attributes:nil error:nil];
    }
};

struct QueueHold {
    dispatch_semaphore_t entered = dispatch_semaphore_create(0);
    dispatch_semaphore_t released = dispatch_semaphore_create(0);
    std::function<void()> hook() {
        dispatch_semaphore_t e = entered, r = released;
        return [e, r] {
            dispatch_semaphore_signal(e);
            dispatch_semaphore_wait(r, DISPATCH_TIME_FOREVER);
        };
    }
    void waitUntilEntered() { dispatch_semaphore_wait(entered, DISPATCH_TIME_FOREVER); }
    void release(int times = 1) {
        for (int i = 0; i < times; i++) dispatch_semaphore_signal(released);
    }
};

}  // namespace

int main() {
    @autoreleasepool {
        const PlaylistRef a = refNumbered(1), b = refNumbered(2), c = refNumbered(3);

        {
            g_context = "a file outlives the store";
            Sandbox box;
            {
                auto store = box.store();
                CHECK(!store->lookup(a, kSpec, 50, 0).has_value(), "nothing yet");
                CHECK_EQ(store->counts().fileReads, 0, "no file to read");
                store->put(a, layoutOf(50), 7, store->markSequence());
                store->waitForQueueForTesting();
                CHECK(fileExists(box.path(a)), "the first full layout goes to disk at once");
                CHECK_EQ(store->counts().fileWrites, 1, "one write");
            }
            auto store = box.store();
            const auto hit = store->lookup(a, kSpec, 50, 7);
            CHECK(hit.has_value(), "a later launch hits");
            if (hit) {
                CHECK(equalRaw(*hit->layout, *layoutOf(50)), "the same layout");
                CHECK(!hit->clean(), "a file is never clean, whatever the epoch");
                CHECK(hit->freshness == GroupCacheStore::Freshness::FromFile, "and says so");
            }
            CHECK_EQ(store->counts().fileReads, 1, "read once");
            CHECK(store->lookup(a, kSpec, 50, 7).has_value(), "and again");
            CHECK_EQ(store->counts().fileReads, 1, "from memory");
        }

        {
            g_context = "what makes a miss";
            Sandbox box;
            box.store()->put(a, layoutOf(50), 0, 0);
            auto store = box.store();
            CHECK(!store->lookup(a, kOtherSpec, 50, 0).has_value(), "another spec, file");
            CHECK(!store->lookup(a, kSpec, 51, 0).has_value(), "another count, file");
            CHECK(store->lookup(a, kSpec, 50, 0).has_value(), "the right ones");
            CHECK(!store->lookup(a, kOtherSpec, 50, 0).has_value(), "another spec, memory");
            CHECK(!store->lookup(a, kSpec, 51, 0).has_value(), "another count, memory");

            // P9-5: the same header and subgroup with a group pattern is another spec, and the file written under it
            // is no hit for the spec without one.
            GroupSpec plain;
            plain.headerPattern = "H";
            plain.subgroupPattern = "S";
            GroupSpec keyed = plain;
            keyed.groupPattern = "G";
            CHECK(plain.key() == kSpec, "the plain spec is kSpec");
            CHECK(!store->lookup(a, keyed.key(), 50, 0).has_value(), "only the group pattern differs: a miss, memory");
            Sandbox keyedBox;
            keyedBox.store()->put(a, layoutOf(50, 1, keyed.key()), 0, 0);
            auto keyedStore = keyedBox.store();
            CHECK(!keyedStore->lookup(a, plain.key(), 50, 0).has_value(), "the file under the group pattern's key: no hit without it");
            CHECK(keyedStore->lookup(a, keyed.key(), 50, 0).has_value(), "and a hit with it");
        }

        {
            g_context = "bad files";
            Sandbox box;
            box.makeDirectory();
            for (const std::string &text : {std::string(""), std::string("{"), std::string("[]"), std::string("{\"v\":1,\"itemCount\":50}")}) {
                writeText(box.path(a), text);
                auto store = box.store();
                CHECK(!store->lookup(a, kSpec, 50, 0).has_value(), text.c_str());
            }
            [[NSFileManager defaultManager] removeItemAtPath:@(box.path(a).c_str()) error:nil];
            mkdir(box.path(a).c_str(), 0755);
            auto store = box.store();
            CHECK(!store->lookup(a, kSpec, 50, 0).has_value(), "a directory where the file goes");
        }

        {
            g_context = "the decode cap";
            Sandbox box;
            box.store()->put(a, layoutOf(50), 0, 0);
            const size_t size = readText(box.path(a)).size();
            GroupCacheStore::Limits limits;
            limits.syncDecodeCap = size - 1;
            auto small = box.store(limits);
            CHECK(!small->lookup(a, kSpec, 50, 0).has_value(), "a file over it is a miss");
            CHECK_EQ(small->counts().fileReads, 0, "and isn't read");
            limits.syncDecodeCap = size;
            auto exact = box.store(limits);
            CHECK(exact->lookup(a, kSpec, 50, 0).has_value(), "one at it isn't");
        }

        {
            g_context = "the file cap";
            Sandbox box;
            box.store()->put(a, layoutOf(50), 0, 0);
            CHECK(fileExists(box.path(a)), "a small one is there");

            GroupCacheStore::Limits limits;
            limits.fileCap = 100;
            auto store = box.store(limits);
            CHECK(!store->lookup(a, kSpec, 50, 0).has_value(), "over the cap, a file isn't read");
            store->put(a, layoutOf(50, 2), 0, store->markSequence());
            store->waitForQueueForTesting();
            CHECK(!fileExists(box.path(a)), "too big to write, and the old one can't stay");
            CHECK_EQ(store->counts().fileWrites, 0, "not written");
            CHECK(store->lookup(a, kSpec, 50, 0).has_value(), "memory still has it");
            store->saveIfNeeded(a);
            store->waitForQueueForTesting();
            CHECK_EQ(store->counts().filesRemoved, 1, "and it isn't tried again");
        }

        {
            g_context = "writes";
            Sandbox box;
            auto store = box.store();
            store->put(a, layoutOf(50), 0, store->markSequence());
            store->waitForQueueForTesting();
            CHECK_EQ(store->counts().fileWrites, 1, "the first");

            store->put(a, layoutOf(50), 0, store->markSequence());
            store->saveIfNeeded(a);
            store->waitForQueueForTesting();
            CHECK_EQ(store->counts().fileWrites, 1, "no change, no write");

            const std::string before = readText(box.path(a));
            store->put(a, layoutOf(50, 2), 0, store->markSequence());
            store->waitForQueueForTesting();
            CHECK_EQ(store->counts().fileWrites, 1, "a change waits for a save point");
            CHECK(readText(box.path(a)) == before, "so the file's as it was");

            store->saveIfNeeded(a);
            store->waitForQueueForTesting();
            CHECK_EQ(store->counts().fileWrites, 2, "switch-away writes it");
            CHECK(readText(box.path(a)) != before, "the new one");
            store->saveIfNeeded(a);
            store->waitForQueueForTesting();
            CHECK_EQ(store->counts().fileWrites, 2, "once");

            store->saveIfNeeded(refNumbered(40));
            store->waitForQueueForTesting();
            CHECK_EQ(store->counts().fileWrites, 2, "nothing for a playlist it doesn't hold");
        }

        {
            g_context = "from a file, nothing to write";
            Sandbox box;
            box.store()->put(a, layoutOf(50), 0, 0);
            auto store = box.store();
            const auto hit = store->lookup(a, kSpec, 50, 0);
            store->put(a, hit->layout, 3, store->markSequence());
            store->saveIfNeeded(a);
            store->flush(1);
            CHECK_EQ(store->counts().fileWrites, 0, "validated and the same");

            // A different one has to reach the file, even with one there.
            store->put(a, layoutOf(50, 9), 3, store->markSequence());
            CHECK_EQ(store->counts().fileWrites, 0, "not at once");
            store->flush(1);
            CHECK_EQ(store->counts().fileWrites, 1, "by quit at the latest");
            auto later = box.store();
            const auto again = later->lookup(a, kSpec, 50, 0);
            CHECK(again && again->layout->fingerprint == 9, "the new one's what's there");
        }

        {
            g_context = "any of these counts as a change";
            Sandbox box;
            auto store = box.store();
            store->put(a, layoutOf(50), 0, store->markSequence());
            store->waitForQueueForTesting();
            size_t writes = store->counts().fileWrites;

            store->put(a, layoutOf(50, 2), 0, store->markSequence());
            store->saveIfNeeded(a);
            store->waitForQueueForTesting();
            CHECK_EQ(store->counts().fileWrites, ++writes, "the fingerprint");

            store->put(a, layoutOf(50, 2, kOtherSpec), 0, store->markSequence());
            store->saveIfNeeded(a);
            store->waitForQueueForTesting();
            CHECK_EQ(store->counts().fileWrites, ++writes, "the spec");

            GroupLayout durations = *layoutOf(50, 2, kOtherSpec);
            std::vector<double> others = durations.groupDurations.values();
            others[0] = 999;
            durations.groupDurations = others;
            store->put(a, std::make_shared<const GroupLayout>(durations), 0, store->markSequence());
            store->saveIfNeeded(a);
            store->waitForQueueForTesting();
            CHECK_EQ(store->counts().fileWrites, ++writes, "a duration");

            store->put(a, layoutOf(55, 2, kOtherSpec), 0, store->markSequence());
            store->saveIfNeeded(a);
            store->waitForQueueForTesting();
            CHECK_EQ(store->counts().fileWrites, ++writes, "the groups");
        }

        {
            g_context = "only full layouts";
            Sandbox box;
            auto store = box.store();
            store->put(a, nullptr, 0, store->markSequence());
            store->put(a, std::make_shared<const GroupLayout>(flatLayout(50)), 0, store->markSequence());
            GroupLayout prefix = *layoutOf(50);
            prefix.detectedEnd = 20;
            store->put(a, std::make_shared<const GroupLayout>(prefix), 0, store->markSequence());
            GroupLayout window = *layoutOf(50);
            window.detectedBegin = 20;
            store->put(a, std::make_shared<const GroupLayout>(window), 0, store->markSequence());
            CHECK_EQ(store->entryCount(), 0, "none of these");
            store->waitForQueueForTesting();
            CHECK_EQ(store->counts().fileWrites, 0, "nothing written");
        }

        {
            g_context = "clean and dirty";
            Sandbox box;
            auto store = box.store();
            using Freshness = GroupCacheStore::Freshness;
            store->put(a, layoutOf(50), 5, store->markSequence());
            CHECK(store->lookup(a, kSpec, 50, 5)->clean(), "validated at this epoch");
            CHECK(store->lookup(a, kSpec, 50, 6)->freshness == Freshness::OtherEpoch, "another epoch");
            store->markDirty(a);
            CHECK(store->lookup(a, kSpec, 50, 5)->freshness == Freshness::Marked, "marked");
            CHECK(store->lookup(a, kSpec, 50, 6)->freshness == Freshness::Marked, "marked wins over another epoch");
            store->put(a, layoutOf(50), 5, store->markSequence());
            CHECK(store->lookup(a, kSpec, 50, 5)->clean(), "validated again: a put clears the mark");
            store->markDirty(refNumbered(40));  // not held: kept for a put to come
            CHECK(!store->lookup(refNumbered(40), kSpec, 50, 5).has_value(), "and nothing comes of it until then");
            store->waitForQueueForTesting();
            const size_t writes = store->counts().fileWrites;
            store->markDirty(a);
            store->put(a, layoutOf(50), 6, store->markSequence());
            CHECK(store->lookup(a, kSpec, 50, 6)->clean(), "the same layout at a new epoch: clean there");
            store->saveIfNeeded(a);
            store->waitForQueueForTesting();
            CHECK_EQ(store->counts().fileWrites, writes, "with nothing written: only the stamp moved");
        }

        {
            // A job reads the list, the host switches away, an item event marks the playlist, and the job's answer,
            // queued on main ahead of the panel's switch, puts what it read before the event.
            g_context = "a mark newer than the put's read";
            Sandbox box;
            auto store = box.store();
            using Freshness = GroupCacheStore::Freshness;
            store->put(a, layoutOf(50), 5, store->markSequence());
            const uint64_t read = store->markSequence();  // the job's tracks taken
            store->markDirty(a);                          // then the event
            store->put(a, layoutOf(50), 5, read);         // then its answer
            CHECK(store->lookup(a, kSpec, 50, 5)->freshness == Freshness::Marked, "a put that read before the mark leaves it");
            store->put(a, layoutOf(50), 5, read);
            CHECK(store->lookup(a, kSpec, 50, 5)->freshness == Freshness::Marked, "however many such puts come");
            const uint64_t after = store->markSequence();
            store->put(a, layoutOf(50), 5, after);
            CHECK(store->lookup(a, kSpec, 50, 5)->clean(), "a put whose read came after the mark clears it");

            const uint64_t beforeB = store->markSequence();
            store->markDirty(b);
            store->put(a, layoutOf(50), 5, beforeB);
            CHECK(store->lookup(a, kSpec, 50, 5)->clean(), "a mark on another playlist is nothing to this one");

            store->markDirty(a);
            const uint64_t readAfterMark = store->markSequence();
            store->markDirty(a);
            store->put(a, layoutOf(50), 5, readAfterMark);
            CHECK(store->lookup(a, kSpec, 50, 5)->freshness == Freshness::Marked, "the newest mark is what a read has to pass");
            CHECK(store->lookup(a, kSpec, 50, 6)->freshness == Freshness::Marked, "and it wins over another epoch, as any mark does");
        }

        {
            // A first open that missed: nothing's held while its job reads, so the mark has no entry to go on.
            g_context = "a mark before a playlist's first put";
            Sandbox box;
            auto store = box.store();
            using Freshness = GroupCacheStore::Freshness;
            const uint64_t read = store->markSequence();
            store->markDirty(c);
            CHECK_EQ(store->entryCount(), 0, "nothing held");
            store->put(c, layoutOf(70), 5, read);
            CHECK(store->lookup(c, kSpec, 70, 5)->freshness == Freshness::Marked, "the first put, read before the mark, isn't clean");
            store->put(c, layoutOf(70), 5, store->markSequence());
            CHECK(store->lookup(c, kSpec, 70, 5)->clean(), "one read after it is");
            store->put(b, layoutOf(60), 5, read);
            CHECK(store->lookup(b, kSpec, 60, 5)->clean(), "a first put for a playlist nobody marked is clean whenever it read");
        }

        {
            g_context = "the sweep lets go of the marks of playlists that are gone";
            Sandbox box;
            box.makeDirectory();
            auto store = box.store();
            const uint64_t read = store->markSequence();
            store->markDirty(a);
            store->markDirty(c);
            store->sweep({a, b});
            store->waitForQueueForTesting();
            store->put(a, layoutOf(50), 5, read);
            CHECK(store->lookup(a, kSpec, 50, 5)->freshness == GroupCacheStore::Freshness::Marked, "a live one's mark stays");
            store->put(c, layoutOf(70), 5, read);
            CHECK(store->lookup(c, kSpec, 70, 5)->clean(), "a gone one's goes: nothing is put for it once it's gone");
        }

        {
            g_context = "an epoch no entry is clean at";
            Sandbox box;
            auto store = box.store();
            store->put(a, layoutOf(50), kNoMetadbEpoch, store->markSequence());
            const auto hit = store->lookup(a, kSpec, 50, 1);
            CHECK(hit.has_value(), "it's held, and hits");
            CHECK(hit && hit->freshness == GroupCacheStore::Freshness::OtherEpoch, "but isn't clean at the first live epoch");
        }

        {
            g_context = "a file read this session, then marked";
            Sandbox box;
            {
                auto first = box.store();
                first->put(a, layoutOf(50), 5, first->markSequence());
                first->waitForQueueForTesting();
            }
            auto store = box.store();
            CHECK(store->lookup(a, kSpec, 50, 5)->freshness == GroupCacheStore::Freshness::FromFile, "a file");
            store->markDirty(a);
            CHECK(store->lookup(a, kSpec, 50, 5)->freshness == GroupCacheStore::Freshness::FromFile,
                  "still read from its file: that wins, as it was never validated here");
            store->put(a, layoutOf(50), 5, store->markSequence());
            CHECK(store->lookup(a, kSpec, 50, 5)->clean(), "until a put");
        }

        {
            // Quit: the mark isn't saved, and what's unsaved is written whatever its mark. The next session
            // reads the file, which is never clean, so it fingerprints and validates the layout as any file.
            g_context = "a mark at quit";
            Sandbox box;
            {
                auto store = box.store();
                store->put(a, layoutOf(50), 5, store->markSequence());
                store->waitForQueueForTesting();
                store->put(a, layoutOf(50, 2), 5, store->markSequence());  // a change, waiting for a save point
                store->markDirty(a);
                store->flush(5);
                CHECK_EQ(store->counts().fileWrites, 2, "flush wrote it, marked or not");
            }
            auto later = box.store();
            const auto hit = later->lookup(a, kSpec, 50, 5);
            CHECK(hit && hit->layout->fingerprint == 2, "the next launch has what was up");
            CHECK(hit && hit->freshness == GroupCacheStore::Freshness::FromFile, "from its file, never clean");
        }

        {
            g_context = "a mark on an entry let go of";
            Sandbox box;
            GroupCacheStore::Limits limits;
            limits.lruEntries = 1;
            auto store = box.store(limits);
            store->put(a, layoutOf(50), 5, store->markSequence());
            store->waitForQueueForTesting();
            store->put(b, layoutOf(60), 5, store->markSequence());  // pushes A out
            store->waitForQueueForTesting();
            store->saveIfNeeded(b);
            CHECK_EQ(store->entryCount(), 1, "A's out");
            store->markDirty(a);  // nothing held: what's read from the file is never clean anyway
            const auto hit = store->lookup(a, kSpec, 50, 5);
            CHECK(hit && hit->freshness == GroupCacheStore::Freshness::FromFile, "it comes back from its file, not clean");
        }

        {
            g_context = "LRU by count";
            Sandbox box;
            GroupCacheStore::Limits limits;
            limits.lruEntries = 2;
            auto store = box.store(limits);
            store->put(a, layoutOf(50), 0, store->markSequence());
            store->put(b, layoutOf(60), 0, store->markSequence());
            store->waitForQueueForTesting();
            CHECK(store->lookup(a, kSpec, 50, 0).has_value(), "A is newest now");
            store->waitForQueueForTesting();
            store->put(c, layoutOf(70), 0, store->markSequence());
            CHECK_EQ(store->entryCount(), 2, "two kept");
            size_t reads = store->counts().fileReads;
            CHECK(store->lookup(a, kSpec, 50, 0).has_value(), "A stayed");
            CHECK_EQ(store->counts().fileReads, reads, "from memory");
            store->waitForQueueForTesting();
            CHECK(store->lookup(b, kSpec, 60, 0).has_value(), "B went, and comes back from its file");
            CHECK_EQ(store->counts().fileReads, reads + 1, "read");
        }

        {
            g_context = "evicting writes first";
            Sandbox box;
            GroupCacheStore::Limits limits;
            limits.lruEntries = 1;
            auto store = box.store(limits);
            store->put(a, layoutOf(50), 0, store->markSequence());
            store->waitForQueueForTesting();
            store->put(a, layoutOf(50, 2), 0, store->markSequence());  // a change, waiting for a save point
            store->put(b, layoutOf(60), 0, store->markSequence());     // pushes A out
            store->waitForQueueForTesting();
            store->saveIfNeeded(b);
            CHECK_EQ(store->entryCount(), 1, "out, once its write was done");
            auto later = box.store();
            const auto hit = later->lookup(a, kSpec, 50, 0);
            CHECK(hit && hit->layout->fingerprint == 2, "nothing lost");
        }

        {
            g_context = "LRU by bytes";
            Sandbox box;
            GroupCacheStore::Limits limits;
            limits.lruBytes = 1000;
            auto store = box.store(limits);
            store->put(a, layoutOf(1000), 0, store->markSequence());
            CHECK_EQ(store->entryCount(), 1, "the newest stays, over budget or not");
            store->waitForQueueForTesting();
            store->put(b, layoutOf(1000), 0, store->markSequence());
            store->waitForQueueForTesting();
            store->saveIfNeeded(b);
            CHECK_EQ(store->entryCount(), 1, "the older one goes");
            const size_t reads = store->counts().fileReads;
            CHECK(store->lookup(b, kSpec, 1000, 0).has_value(), "the newest stayed");
            CHECK_EQ(store->counts().fileReads, reads, "from memory");
        }

        {
            // A-B-A with the write still on its way must not read the older file.
            g_context = "no eviction while a write is queued";
            Sandbox box;
            GroupCacheStore::Limits limits;
            limits.lruEntries = 1;
            auto store = box.store(limits);
            store->put(a, layoutOf(50), 0, store->markSequence());
            store->waitForQueueForTesting();

            QueueHold hold;
            store->setBeforeWriteForTesting(hold.hook());
            store->put(a, layoutOf(50, 2), 0, store->markSequence());
            store->saveIfNeeded(a);
            hold.waitUntilEntered();
            store->put(b, layoutOf(60), 0, store->markSequence());
            CHECK_EQ(store->entryCount(), 2, "A waits for its write");
            const size_t reads = store->counts().fileReads;
            const auto hit = store->lookup(a, kSpec, 50, 0);
            CHECK(hit && hit->layout->fingerprint == 2, "the newer layout, not the file");
            CHECK_EQ(store->counts().fileReads, reads, "no file read");
            hold.release(4);
            store->setBeforeWriteForTesting(nullptr);
            store->waitForQueueForTesting();
        }

        {
            g_context = "writes land in order";
            Sandbox box;
            auto store = box.store();
            store->put(a, layoutOf(50, 1), 0, store->markSequence());
            for (uint64_t fp = 2; fp < 30; fp++) {
                store->put(a, layoutOf(50, fp), 0, store->markSequence());
                store->saveIfNeeded(a);
            }
            store->waitForQueueForTesting();
            auto later = box.store();
            const auto hit = later->lookup(a, kSpec, 50, 0);
            CHECK(hit && hit->layout->fingerprint == 29, "the last one");
        }

        {
            g_context = "a failed write";
            Sandbox box;
            box.store()->put(a, layoutOf(50), 0, 0);
            const std::string before = readText(box.path(a));

            // The temp file's path is taken, so open fails. The old file stands.
            mkdir((box.directory + "/" + a.toString() + ".json.tmp").c_str(), 0755);
            auto store = box.store();
            store->lookup(a, kSpec, 50, 0);
            store->put(a, layoutOf(50, 2), 0, store->markSequence());
            store->saveIfNeeded(a);
            store->waitForQueueForTesting();
            CHECK(readText(box.path(a)) == before, "the old file, whole");
            CHECK(store->diskRefused(), "the builder can see the disk refused it");
            CHECK(box.logged.empty(), "said on main, later");
            const auto hit = store->lookup(a, kSpec, 50, 0);
            CHECK(hit && hit->layout->fingerprint == 2, "memory has the new one");
            CHECK_EQ(box.logged.size(), 1, "logged");

            store->saveIfNeeded(a);
            store->waitForQueueForTesting();
            store->lookup(a, kSpec, 50, 0);
            CHECK_EQ(box.logged.size(), 1, "once");
        }

        {
            g_context = "files with no permissions";
            Sandbox box;
            box.store()->put(a, layoutOf(50), 0, 0);
            chmod(box.path(a).c_str(), 0);
            auto store = box.store();
            CHECK(!store->lookup(a, kSpec, 50, 0).has_value(), "one that can't be read is a miss");
            CHECK_EQ(store->counts().fileReads, 1, "after a try");
            chmod(box.path(a).c_str(), 0444);
            store->put(a, layoutOf(50, 2), 0, store->markSequence());
            store->waitForQueueForTesting();
            CHECK(!store->diskRefused(), "one that can't be written is replaced");
            const auto hit = box.store()->lookup(a, kSpec, 50, 0);
            CHECK(hit && hit->layout->fingerprint == 2, "by the new one");
        }

        {
            g_context = "a directory that can't be made";
            Sandbox box;
            box.makeDirectory();
            [[NSFileManager defaultManager] removeItemAtPath:@(box.directory.c_str()) error:nil];
            writeText(box.directory, "a file where the directory goes");
            auto store = box.store();
            store->put(a, layoutOf(50), 0, store->markSequence());
            store->waitForQueueForTesting();
            CHECK_EQ(store->counts().fileWrites, 0, "nothing written");
            const auto hit = store->lookup(a, kSpec, 50, 0);
            CHECK(hit.has_value(), "memory only");
            CHECK_EQ(box.logged.size(), 1, "logged");

            // Memory has a limit too, and a refused write doesn't get round it.
            GroupCacheStore::Limits limits;
            limits.lruEntries = 1;
            auto small = box.store(limits);
            small->put(a, layoutOf(50), 0, small->markSequence());
            small->waitForQueueForTesting();
            small->put(b, layoutOf(60), 0, small->markSequence());
            small->waitForQueueForTesting();
            small->saveIfNeeded(b);
            CHECK_EQ(small->entryCount(), 1, "a refused entry can go");
        }

        {
            g_context = "the directory appears when needed";
            Sandbox box;
            CHECK(!fileExists(box.directory), "not there");
            auto store = box.store();
            CHECK(!store->lookup(a, kSpec, 50, 0).has_value(), "a miss doesn't make it");
            CHECK(!fileExists(box.directory), "still not there");
            store->put(a, layoutOf(50), 0, store->markSequence());
            store->waitForQueueForTesting();
            CHECK(fileExists(box.path(a)), "the first write does");
        }

        {
            g_context = "sweep: orphans";
            Sandbox box;
            box.makeDirectory();
            auto store = box.store();
            writeText(box.path(a), "live");
            writeText(box.path(b), "gone");
            writeText(box.directory + "/" + c.toString() + ".json.tmp", "a crash's");
            const std::vector<std::string> notOurs = {"notes.txt", "abc.json", "4FA6.json", a.toString(), a.toString() + ".txt", "x" + a.toString() + ".json"};
            for (const std::string &name : notOurs) writeText(box.directory + "/" + name, "not ours");

            store->sweep({a, c});
            store->waitForQueueForTesting();
            CHECK(fileExists(box.path(a)), "a live playlist's stays");
            CHECK(!fileExists(box.path(b)), "a gone playlist's goes");
            CHECK(!fileExists(box.directory + "/" + c.toString() + ".json.tmp"), "a leftover temp file goes");
            for (const std::string &name : notOurs) CHECK(fileExists(box.directory + "/" + name), name.c_str());
            CHECK_EQ(store->counts().filesRemoved, 2, "two removed");
        }

        {
            // The art store lives in here, and a clear leaves its old directory beside it.
            g_context = "sweep: a subdirectory that isn't ours";
            Sandbox box;
            box.makeDirectory();
            auto store = box.store();
            writeText(box.path(a), "gone");
            for (const std::string &name : {std::string("art"), std::string("art.trash.1.2")}) {
                mkdir((box.directory + "/" + name).c_str(), 0755);
                writeText(box.directory + "/" + name + "/0123456789abcdef0123456789abcdef.art", "a cover");
            }

            store->sweep({b});
            store->waitForQueueForTesting();
            CHECK(!fileExists(box.path(a)), "the sweep did run");
            CHECK(fileExists(box.directory + "/art/0123456789abcdef0123456789abcdef.art"), "the store is left alone");
            CHECK(fileExists(box.directory + "/art.trash.1.2/0123456789abcdef0123456789abcdef.art"), "and what a clear left");
        }

        {
            g_context = "sweep: the guard";
            Sandbox box;
            box.makeDirectory();
            auto store = box.store();
            writeText(box.path(a), "x");
            store->sweep({});
            store->waitForQueueForTesting();
            CHECK(fileExists(box.path(a)), "no playlists listed: nothing touched");
            CHECK_EQ(store->counts().filesRemoved, 0, "none");
        }

        {
            g_context = "sweep: no directory";
            Sandbox box;
            auto store = box.store();
            store->sweep({a});
            store->waitForQueueForTesting();
            CHECK_EQ(store->counts().filesRemoved, 0, "nothing to do");
        }

        {
            g_context = "sweep: the directory cap";
            Sandbox box;
            box.makeDirectory();
            const PlaylistRef d = refNumbered(4), e = refNumbered(5);
            for (const PlaylistRef &ref : {b, c, d, e}) writeText(box.path(ref), std::string(100, 'x'));
            setModified(box.path(b), 5000);
            setModified(box.path(c), 2000);
            setModified(box.path(d), 4000);
            setModified(box.path(e), 3000);

            // A's file is the oldest, but A is in memory, and can write it again.
            GroupCacheStore::Limits limits;
            const size_t aSize = encodeGroupCache(*layoutOf(50)).length;
            limits.dirCap = aSize + 200;
            auto store = box.store(limits);
            store->put(a, layoutOf(50), 0, store->markSequence());
            store->waitForQueueForTesting();
            setModified(box.path(a), 1000);

            store->sweep({a, b, c, d, e});
            store->waitForQueueForTesting();
            CHECK(fileExists(box.path(a)), "held in memory, so kept, though it's the oldest");
            CHECK(!fileExists(box.path(c)), "the oldest of the rest goes");
            CHECK(!fileExists(box.path(e)), "then the next");
            CHECK(fileExists(box.path(d)), "under the cap now, so this stays");
            CHECK(fileExists(box.path(b)), "and the newest");
            CHECK_EQ(store->counts().filesRemoved, 2, "two removed");
        }

        {
            g_context = "stale average";
            Sandbox box;
            box.store()->put(a, layoutOf(50, 1, kSpec, 5), 0, 0);
            auto store = box.store();
            const auto fromFile = store->staleAverageGroupSize(a);
            CHECK(fromFile.has_value(), "from a file");
            if (fromFile) CHECK_FLOAT_EQ(*fromFile, 5, "whatever the spec is now");
            CHECK_EQ(store->entryCount(), 0, "and it isn't taken into memory");
            CHECK_EQ(store->counts().fileReads, 0, "or counted as an open");
            CHECK(!store->staleAverageGroupSize(b).has_value(), "nothing cached");
            store->put(b, layoutOf(60, 1, kOtherSpec, 3), 0, store->markSequence());
            const auto fromMemory = store->staleAverageGroupSize(b);
            CHECK(fromMemory && *fromMemory == 3, "from memory");
            store->waitForQueueForTesting();
        }

        {
            // A list that changed while nothing was running: what a window asks for right after a miss.
            g_context = "stale average, after a file that doesn't fit";
            Sandbox box;
            box.store()->put(a, layoutOf(50, 1, kSpec, 5), 0, 0);
            auto store = box.store();
            CHECK(!store->lookup(a, kSpec, 51, 0).has_value(), "another count is a miss");
            CHECK_EQ(store->counts().fileReads, 1, "for one read");
            const auto average = store->staleAverageGroupSize(a);
            CHECK(average && *average == 5, "its average is there");
            CHECK_EQ(store->counts().fileReads, 1, "with no second read");
            CHECK(!store->lookup(a, kOtherSpec, 50, 0).has_value(), "another spec is a miss, from memory too");
            CHECK_EQ(store->counts().fileReads, 1, "the same read");
            store->saveIfNeeded(a);
            store->waitForQueueForTesting();
            CHECK_EQ(store->counts().fileWrites, 0, "and what's only been read is never written");
            store->put(a, layoutOf(51, 1, kSpec, 5), 0, store->markSequence());
            CHECK(store->lookup(a, kSpec, 51, 0).has_value(), "the whole list takes its place");
            store->waitForQueueForTesting();
        }

        {
            g_context = "flush";
            Sandbox box;
            auto store = box.store();
            store->put(a, layoutOf(50), 0, store->markSequence());
            store->put(b, layoutOf(60), 0, store->markSequence());
            store->waitForQueueForTesting();
            const size_t writes = store->counts().fileWrites;
            store->put(a, layoutOf(50, 2), 0, store->markSequence());
            store->put(b, layoutOf(60, 2), 0, store->markSequence());
            store->flush(5);
            CHECK_EQ(store->counts().fileWrites, writes + 2, "both unsaved ones written");
            store->flush(5);
            CHECK_EQ(store->counts().fileWrites, writes + 2, "nothing left");
            auto later = box.store();
            CHECK(later->lookup(a, kSpec, 50, 0)->layout->fingerprint == 2, "A's");
            CHECK(later->lookup(b, kSpec, 60, 0)->layout->fingerprint == 2, "B's");
        }

        {
            g_context = "flush with a stuck queue";
            Sandbox box;
            auto store = box.store();
            store->put(a, layoutOf(50), 0, store->markSequence());
            store->waitForQueueForTesting();
            const std::string before = readText(box.path(a));

            QueueHold hold;
            store->setBeforeWriteForTesting(hold.hook());
            store->put(a, layoutOf(50, 2), 0, store->markSequence());
            store->saveIfNeeded(a);
            hold.waitUntilEntered();
            store->put(b, layoutOf(60), 0, store->markSequence());  // queued behind it

            const auto started = std::chrono::steady_clock::now();
            store->flush(0.05);
            const auto took = std::chrono::steady_clock::now() - started;
            CHECK(took < std::chrono::seconds(2), "it gives up");
            CHECK(took >= std::chrono::milliseconds(40), "after the time it was given");
            CHECK(readText(box.path(a)) == before, "the old file stands");
            hold.release(4);
            store->setBeforeWriteForTesting(nullptr);
            store->waitForQueueForTesting();
        }

        {
            g_context = "the gate: a queued write holds a place";
            Sandbox box;
            auto store = box.store();
            QueueHold hold;
            store->setBeforeWriteForTesting(hold.hook());
            store->put(a, layoutOf(50), 0, store->markSequence());
            store->put(b, layoutOf(60), 0, store->markSequence());  // waits behind A's, unstarted
            hold.waitUntilEntered();

            box.gate.beginShutdown();
            CHECK_EQ(box.gate.waitForDrain(std::chrono::milliseconds(10)), 2, "the running one and the queued one");
            hold.release();
            hold.waitUntilEntered();
            CHECK_EQ(box.gate.waitForDrain(std::chrono::milliseconds(10)), 1, "the one still to finish");
            hold.release();
            CHECK_EQ(box.gate.waitForDrain(std::chrono::seconds(5)), 0, "none left");
            store->setBeforeWriteForTesting(nullptr);
        }

        {
            g_context = "the gate: closed, nothing is queued, and flush writes it";
            Sandbox box;
            auto store = box.store();
            store->put(a, layoutOf(50), 0, store->markSequence());
            store->waitForQueueForTesting();
            const size_t writes = store->counts().fileWrites;

            box.gate.beginShutdown();
            store->put(a, layoutOf(50, 2), 0, store->markSequence());
            store->put(b, layoutOf(60), 0, store->markSequence());  // a first write, which would normally go at once
            store->saveIfNeeded(a);
            store->waitForQueueForTesting();
            CHECK_EQ(store->counts().fileWrites, writes, "nothing started after the gate closed");
            CHECK_EQ(box.gate.waitForDrain(std::chrono::milliseconds(1)), 0, "and nothing holds a place");

            store->flush(5);
            CHECK_EQ(store->counts().fileWrites, writes + 2, "both on this thread");
            auto later = box.store();
            CHECK(later->lookup(a, kSpec, 50, 0)->layout->fingerprint == 2, "A's");
            CHECK(later->lookup(b, kSpec, 60, 0).has_value(), "B's");
            CHECK_EQ(box.gate.waitForDrain(std::chrono::milliseconds(1)), 0, "still none");

            store->sweep({a});
            store->waitForQueueForTesting();
            CHECK(fileExists(box.path(b)), "a sweep doesn't start either");
        }

        {
            g_context = "built: no place in memory, and dated the oldest";
            Sandbox box;
            {
                auto store = box.store();
                CHECK(!store->hasFile(a), "no file yet");
                CHECK(store->writeBuilt(a, layoutOf(50), 1u << 30), "queued");
                store->waitForQueueForTesting();
                CHECK(fileExists(box.path(a)), "written");
                CHECK(store->hasFile(a), "and seen");
                CHECK_EQ(modifiedTime(box.path(a)), kBuiltFileTime, "dated as the oldest a file can be");
                CHECK_EQ(store->entryCount(), 0, "no place in memory");
                CHECK(!store->holds(a), "so nothing's held");
                CHECK_EQ(store->counts().builtWrites, 1, "one built write");
                CHECK_EQ(store->counts().fileWrites, 1, "counted with the rest");
            }
            auto store = box.store();
            const auto hit = store->lookup(a, kSpec, 50, 9);
            CHECK(hit.has_value(), "a later open hits it");
            if (hit) {
                CHECK(equalRaw(*hit->layout, *layoutOf(50)), "the layout it was given");
                CHECK(hit->freshness == GroupCacheStore::Freshness::FromFile, "from its file, so validated");
            }
            store->put(a, layoutOf(50), 9, store->markSequence());  // validation found the same
            store->waitForQueueForTesting();
            CHECK_EQ(store->counts().fileWrites, 0, "the same contents, so no write yet");
            store->saveIfNeeded(a);
            store->waitForQueueForTesting();
            CHECK_EQ(store->counts().fileWrites, 1, "a panel opened it, so its next save writes it again");
            CHECK(modifiedTime(box.path(a)) > kBuiltFileTime, "with today's date: the cap no longer takes it first");
            store->saveIfNeeded(a);
            store->waitForQueueForTesting();
            CHECK_EQ(store->counts().fileWrites, 1, "once");
        }

        {
            // A lookup on main stats the file. Between the rename that names it and a date set after that, it would
            // read as a panel's, and a panel opening it then would keep it as one, not written again.
            g_context = "built: dated before it has its name";
            Sandbox box;
            auto store = box.store();
            time_t atName = -1;
            bool tempLeft = true;
            const std::string temp = box.directory + "/" + a.toString() + ".json.tmp";
            store->setAfterBuiltRenameForTesting([&](const std::string &path) {
                atName = modifiedTime(path);
                tempLeft = fileExists(temp);
            });
            CHECK(store->writeBuilt(a, layoutOf(50), 1u << 30), "queued");
            store->waitForQueueForTesting();
            CHECK_EQ(atName, kBuiltFileTime, "as the write that names it returns, it has the built date");
            CHECK(!tempLeft, "and the temp file is gone");
        }

        {
            g_context = "writeAtomically: a date, kept through the rename";
            Sandbox box;
            const std::string path = box.directory + "/dated.json";
            NSData *data = [@"{}" dataUsingEncoding:NSUTF8StringEncoding];
            CHECK_EQ(writeAtomically(box.directory, path, path + ".tmp", data, kBuiltFileTime), 0, "written");
            CHECK_EQ(modifiedTime(path), kBuiltFileTime, "with the date it was given");
            CHECK(!fileExists(path + ".tmp"), "under its own name only");
            CHECK_EQ(writeAtomically(box.directory, path, path + ".tmp", data), 0, "written again with none");
            CHECK(modifiedTime(path) > kBuiltFileTime, "today's");
        }

        {
            g_context = "built: a built file opened and let go of is written on its way out";
            Sandbox box;
            box.store()->writeBuilt(a, layoutOf(50), 1u << 30);
            GroupCacheStore::Limits limits;
            limits.lruEntries = 1;
            {
                auto store = box.store(limits);
                CHECK(store->lookup(a, kSpec, 50, 0).has_value(), "opened");
                store->put(b, layoutOf(60), 0, store->markSequence());  // pushes A out of memory, which saves it first
                store->waitForQueueForTesting();
                store->saveIfNeeded(b);
                store->waitForQueueForTesting();
                CHECK(modifiedTime(box.path(a)) > kBuiltFileTime, "an eviction writes it with today's date");
            }
            box.store()->writeBuilt(c, layoutOf(70), 1u << 30);
            auto store = box.store();
            CHECK(store->lookup(c, kSpec, 70, 0).has_value(), "opened");
            box.gate.beginShutdown();
            store->flush(5);
            CHECK(modifiedTime(box.path(c)) > kBuiltFileTime, "and so does quit");
        }

        {
            g_context = "built: what's refused before the queue";
            Sandbox box;
            auto store = box.store();
            store->put(a, layoutOf(50), 0, store->markSequence());
            store->waitForQueueForTesting();
            const time_t written = modifiedTime(box.path(a));
            CHECK(!store->writeBuilt(a, layoutOf(50, 2), 1u << 30), "an entry is held: a panel opened it");
            CHECK(!store->writeBuilt(b, nullptr, 1u << 30), "no layout");
            GroupLayout window = makeGroupLayout(10, 100, {0}, {"A"}, {}, {});
            window.specKey = kSpec;
            CHECK(!store->writeBuilt(b, std::make_shared<const GroupLayout>(window), 1u << 30), "a layout that isn't full");
            store->waitForQueueForTesting();
            CHECK_EQ(store->counts().builtWrites, 0, "nothing built");
            CHECK_EQ(modifiedTime(box.path(a)), written, "A's file as it was");
            CHECK(!fileExists(box.path(b)), "no file for B");
        }

        {
            g_context = "built: a file there by the time the queue gets to it is left";
            Sandbox box;
            box.store()->put(a, layoutOf(50, 1), 0, 0);
            setModified(box.path(a), 4000);
            auto store = box.store();
            CHECK(store->writeBuilt(a, layoutOf(50, 2), 1u << 30), "queued: this store holds nothing for A");
            store->waitForQueueForTesting();
            CHECK_EQ(modifiedTime(box.path(a)), 4000, "the file that was there");
            CHECK(box.store()->lookup(a, kSpec, 50, 0)->layout->fingerprint == 1, "with what it had");
            CHECK_EQ(store->counts().builtRefused, 1, "counted as not written");
        }

        {
            g_context = "built: where built files stop";
            const size_t budget = 64u << 20;
            CHECK(!GroupCacheStore::builtBudgetReached(0, budget), "an empty folder");
            CHECK(!GroupCacheStore::builtBudgetReached(budget - 1, budget), "a byte under: one more file, whatever its size");
            CHECK(GroupCacheStore::builtBudgetReached(budget, budget), "at it");
            CHECK(GroupCacheStore::builtBudgetReached(budget + (8u << 20), budget), "past it, by the file that reached it");
        }

        {
            g_context = "built: the directory budget and the decode cap";
            Sandbox box;
            auto store = box.store();
            store->writeBuilt(a, layoutOf(50), 1u << 30);
            store->waitForQueueForTesting();
            const size_t aBytes = GroupCacheStore::layoutBytes(box.directory);
            CHECK_EQ(aBytes, encodeGroupCache(*layoutOf(50)).length, "what A's file takes");
            store->writeBuilt(b, layoutOf(60), aBytes);
            store->waitForQueueForTesting();
            CHECK(!fileExists(box.path(b)), "the folder at the budget: not written");
            CHECK_EQ(store->counts().builtRefused, 1, "counted as not written");
            store->writeBuilt(b, layoutOf(60), aBytes - 1);
            store->waitForQueueForTesting();
            CHECK(!fileExists(box.path(b)), "past it: not written");
            store->writeBuilt(b, layoutOf(60), aBytes + 1);
            store->waitForQueueForTesting();
            CHECK(fileExists(box.path(b)), "under it: written, though it takes the folder past");
            CHECK(GroupCacheStore::builtBudgetReached(GroupCacheStore::layoutBytes(box.directory), aBytes + 1),
                  "so the builder's next look ends its pass, by the same rule");

            GroupCacheStore::Limits limits;
            limits.syncDecodeCap = encodeGroupCache(*layoutOf(70)).length - 1;
            auto small = box.store(limits);
            small->writeBuilt(c, layoutOf(70), 1u << 30);
            small->waitForQueueForTesting();
            CHECK(!fileExists(box.path(c)), "over the decode cap it would open as a miss: not written");
            CHECK_EQ(small->counts().builtRefused, 1, "counted");
        }

        {
            g_context = "built: a full memory keeps what panels put";
            Sandbox box;
            GroupCacheStore::Limits limits;
            limits.lruEntries = 2;
            auto store = box.store(limits);
            store->put(a, layoutOf(50), 7, store->markSequence());
            store->put(b, layoutOf(60), 7, store->markSequence());
            store->waitForQueueForTesting();
            for (int n = 10; n < 40; n++) CHECK(store->writeBuilt(refNumbered(n), layoutOf(80), 1u << 30), "queued");
            store->waitForQueueForTesting();
            CHECK_EQ(store->entryCount(), 2, "the entries panels put");
            CHECK(store->holds(a) && store->holds(b), "both still held");
            const auto hitA = store->lookup(a, kSpec, 50, 7);
            CHECK(hitA && hitA->clean(), "and A still clean (S21): no file read");
            CHECK_EQ(store->counts().builtWrites, 30, "thirty files built");
        }

        {
            g_context = "built: the sweep's cap takes built files first";
            Sandbox box;
            box.makeDirectory();
            const PlaylistRef d = refNumbered(4);
            writeText(box.path(a), std::string(100, 'a'));
            setModified(box.path(a), 1000);  // a panel's, written long ago
            writeText(box.path(b), std::string(100, 'b'));
            setModified(box.path(b), 2000);
            GroupCacheStore::Limits limits;
            const size_t cBytes = encodeGroupCache(*layoutOf(50)).length;
            const size_t dBytes = encodeGroupCache(*layoutOf(60)).length;
            limits.dirCap = 200 + dBytes;
            auto store = box.store(limits);
            store->writeBuilt(c, layoutOf(50), 1u << 30);
            store->writeBuilt(d, layoutOf(60), 1u << 30);
            store->waitForQueueForTesting();
            CHECK_EQ(GroupCacheStore::layoutBytes(box.directory), 200 + cBytes + dBytes, "over the cap by C");

            store->sweep({a, b, c, d});
            store->waitForQueueForTesting();
            CHECK(fileExists(box.path(a)), "the oldest panel's file stays");
            CHECK(fileExists(box.path(b)), "and the other");
            CHECK_EQ((fileExists(box.path(c)) ? 1 : 0) + (fileExists(box.path(d)) ? 1 : 0), 1, "a built one went, and only one");
            CHECK_EQ(store->counts().filesRemoved, 1, "one removed");
        }

        {
            g_context = "built: the gate";
            Sandbox box;
            auto store = box.store();
            QueueHold hold;
            store->setBeforeWriteForTesting(hold.hook());
            CHECK(store->writeBuilt(a, layoutOf(50), 1u << 30), "queued");
            hold.waitUntilEntered();
            box.gate.beginShutdown();
            CHECK_EQ(box.gate.waitForDrain(std::chrono::milliseconds(1)), 1, "a queued built write holds a place");
            CHECK(!store->writeBuilt(b, layoutOf(60), 1u << 30), "closed: nothing more is queued");
            hold.release();
            store->waitForQueueForTesting();
            CHECK_EQ(box.gate.waitForDrain(std::chrono::milliseconds(1000)), 0, "and gives it up");
            store->setBeforeWriteForTesting(nullptr);
            CHECK(fileExists(box.path(a)), "the one under way finished");
            CHECK(!fileExists(box.path(b)), "the refused one wasn't");
        }

        {
            g_context = "layoutBytes counts what the sweep counts";
            Sandbox box;
            CHECK_EQ(GroupCacheStore::layoutBytes(box.directory), 0, "no folder");
            box.makeDirectory();
            writeText(box.path(a), std::string(100, 'a'));
            writeText(box.path(b), std::string(30, 'b'));
            writeText(box.directory + "/" + c.toString() + ".json.tmp", std::string(1000, 't'));
            writeText(box.directory + "/notes.json", std::string(1000, 'n'));
            mkdir((box.directory + "/art").c_str(), 0755);
            writeText(box.directory + "/art/0123456789abcdef0123456789abcdef.art", std::string(5000, 'x'));
            mkdir(box.path(c).c_str(), 0755);
            CHECK_EQ(GroupCacheStore::layoutBytes(box.directory), 130, "GUID files only: no temp file, no art, no folder");
        }
    }
    TEST_MAIN_END();
}
