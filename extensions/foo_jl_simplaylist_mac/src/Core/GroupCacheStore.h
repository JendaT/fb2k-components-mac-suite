//
//  GroupCacheStore.h
//  foo_simplaylist_mac
//
//  Cached layouts: an LRU in memory, over one file per playlist in a directory given to it. A
//  disposable cache, so it keeps away from config.sqlite, which holds every setting of the whole
//  player. Anything wrong with a file is a miss, and a miss costs a detection.
//
//  The API is main thread only. Encoding, writes and deletes run in order on one serial queue at
//  utility QoS. Reads are on main, on purpose: a file this size costs less than a hop would.
//
//  At quit, on_quit closes the gate and then calls flush. A write already queued holds a place in
//  the gate, so the wait for workers covers it. From then on nothing is queued: what's unsaved
//  stays marked, and flush writes it. Writes don't touch the host, so what the gate is for here is
//  that none is left running once on_quit returns, unless one has outlasted the waits, which leaves
//  the old file in place.
//
//  No SDK here. Tested by Tests/GroupCacheStoreTests.mm with a temporary directory.
//

#pragma once

#import <Foundation/Foundation.h>

#include "GroupLayout.h"
#include "PlaylistRef.h"
#include "ShutdownGate.h"

#include <atomic>
#include <cstdint>
#include <functional>
#include <list>
#include <memory>
#include <optional>
#include <string>
#include <vector>

namespace simplaylist {

class GroupCacheStore {
public:
    // Speed design 4. A profile like the one this was sized on uses about 1 MB of disk in all.
    struct Limits {
        size_t lruEntries = 8;
        size_t lruBytes = 64u << 20;     // An estimate, about 4 MB per 200k playlist. The newest entry always stays.
        size_t fileCap = 32u << 20;      // Above this, no file: that playlist always detects.
        size_t syncDecodeCap = 8u << 20; // About 95k groups, 50 ms on main. Above this, a file is a miss when opened.
        size_t dirCap = 128u << 20;      // The sweep takes the oldest files down to this.
    };

    struct Hit {
        GroupLayoutPtr layout;
        // Nothing has changed since this was validated at this metadb epoch. Never so from a file.
        bool clean = false;
    };

    // log gets at most one line per launch, on the main thread, when the disk refuses a write.
    // After that the store goes on in memory.
    GroupCacheStore(std::string directory, Limits limits, ShutdownGate &gate, std::function<void(const std::string &)> log);
    ~GroupCacheStore();
    GroupCacheStore(const GroupCacheStore &) = delete;
    GroupCacheStore &operator=(const GroupCacheStore &) = delete;

    // What's cached for this playlist, if it was made for this spec and item count. The fingerprint
    // is the caller's to check, since it needs the track list.
    std::optional<Hit> lookup(const PlaylistRef &ref, const std::string &specKey, size_t itemCount, uint64_t epoch);

    // Tracks per group in whatever is cached for this playlist, any spec. For estimating until
    // detection has run.
    std::optional<double> staleAverageGroupSize(const PlaylistRef &ref);

    // A full layout, validated at this epoch. Anything else is ignored. The first one for a
    // playlist with no file known goes to disk at once, so a crash keeps a cache. After that one
    // that differs waits for saveIfNeeded, an eviction or flush. One that doesn't differ costs no
    // write.
    void put(const PlaylistRef &ref, GroupLayoutPtr full, uint64_t validatedEpoch);

    // The playlist changed while nobody was looking.
    void markDirty(const PlaylistRef &ref);

    // Writes this playlist's entry if it has changed since its last save.
    void saveIfNeeded(const PlaylistRef &ref);

    // Deletes the files of playlists not in live, and the oldest of the rest down to the directory
    // cap, off main. Only files named by a GUID are ever touched. An empty list does nothing: it
    // can only mean the host hasn't loaded its playlists, and must not cost everyone's cache.
    void sweep(const std::vector<PlaylistRef> &live);

    // For quit. Waits at most this long for what's queued, then writes what's unsaved on this
    // thread, newest first, while time is left. A write it doesn't get to leaves the old file,
    // whose fingerprint or validation deals with it.
    void flush(double timeoutSeconds);

    // For tests.
    struct Counts {
        size_t fileReads = 0;
        size_t fileWrites = 0;
        size_t filesRemoved = 0;
    };
    Counts counts() const;
    size_t entryCount() const { return m_lru.size(); }
    void waitForQueueForTesting();
    void setBeforeWriteForTesting(std::function<void()> hook) { m_beforeWrite = std::move(hook); }

private:
    struct Entry;
    using EntryPtr = std::shared_ptr<Entry>;
    struct WriteJob;
    struct SweepJob;

    std::string pathFor(const PlaylistRef &ref) const;
    EntryPtr find(const PlaylistRef &ref) const;
    void touch(const EntryPtr &entry);
    EntryPtr insert(const PlaylistRef &ref, GroupLayoutPtr layout);
    void evictOverBudget();
    void enqueueWrite(const EntryPtr &entry);
    void performWrite(const WriteJob &job);
    void performSweep(const SweepJob &job);
    GroupLayoutPtr readFile(const PlaylistRef &ref, bool countRead);
    void reportWriteFailure();

    const std::string m_directory;
    const Limits m_limits;
    ShutdownGate &m_gate;
    const std::function<void(const std::string &)> m_log;
    std::function<void()> m_beforeWrite;

    dispatch_queue_t m_queue;
    dispatch_group_t m_group;

    std::list<EntryPtr> m_lru;  // newest first
    size_t m_lruBytes = 0;
    bool m_logged = false;
    std::atomic<int> m_writeErrno{0};
    std::atomic<size_t> m_fileReads{0};
    std::atomic<size_t> m_fileWrites{0};
    std::atomic<size_t> m_filesRemoved{0};
};

}  // namespace simplaylist
