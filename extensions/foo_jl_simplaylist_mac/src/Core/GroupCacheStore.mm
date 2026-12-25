//
//  GroupCacheStore.mm
//  foo_simplaylist_mac
//
//  See GroupCacheStore.h.
//

#import "GroupCacheStore.h"

#import "GroupCacheCodec.h"

#include "AtomicFile.h"
#include "OpenPathTimers.h"
#include "common/Text.h"

#include <algorithm>
#include <cerrno>
#include <chrono>
#include <cstring>
#include <fcntl.h>
#include <sys/stat.h>
#include <unistd.h>
#include <unordered_set>

namespace simplaylist {

namespace {

const char kFileSuffix[] = ".json";
const char kTempSuffix[] = ".json.tmp";
const size_t kGuidLength = 36;

// About what it holds in memory: boxed numbers are pointers, a header is an object and its text.
size_t estimatedBytes(const GroupLayout &layout) {
    size_t bytes = 256 + layout.groupStarts.size() * 80 + layout.subgroupStarts.size() * 64;
    for (const std::string &header : layout.groupHeaders) bytes += jl::text::utf16Length(header);
    for (const std::string &header : layout.subgroupHeaders) bytes += jl::text::utf16Length(header);
    return bytes;
}

// What estimatedBytes reads is the same in both: the same header arrays, and as many starts. A one-track edit's layout
// keeps the headers it didn't change (E1), so its put doesn't read every header's length again, a cache miss apiece.
bool sameEstimate(const GroupLayout &a, const GroupLayout &b) {
    return a.groupHeaders.same(b.groupHeaders) && a.subgroupHeaders.same(b.subgroupHeaders) &&
           a.groupStarts.size() == b.groupStarts.size() && a.subgroupStarts.size() == b.subgroupStarts.size();
}

bool sameContents(const GroupLayout &a, const GroupLayout &b) {
    return a.fingerprint == b.fingerprint && a.specKey == b.specKey && equalRaw(a, b) &&
           a.groupDurations == b.groupDurations;
}

}  // namespace

struct GroupCacheStore::Entry {
    PlaylistRef ref;
    GroupLayoutPtr layout;
    size_t bytes = 0;
    std::optional<uint64_t> validatedEpoch;
    uint64_t readMarks = 0;  // the mark sequence when the tracks its last put went by were read

    // Generations count contents. Main thread, but for what a write block reports.
    uint64_t generation = 1;
    uint64_t queuedGeneration = 0;
    std::atomic<uint64_t> savedGeneration{0};
    std::atomic<uint64_t> failedGeneration{0};
    std::atomic<int> writesQueued{0};
    bool fileKnown = false;  // a file for this playlist exists, whatever's in it

    bool unsaved() const { return savedGeneration.load(std::memory_order_acquire) != generation; }
};

struct GroupCacheStore::WriteJob {
    EntryPtr entry;
    GroupLayoutPtr layout;
    uint64_t generation = 0;
    bool queued = false;
};

struct GroupCacheStore::SweepJob {
    std::unordered_set<PlaylistRef, PlaylistRefHash> live;
    std::unordered_set<PlaylistRef, PlaylistRefHash> inMemory;
};

struct GroupCacheStore::BuiltJob {
    PlaylistRef ref;
    GroupLayoutPtr layout;
    size_t directoryBudget = 0;
};

GroupCacheStore::GroupCacheStore(std::string directory, Limits limits, ShutdownGate &gate,
                                 std::function<void(const std::string &)> log)
    : m_directory(std::move(directory)),
      m_limits(limits),
      m_gate(gate),
      m_log(std::move(log)),
      m_queue(dispatch_queue_create("simplaylist.layoutcache",
                                    dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL, QOS_CLASS_UTILITY, 0))),
      m_group(dispatch_group_create()) {}

GroupCacheStore::~GroupCacheStore() {
    dispatch_group_wait(m_group, DISPATCH_TIME_FOREVER);
}

std::string GroupCacheStore::pathFor(const PlaylistRef &ref) const {
    return m_directory + "/" + ref.toString() + kFileSuffix;
}

GroupCacheStore::EntryPtr GroupCacheStore::find(const PlaylistRef &ref) const {
    for (const EntryPtr &entry : m_lru) {
        if (entry->ref == ref) return entry;
    }
    return nullptr;
}

void GroupCacheStore::touch(const EntryPtr &entry) {
    const auto at = std::find(m_lru.begin(), m_lru.end(), entry);
    if (at != m_lru.begin() && at != m_lru.end()) m_lru.splice(m_lru.begin(), m_lru, at);
}

GroupCacheStore::EntryPtr GroupCacheStore::insert(const PlaylistRef &ref, GroupLayoutPtr layout) {
    EntryPtr entry = std::make_shared<Entry>();
    entry->ref = ref;
    entry->bytes = estimatedBytes(*layout);
    entry->layout = std::move(layout);
    m_lruBytes += entry->bytes;
    m_lru.push_front(entry);
    return entry;
}

// An entry with a write on its way stays, so switching away and back can't read an older file.
// One the disk has refused may go: from then on it's memory-only, and memory has a limit too.
void GroupCacheStore::evictOverBudget() {
    auto overBudget = [this] { return m_lru.size() > m_limits.lruEntries || m_lruBytes > m_limits.lruBytes; };
    if (!overBudget() || m_lru.size() < 2) return;
    for (auto at = std::prev(m_lru.end()); at != m_lru.begin() && overBudget();) {
        const auto candidate = at--;
        const EntryPtr &entry = *candidate;
        if (entry->writesQueued.load(std::memory_order_acquire) > 0) continue;
        if (entry->unsaved() && entry->failedGeneration.load(std::memory_order_acquire) != entry->generation) {
            enqueueWrite(entry);
            continue;
        }
        m_lruBytes -= entry->bytes;
        m_lru.erase(candidate);
    }
}

void GroupCacheStore::enqueueWrite(const EntryPtr &entry) {
    if (entry->queuedGeneration == entry->generation) return;
    WriteJob job;
    job.entry = entry;
    job.layout = entry->layout;
    job.generation = entry->generation;
    job.queued = true;
    // The block owns its place, so the wait covers it whether it has run or not yet.
    auto held = std::make_shared<GateHeld<WriteJob>>(m_gate, std::move(job));
    if (!*held) return;  // closing: it stays unsaved, and flush takes it
    entry->queuedGeneration = entry->generation;
    entry->writesQueued.fetch_add(1, std::memory_order_acq_rel);
    dispatch_group_async(m_group, m_queue, ^{
        performWrite(held->value());
    });
}

void GroupCacheStore::performWrite(const WriteJob &job) {
    @autoreleasepool {
        if (m_beforeWrite) m_beforeWrite();
        const std::string path = pathFor(job.entry->ref);
        NSData *data = encodeGroupCache(*job.layout);
        int failure = 0;
        if (!data || data.length > m_limits.fileCap) {
            // Can't be cached. A file left from before could never be refreshed, and would be
            // read and corrected on every open, so it goes.
            if (unlink(path.c_str()) == 0) m_filesRemoved.fetch_add(1, std::memory_order_relaxed);
        } else {
            failure = writeAtomically(m_directory, path, m_directory + "/" + job.entry->ref.toString() + kTempSuffix, data);
            if (failure == 0) m_fileWrites.fetch_add(1, std::memory_order_relaxed);
        }
        if (failure == 0) {
            job.entry->savedGeneration.store(job.generation, std::memory_order_release);
        } else {
            job.entry->failedGeneration.store(job.generation, std::memory_order_release);
            m_writeErrno.store(failure, std::memory_order_release);
            m_diskRefused.store(true, std::memory_order_release);
        }
    }
    if (job.queued) job.entry->writesQueued.fetch_sub(1, std::memory_order_acq_rel);
}

void GroupCacheStore::reportWriteFailure() {
    const int failure = m_writeErrno.exchange(0, std::memory_order_acq_rel);
    if (failure == 0 || m_logged) return;
    m_logged = true;
    if (m_log) m_log("layout cache isn't saving to disk: " + std::string(std::strerror(failure)));
}

GroupLayoutPtr GroupCacheStore::readFile(const PlaylistRef &ref, bool countRead, bool *built) {
    const std::string path = pathFor(ref);
    struct stat info;
    if (stat(path.c_str(), &info) != 0 || !S_ISREG(info.st_mode)) return nullptr;
    if ((size_t)info.st_size > m_limits.syncDecodeCap || (size_t)info.st_size > m_limits.fileCap) return nullptr;
    if (built) *built = info.st_mtime == kBuiltFileTime;

    SPL_BEGIN(cache_get);
    NSData *data = [NSData dataWithContentsOfFile:@(path.c_str())];
    SPL_END(cache_get, (int32_t)data.length);
    if (countRead) m_fileReads.fetch_add(1, std::memory_order_relaxed);

    SPL_BEGIN(cache_parse);
    GroupLayoutPtr layout = decodeGroupCache(data);
    SPL_END(cache_parse);
    return layout;
}

std::optional<GroupCacheStore::Hit> GroupCacheStore::lookup(const PlaylistRef &ref, const std::string &specKey,
                                                            size_t itemCount, uint64_t epoch) {
    reportWriteFailure();
    if (const EntryPtr entry = find(ref)) {
        touch(entry);
        if (entry->layout->specKey != specKey || entry->layout->itemCount != itemCount) return std::nullopt;
        Hit hit;
        hit.layout = entry->layout;
        const auto mark = m_marks.find(ref);
        if (!entry->validatedEpoch) {
            hit.freshness = Freshness::FromFile;  // read this session, and not put since
        } else if (mark != m_marks.end() && mark->second > entry->readMarks) {
            hit.freshness = Freshness::Marked;
        } else {
            hit.freshness = *entry->validatedEpoch == epoch ? Freshness::Clean : Freshness::OtherEpoch;
        }
        return hit;
    }

    bool built = false;
    GroupLayoutPtr layout = readFile(ref, true, &built);
    if (!layout) return std::nullopt;

    // Kept even if it doesn't fit: a window asks for its average straight after, and a second decode is
    // what that would cost. It's what the file has, so it writes nothing, and the next put replaces it.
    // Unless the builder wrote it: then it stays unsaved, so its next save, an eviction or quit writes it
    // again with today's date, and the sweep's cap no longer takes it first. A panel has opened it.
    const EntryPtr entry = insert(ref, layout);
    entry->savedGeneration.store(built ? 0 : entry->generation, std::memory_order_release);
    entry->fileKnown = true;
    evictOverBudget();
    if (layout->specKey != specKey || layout->itemCount != itemCount) return std::nullopt;

    Hit hit;
    hit.layout = std::move(layout);
    hit.freshness = Freshness::FromFile;
    return hit;
}

std::optional<double> GroupCacheStore::staleAverageGroupSize(const PlaylistRef &ref) {
    const EntryPtr entry = find(ref);
    GroupLayoutPtr layout = entry ? entry->layout : readFile(ref, false);
    if (!layout || layout->groupStarts.size() == 0) return std::nullopt;
    return (double)layout->itemCount / (double)layout->groupStarts.size();
}

void GroupCacheStore::put(const PlaylistRef &ref, GroupLayoutPtr full, uint64_t validatedEpoch, uint64_t readMarks) {
    reportWriteFailure();
    if (!full || !full->isFull()) return;

    EntryPtr entry = find(ref);
    if (entry) {
        touch(entry);
        if (!sameContents(*entry->layout, *full)) {
            m_lruBytes -= entry->bytes;
            if (!sameEstimate(*entry->layout, *full)) entry->bytes = estimatedBytes(*full);
            m_lruBytes += entry->bytes;
            entry->layout = std::move(full);
            entry->generation++;
        }
    } else {
        entry = insert(ref, std::move(full));
    }
    entry->validatedEpoch = validatedEpoch;
    entry->readMarks = readMarks;

    if (!entry->fileKnown) {
        entry->fileKnown = true;
        enqueueWrite(entry);
    }
    evictOverBudget();
}

void GroupCacheStore::markDirty(const PlaylistRef &ref) {
    m_marks[ref] = ++m_markSequence;
}

void GroupCacheStore::saveIfNeeded(const PlaylistRef &ref) {
    reportWriteFailure();
    const EntryPtr entry = find(ref);
    if (entry && entry->unsaved()) enqueueWrite(entry);
    evictOverBudget();
}

void GroupCacheStore::sweep(const std::vector<PlaylistRef> &live) {
    reportWriteFailure();
    if (live.empty()) return;
    SweepJob job;
    job.live.insert(live.begin(), live.end());
    for (const EntryPtr &entry : m_lru) job.inMemory.insert(entry->ref);
    // Nothing is put for a playlist that's gone, so its mark has nothing left to do.
    for (auto mark = m_marks.begin(); mark != m_marks.end();) {
        mark = job.live.count(mark->first) ? std::next(mark) : m_marks.erase(mark);
    }
    auto held = std::make_shared<GateHeld<SweepJob>>(m_gate, std::move(job));
    if (!*held) return;
    dispatch_group_async(m_group, m_queue, ^{
        performSweep(held->value());
    });
}

void GroupCacheStore::performSweep(const SweepJob &job) {
    @autoreleasepool {
        struct File {
            std::string path;
            PlaylistRef ref;
            size_t size;
            time_t modified;
        };
        std::vector<File> files;
        size_t total = 0;

        auto remove = [this](const std::string &path) {
            if (unlink(path.c_str()) == 0) m_filesRemoved.fetch_add(1, std::memory_order_relaxed);
        };

        NSArray<NSString *> *names = [[NSFileManager defaultManager] contentsOfDirectoryAtPath:@(m_directory.c_str()) error:nil];
        for (NSString *nameText in names) {
            const std::string name = nameText.UTF8String;
            // <GUID> and one of two suffixes, or it isn't ours. The serial queue means no write is
            // under way, so a temp file here is a crash's.
            if (name.size() <= kGuidLength) continue;
            const std::string suffix = name.substr(kGuidLength);
            if (suffix != kFileSuffix && suffix != kTempSuffix) continue;
            const std::optional<PlaylistRef> ref = PlaylistRef::parse(name.substr(0, kGuidLength));
            if (!ref) continue;

            const std::string path = m_directory + "/" + name;
            if (suffix == kTempSuffix) {
                remove(path);
                continue;
            }
            if (job.live.count(*ref) == 0) {
                remove(path);
                continue;
            }
            struct stat info;
            if (stat(path.c_str(), &info) != 0 || !S_ISREG(info.st_mode)) continue;
            files.push_back({path, *ref, (size_t)info.st_size, info.st_mtime});
            total += (size_t)info.st_size;
        }

        if (total <= m_limits.dirCap) return;
        std::sort(files.begin(), files.end(), [](const File &a, const File &b) { return a.modified < b.modified; });
        for (const File &file : files) {
            if (total <= m_limits.dirCap) break;
            if (job.inMemory.count(file.ref) > 0) continue;  // written again, from memory, at its next save
            remove(file.path);
            total -= file.size;
        }
    }
}

void GroupCacheStore::flush(double timeoutSeconds) {
    using Clock = std::chrono::steady_clock;
    const Clock::time_point deadline =
        Clock::now() + std::chrono::duration_cast<Clock::duration>(std::chrono::duration<double>(timeoutSeconds));

    const dispatch_time_t waitUntil = dispatch_time(DISPATCH_TIME_NOW, (int64_t)(timeoutSeconds * NSEC_PER_SEC));
    if (dispatch_group_wait(m_group, waitUntil) != 0) {
        // Something on the queue is stuck, so nothing here may touch the same files.
        reportWriteFailure();
        return;
    }

    for (const EntryPtr &entry : m_lru) {
        if (Clock::now() >= deadline) break;
        if (!entry->unsaved()) continue;
        WriteJob job;
        job.entry = entry;
        job.layout = entry->layout;
        job.generation = entry->generation;
        performWrite(job);
    }
    reportWriteFailure();
}

bool GroupCacheStore::hasFile(const PlaylistRef &ref) const {
    struct stat info;
    return stat(pathFor(ref).c_str(), &info) == 0;
}

size_t GroupCacheStore::layoutBytes(const std::string &directory) {
    size_t total = 0;
    @autoreleasepool {
        NSArray<NSString *> *names = [[NSFileManager defaultManager] contentsOfDirectoryAtPath:@(directory.c_str()) error:nil];
        for (NSString *nameText in names) {
            const std::string name = nameText.UTF8String;
            if (name.size() != kGuidLength + sizeof(kFileSuffix) - 1 || name.substr(kGuidLength) != kFileSuffix) continue;
            if (!PlaylistRef::parse(name.substr(0, kGuidLength))) continue;
            struct stat info;
            if (stat((directory + "/" + name).c_str(), &info) != 0 || !S_ISREG(info.st_mode)) continue;
            total += (size_t)info.st_size;
        }
    }
    return total;
}

bool GroupCacheStore::writeBuilt(const PlaylistRef &ref, GroupLayoutPtr full, size_t directoryBudget) {
    reportWriteFailure();
    if (!full || !full->isFull() || find(ref)) return false;
    BuiltJob job;
    job.ref = ref;
    job.layout = std::move(full);
    job.directoryBudget = directoryBudget;
    auto held = std::make_shared<GateHeld<BuiltJob>>(m_gate, std::move(job));
    if (!*held) return false;
    dispatch_group_async(m_group, m_queue, ^{
        performBuiltWrite(held->value());
    });
    return true;
}

// On the queue, so no other write of the store's is under way, and what it finds in the folder is what's there.
void GroupCacheStore::performBuiltWrite(const BuiltJob &job) {
    @autoreleasepool {
        if (m_beforeWrite) m_beforeWrite();
        const std::string path = pathFor(job.ref);
        BuiltWrite outcome = BuiltWrite::Written;
        NSData *data = nil;
        struct stat info;
        if (stat(path.c_str(), &info) == 0) {
            // A panel's save got here first, or another launch's file: either is at least as new.
            outcome = BuiltWrite::HadFile;
        } else {
            data = encodeGroupCache(*job.layout);
            if (!data || data.length > m_limits.syncDecodeCap || data.length > m_limits.fileCap) {
                outcome = BuiltWrite::TooBig;
            } else if (builtBudgetReached(layoutBytes(m_directory), job.directoryBudget)) {
                outcome = BuiltWrite::OverBudget;
            } else {
                // Dated before the rename names it: a lookup on main that found it undated would take it for a panel's.
                const int failure = writeAtomically(m_directory, path, m_directory + "/" + job.ref.toString() + kTempSuffix, data,
                                                    kBuiltFileTime);
                if (m_afterBuiltRename) m_afterBuiltRename(path);
                if (failure != 0) {
                    outcome = BuiltWrite::Failed;
                    m_writeErrno.store(failure, std::memory_order_release);
                    m_diskRefused.store(true, std::memory_order_release);
                } else {
                    m_fileWrites.fetch_add(1, std::memory_order_relaxed);
                    m_builtWrites.fetch_add(1, std::memory_order_relaxed);
                }
            }
        }
        if (outcome != BuiltWrite::Written) m_builtRefused.fetch_add(1, std::memory_order_relaxed);
        SPL_MARK(bld_write, data ? (int32_t)data.length : 0, (int32_t)outcome);
    }
}

GroupCacheStore::Counts GroupCacheStore::counts() const {
    Counts counts;
    counts.fileReads = m_fileReads.load(std::memory_order_relaxed);
    counts.fileWrites = m_fileWrites.load(std::memory_order_relaxed);
    counts.filesRemoved = m_filesRemoved.load(std::memory_order_relaxed);
    counts.builtWrites = m_builtWrites.load(std::memory_order_relaxed);
    counts.builtRefused = m_builtRefused.load(std::memory_order_relaxed);
    return counts;
}

void GroupCacheStore::waitForQueueForTesting() {
    dispatch_group_wait(m_group, DISPATCH_TIME_FOREVER);
}

}  // namespace simplaylist
