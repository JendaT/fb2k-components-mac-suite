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
//  The background builder (N1, Integration/BackgroundLayoutBuilder.h) writes files through writeBuilt, which takes
//  no place in memory and dates them as the oldest a file can be, so it never costs a panel's entry its place, and
//  the sweep's directory cap takes built files first.
//
//  No SDK here. Tested by Tests/GroupCacheStoreTests.mm with a temporary directory.
//

#pragma once

#import <Foundation/Foundation.h>

#include "simplaylist/GroupLayout.h"
#include "simplaylist/PlaylistRef.h"
#include "CoreNames.h"
#include "ShutdownGate.h"

#include <atomic>
#include <cstdint>
#include <functional>
#include <list>
#include <memory>
#include <optional>
#include <string>
#include <sys/types.h>
#include <unordered_map>
#include <vector>

namespace simplaylist {

// An epoch no entry is ever clean at: the process's metadb epoch starts at 1 (LayoutCache.h). A put at
// it says the layout isn't known to be right at any epoch, such as one built on a hit still to be validated.
constexpr uint64_t kNoMetadbEpoch = 0;

// The date a built file gets (N1): a second past the start of 1970, older than any file a save writes, so the sweep's
// directory cap, which takes the oldest first, takes built files before any a panel's open wrote. A lookup that reads
// a file with this date saves it again at its next save, with today's.
constexpr time_t kBuiltFileTime = 1;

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

    // How an entry stands against the epoch a lookup asks at (speed design 8.5, S21). Clean: put at that
    // epoch, and not marked since the tracks its put went by were read, so a switch back to it needs no
    // snapshot, fingerprint or validation. Otherwise, why not: read from its file this session and not put
    // since, whatever else holds, as a file never says what it was validated at; marked by an item event
    // after that read, which wins when the epoch has moved too; or put at another epoch.
    enum class Freshness : uint8_t { Clean = 1, FromFile = 2, Marked = 3, OtherEpoch = 4 };

    struct Hit {
        GroupLayoutPtr layout;
        Freshness freshness = Freshness::FromFile;
        bool clean() const { return freshness == Freshness::Clean; }
    };

    // log gets at most one line per launch, on the main thread, when the disk refuses a write.
    // After that the store goes on in memory.
    GroupCacheStore(std::string directory, Limits limits, ShutdownGate &gate, std::function<void(const std::string &)> log);
    ~GroupCacheStore();
    GroupCacheStore(const GroupCacheStore &) = delete;
    GroupCacheStore &operator=(const GroupCacheStore &) = delete;

    // What's cached for this playlist, if it was made for this spec and item count, and how it stands at
    // this epoch. The fingerprint is the caller's to check, since it needs the track list, and a clean hit
    // has no need of it.
    std::optional<Hit> lookup(const PlaylistRef &ref, const std::string &specKey, size_t itemCount, uint64_t epoch);

    // Tracks per group in whatever is cached for this playlist, any spec. For estimating until
    // detection has run.
    std::optional<double> staleAverageGroupSize(const PlaylistRef &ref);

    // A full layout, validated at this epoch. readMarks is markSequence() when the tracks it went by were
    // read, the moment its epoch comes from: a mark from before then is cleared, and one since stays. So a
    // job's answer that lands after the host has switched away, with an item event on the list in between,
    // leaves it marked, as what it read is from before the event, and so does a playlist's first put. Anything
    // but a full layout is ignored. The first one for a playlist with no file known goes to disk at once, so a
    // crash keeps a cache. After that one that differs waits for saveIfNeeded, an eviction or flush. One that
    // doesn't differ costs no write, and only stamps the epoch and the read.
    void put(const PlaylistRef &ref, GroupLayoutPtr full, uint64_t validatedEpoch, uint64_t readMarks);

    // An item event on the playlist: what's held, or put from a read before now, may not be its layout.
    // Kept by playlist whether or not anything's held, as a job out can put the first entry with what it
    // read before this. Not saved: a later session reads files, never clean. A sweep lets go of the marks
    // of playlists not in its list, so there's at most one for each playlist the session has marked.
    void markDirty(const PlaylistRef &ref);
    // How many marks there have been, for every playlist, this session: what a put's readMarks is taken from.
    uint64_t markSequence() const { return m_markSequence; }
    // Whether the playlist has been marked since markSequence() said `sequence`: an item event has changed its list
    // since, whatever's held for it. A list taken then is still the playlist's if not (E1).
    bool markedSince(const PlaylistRef &ref, uint64_t sequence) const {
        const auto mark = m_marks.find(ref);
        return mark != m_marks.end() && mark->second > sequence;
    }

    // Writes this playlist's entry if it has changed since its last save.
    void saveIfNeeded(const PlaylistRef &ref);

    // Deletes the files of playlists not in live, and the oldest of the rest down to the directory
    // cap, off main, and lets go of their marks. Only files named by a GUID are ever touched. An empty
    // list does nothing: it can only mean the host hasn't loaded its playlists, and must not cost
    // everyone's cache.
    void sweep(const std::vector<PlaylistRef> &live);

    // For quit. Waits at most this long for what's queued, then writes what's unsaved on this
    // thread, newest first, while time is left. A write it doesn't get to leaves the old file,
    // whose fingerprint or validation deals with it. A built file still queued past the wait isn't written.
    void flush(double timeoutSeconds);

    // For the background builder (N1). Whether an entry is held for this playlist: a panel opened it this session,
    // and the store's own rules write its file.
    bool holds(const PlaylistRef &ref) const { return find(ref) != nullptr; }
    // Whether a file is there for it, whatever's in it. A stat, on main, as a lookup's read is.
    bool hasFile(const PlaylistRef &ref) const;
    // What the layout files in a folder take up: the ones named by a GUID, which the sweep counts against dirCap.
    // Not what's under it, such as the art store. Any thread.
    static size_t layoutBytes(const std::string &directory);
    const std::string &directory() const { return m_directory; }
    // Whether the disk has refused a write this launch. From then on what's new stays in memory.
    bool diskRefused() const { return m_diskRefused.load(std::memory_order_acquire); }

    // What became of a built layout on the queue, on bld_write's b.
    enum class BuiltWrite : int32_t { Written = 1, HadFile = 2, OverBudget = 3, TooBig = 4, Failed = 5 };

    // Whether built files stop at a folder of this many layout bytes: once it has reached the budget. The builder
    // asks before it reads a playlist and the queue again before it writes one, so the two can't disagree: the file
    // that takes the folder to the budget is written, the next look ends the pass, and a later launch ends at its
    // first look, having read nothing. Built files can pass the budget by that one file, at most syncDecodeCap.
    static bool builtBudgetReached(size_t folderBytes, size_t directoryBudget) { return folderBytes >= directoryBudget; }

    // A built layout, to its file, with no place in memory, so no entry a panel put goes for it. Dated
    // kBuiltFileTime before the rename names it, so a lookup never finds it undated. No mark to clear: what's read from a file is never clean, so an item event after the
    // builder's read is found by the first open's validation. Queued in order with every other write, holding a
    // place in the gate. False, with nothing queued, if an entry is held for the playlist, the layout isn't full,
    // or the gate is closing. On the queue it isn't written if a file is there by then, if it's over the sync
    // decode cap, as a file over that is a miss when opened, or if the folder has reached directoryBudget
    // (builtBudgetReached).
    bool writeBuilt(const PlaylistRef &ref, GroupLayoutPtr full, size_t directoryBudget);

    // For tests.
    struct Counts {
        size_t fileReads = 0;
        size_t fileWrites = 0;
        size_t filesRemoved = 0;
        size_t builtWrites = 0;   // of fileWrites, the builder's
        size_t builtRefused = 0;  // built layouts the queue didn't write: a file there, too big, over budget, failed
    };
    Counts counts() const;
    size_t entryCount() const { return m_lru.size(); }
    void waitForQueueForTesting();
    void setBeforeWriteForTesting(std::function<void()> hook) { m_beforeWrite = std::move(hook); }
    // On the queue, as the write that names a built file returns, with its path.
    void setAfterBuiltRenameForTesting(std::function<void(const std::string &)> hook) { m_afterBuiltRename = std::move(hook); }

private:
    struct Entry;
    using EntryPtr = std::shared_ptr<Entry>;
    struct WriteJob;
    struct SweepJob;
    struct BuiltJob;

    std::string pathFor(const PlaylistRef &ref) const;
    EntryPtr find(const PlaylistRef &ref) const;
    void touch(const EntryPtr &entry);
    EntryPtr insert(const PlaylistRef &ref, GroupLayoutPtr layout);
    void evictOverBudget();
    void enqueueWrite(const EntryPtr &entry);
    void performWrite(const WriteJob &job);
    void performSweep(const SweepJob &job);
    void performBuiltWrite(const BuiltJob &job);
    // built: whether the file has kBuiltFileTime's date.
    GroupLayoutPtr readFile(const PlaylistRef &ref, bool countRead, bool *built = nullptr);
    void reportWriteFailure();

    const std::string m_directory;
    const Limits m_limits;
    ShutdownGate &m_gate;
    const std::function<void(const std::string &)> m_log;
    std::function<void()> m_beforeWrite;
    std::function<void(const std::string &)> m_afterBuiltRename;

    dispatch_queue_t m_queue;
    dispatch_group_t m_group;

    std::list<EntryPtr> m_lru;  // newest first
    size_t m_lruBytes = 0;
    uint64_t m_markSequence = 0;
    std::unordered_map<PlaylistRef, uint64_t, PlaylistRefHash> m_marks;  // the sequence of each playlist's last mark
    bool m_logged = false;
    std::atomic<int> m_writeErrno{0};
    std::atomic<bool> m_diskRefused{false};
    std::atomic<size_t> m_fileReads{0};
    std::atomic<size_t> m_fileWrites{0};
    std::atomic<size_t> m_filesRemoved{0};
    std::atomic<size_t> m_builtWrites{0};
    std::atomic<size_t> m_builtRefused{0};
};

}  // namespace simplaylist
