//
//  CachedLayouts.h
//  foo_simplaylist_mac
//
//  Cached layouts: an LRU in memory, over one file per playlist in a directory given to it. A
//  disposable cache, so it keeps away from config.sqlite, which holds every setting of the whole
//  player. Anything wrong with a file is a miss, and a miss costs a detection.
//
//  The API is main thread only. Encoding, writes and deletes run in order on one lane at utility
//  priority. Reads are on main, on purpose: a file this size costs less than a hop would.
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

#pragma once

#include "PlaylistRef.h"
#include "common/Executor.h"
#include "common/Files.h"
#include "common/ShutdownGate.h"

#include <atomic>
#include <cstdint>
#include <functional>
#include <list>
#include <memory>
#include <mutex>
#include <optional>
#include <string>
#include <unordered_map>
#include <vector>

JL_COMPONENT_BEGIN(simplaylist)

// What the store needs of a layout, which it never looks into. Immutable, and read on any thread.
struct CachedLayout {
    virtual ~CachedLayout() = default;
    virtual const std::string &spec() const = 0;
    virtual std::size_t itemCount() const = 0;
    virtual std::size_t groupCount() const = 0;
    virtual bool isFull() const = 0;  // of the whole list, with groups
    // About what it holds in memory.
    virtual std::size_t memoryBytes() const = 0;
    // Whether memoryBytes says the same of the other without working it out, because they share what it goes by.
    virtual bool sameMemoryAs(const CachedLayout &other) const = 0;
    virtual bool sameContentsAs(const CachedLayout &other) const = 0;
    virtual std::optional<std::string> file() const = 0;  // LayoutFile.h; nothing if it can't be written
};
using CachedLayoutPtr = std::shared_ptr<const CachedLayout>;

class CachedLayouts {
public:
    // An epoch no entry is ever clean at: the process's metadb epoch starts at 1. A put at it says the layout isn't
    // known to be right at any epoch, such as one built on a hit still to be validated.
    static constexpr std::uint64_t kNoEpoch = 0;

    // The date a built file gets (N1), in seconds since 1970: older than any file a save writes, so the sweep's
    // directory cap, which takes the oldest first, takes built files before any a panel's open wrote. A lookup that reads
    // a file with this date saves it again at its next save, with today's.
    static constexpr std::int64_t kBuiltFileTime = 1;

    // Speed design 4. A profile like the one this was sized on uses about 1 MB of disk in all.
    struct Limits {
        std::size_t lruEntries = 8;
        std::size_t lruBytes = 64u << 20;     // An estimate, about 4 MB per 200k playlist. The newest entry always stays.
        std::size_t fileCap = 32u << 20;      // Above this, no file: that playlist always detects.
        std::size_t syncDecodeCap = 8u << 20; // About 95k groups, 50 ms on main. Above this, a file is a miss when opened.
        std::size_t dirCap = 128u << 20;      // The sweep takes the oldest files down to this.
    };

    // How an entry stands against the epoch a lookup asks at (speed design 8.5, S21). Clean: put at that
    // epoch, and not marked since the tracks its put went by were read, so a switch back to it needs no
    // snapshot, fingerprint or validation. Otherwise, why not: read from its file this session and not put
    // since, whatever else holds, as a file never says what it was validated at; marked by an item event
    // after that read, which wins when the epoch has moved too; or put at another epoch.
    enum class Freshness : std::uint8_t { Clean = 1, FromFile = 2, Marked = 3, OtherEpoch = 4 };

    struct Hit {
        CachedLayoutPtr layout;
        Freshness freshness = Freshness::FromFile;
        bool clean() const { return freshness == Freshness::Clean; }
    };

    // What became of a built layout on the lane.
    enum class BuiltWrite : std::int32_t { Written = 1, HadFile = 2, OverBudget = 3, TooBig = 4, Failed = 5 };

    // A place in the process's gate for as long as a queued task has what it needs: takes that, and gives back what
    // holds both, or nothing once the gate is closing.
    using EnterGate = std::function<std::shared_ptr<void>(std::shared_ptr<void> needed)>;
    template <class Gate>
    static EnterGate entering(Gate &gate) {
        return [&gate](std::shared_ptr<void> needed) -> std::shared_ptr<void> {
            auto held = std::make_shared<GateHeld<std::shared_ptr<void>, Gate>>(gate, std::move(needed));
            return *held ? held : nullptr;
        };
    }

    struct Host {
        std::shared_ptr<Files> files;
        std::shared_ptr<Executor> executor;
        std::shared_ptr<Clock> clock;
        EnterGate enter;
        // Null for a file that isn't a whole, valid one.
        std::function<CachedLayoutPtr(std::string_view file)> decode;
        // Gets at most one line per launch, on the main thread, when the disk refuses a write. After that the store goes on
        // in memory.
        std::function<void(const std::string &)> log;
    };

    // For the probe and the tests. Any of them may be empty.
    struct Watch {
        std::function<void()> readBegins;                 // main
        std::function<void(std::size_t bytes)> readEnds;
        std::function<void()> parseBegins, parseEnds;
        std::function<void()> beforeWrite;                // on the lane, before each write
        std::function<void(const std::string &path)> afterBuiltRename;   // as the write that names a built file returns
        std::function<void(std::size_t bytes, BuiltWrite outcome)> builtEnds;
    };

    CachedLayouts(std::string directory, Limits limits, Host host, Watch watch = {});
    ~CachedLayouts();
    CachedLayouts(const CachedLayouts &) = delete;
    CachedLayouts &operator=(const CachedLayouts &) = delete;

    // What's cached for this playlist, if it was made for this spec and item count, and how it stands at
    // this epoch. The fingerprint is the caller's to check, since it needs the track list, and a clean hit
    // has no need of it.
    std::optional<Hit> lookup(const PlaylistRef &ref, const std::string &specKey, std::size_t itemCount, std::uint64_t epoch);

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
    void put(const PlaylistRef &ref, CachedLayoutPtr full, std::uint64_t validatedEpoch, std::uint64_t readMarks);

    // An item event on the playlist: what's held, or put from a read before now, may not be its layout.
    // Kept by playlist whether or not anything's held, as a job out can put the first entry with what it
    // read before this. Not saved: a later session reads files, never clean. A sweep lets go of the marks
    // of playlists not in its list, so there's at most one for each playlist the session has marked.
    void markDirty(const PlaylistRef &ref) { m_marks[ref] = ++m_markSequence; }
    // How many marks there have been, for every playlist, this session: what a put's readMarks is taken from.
    std::uint64_t markSequence() const { return m_markSequence; }
    // Whether the playlist has been marked since markSequence() said `sequence`: an item event has changed its list
    // since, whatever's held for it. A list taken then is still the playlist's if not (E1).
    bool markedSince(const PlaylistRef &ref, std::uint64_t sequence) const {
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
    static std::size_t layoutBytes(Files &files, const std::string &directory);
    const std::string &directory() const { return m_directory; }
    // Whether the disk has refused a write this launch. From then on what's new stays in memory.
    bool diskRefused() const { return m_diskRefused.load(std::memory_order_acquire); }

    // Whether built files stop at a folder of this many layout bytes: once it has reached the budget. The builder
    // asks before it reads a playlist and the lane again before it writes one, so the two can't disagree: the file
    // that takes the folder to the budget is written, the next look ends the pass, and a later launch ends at its
    // first look, having read nothing. Built files can pass the budget by that one file, at most syncDecodeCap.
    static bool builtBudgetReached(std::size_t folderBytes, std::size_t directoryBudget) { return folderBytes >= directoryBudget; }

    // A built layout, to its file, with no place in memory, so no entry a panel put goes for it. Dated
    // kBuiltFileTime before the rename names it, so a lookup never finds it undated. No mark to clear: what's read from
    // a file is never clean, so an item event after the builder's read is found by the first open's validation. Queued in
    // order with every other write, holding a place in the gate. False, with nothing queued, if an entry is held for the
    // playlist, the layout isn't full, or the gate is closing. On the lane it isn't written if a file is there by then, if
    // it's over the sync decode cap, as a file over that is a miss when opened, or if the folder has reached
    // directoryBudget (builtBudgetReached).
    bool writeBuilt(const PlaylistRef &ref, CachedLayoutPtr full, std::size_t directoryBudget);

    // For tests.
    struct Counts {
        std::size_t fileReads = 0;
        std::size_t fileWrites = 0;
        std::size_t filesRemoved = 0;
        std::size_t builtWrites = 0;   // of fileWrites, the builder's
        std::size_t builtRefused = 0;  // built layouts the lane didn't write: a file there, too big, over budget, failed
    };
    Counts counts() const;
    std::size_t entryCount() const { return m_lru.size(); }
    void waitForLane();

private:
    struct Entry;
    using EntryPtr = std::shared_ptr<Entry>;
    struct WriteJob;
    struct SweepJob;
    struct BuiltJob;

    std::string pathFor(const PlaylistRef &ref) const;
    EntryPtr find(const PlaylistRef &ref) const;
    void touch(const EntryPtr &entry);
    EntryPtr insert(const PlaylistRef &ref, CachedLayoutPtr layout);
    void evictOverBudget();
    void enqueueWrite(const EntryPtr &entry);
    void performWrite(const WriteJob &job);
    void performSweep(const SweepJob &job);
    void performBuiltWrite(const BuiltJob &job);
    // A write whole or not at all under its final name. What refused it, if something did.
    std::optional<std::string> writeFile(const PlaylistRef &ref, const std::string &text, std::optional<WallTime> modified);
    void removeFile(const std::string &path);
    void refused(std::string why);
    // built: whether the file has kBuiltFileTime's date.
    CachedLayoutPtr readFile(const PlaylistRef &ref, bool countRead, bool *built = nullptr);
    void reportWriteFailure();
    // A task of the lane with a place in the gate for its job. False once the gate is closing.
    template <class Job>
    bool post(Job job, void (CachedLayouts::*perform)(const Job &));

    const std::string m_directory;
    const Limits m_limits;
    const Host m_host;
    const Watch m_watch;
    const std::shared_ptr<Lane> m_lane;

    std::list<EntryPtr> m_lru;  // newest first
    std::size_t m_lruBytes = 0;
    std::uint64_t m_markSequence = 0;
    std::unordered_map<PlaylistRef, std::uint64_t, PlaylistRefHash> m_marks;  // the sequence of each playlist's last mark
    bool m_logged = false;
    std::mutex m_refusalMutex;
    std::optional<std::string> m_refusal;  // the last one not looked at yet
    std::atomic<bool> m_diskRefused{false};
    std::atomic<std::size_t> m_fileReads{0};
    std::atomic<std::size_t> m_fileWrites{0};
    std::atomic<std::size_t> m_filesRemoved{0};
    std::atomic<std::size_t> m_builtWrites{0};
    std::atomic<std::size_t> m_builtRefused{0};
};

JL_COMPONENT_END
