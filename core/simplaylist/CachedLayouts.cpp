//
//  CachedLayouts.cpp
//  foo_simplaylist_mac
//
//  See CachedLayouts.h.
//

#include "CachedLayouts.h"

#include "LayoutFile.h"
#include "common/Text.h"

#include <algorithm>
#include <unordered_set>

JL_COMPONENT_BEGIN(simplaylist)
namespace {

const char kFileSuffix[] = ".json";
const char kTempSuffix[] = ".json.tmp";
const std::size_t kGuidLength = 36;

const WallTime kBuiltDate{std::chrono::seconds(CachedLayouts::kBuiltFileTime)};

ByteView view(const std::string &text) { return {reinterpret_cast<const std::uint8_t *>(text.data()), text.size()}; }

// A whole file's size, following a link; nothing for a folder.
std::optional<FileInfo> fileAt(Files &files, const std::string &path) {
    const Result<FileInfo> info = files.stat(path);
    if (!info || info.value().type != FileInfo::Type::File) return std::nullopt;
    return info.value();
}

// Whether memoryBytes says the same of both without working it out: the same lists of headers, and as many starts. A
// one-track edit's layout keeps the headers it didn't change (E1), so its put doesn't read every header's length again, a
// cache miss apiece.
bool sameMemory(const GroupLayout &a, const GroupLayout &b) {
    return a.groupHeaders.same(b.groupHeaders) && a.subgroupHeaders.same(b.subgroupHeaders) &&
           a.groupStarts.size() == b.groupStarts.size() && a.subgroupStarts.size() == b.subgroupStarts.size();
}

bool sameContents(const GroupLayout &a, const GroupLayout &b) {
    return a.fingerprint == b.fingerprint && a.specKey == b.specKey && equalRaw(a, b) && a.groupDurations == b.groupDurations;
}

}  // namespace

struct CachedLayouts::Entry {
    PlaylistRef ref;
    GroupLayoutPtr layout;
    std::size_t bytes = 0;
    std::optional<std::uint64_t> validatedEpoch;
    std::uint64_t readMarks = 0;  // the mark sequence when the tracks its last put went by were read

    // Generations count contents. Main thread, but for what a write reports.
    std::uint64_t generation = 1;
    std::uint64_t queuedGeneration = 0;
    std::atomic<std::uint64_t> savedGeneration{0};
    std::atomic<std::uint64_t> failedGeneration{0};
    std::atomic<int> writesQueued{0};
    bool fileKnown = false;  // a file for this playlist exists, whatever's in it

    bool unsaved() const { return savedGeneration.load(std::memory_order_acquire) != generation; }
};

struct CachedLayouts::WriteJob {
    EntryPtr entry;
    GroupLayoutPtr layout;
    std::uint64_t generation = 0;
    bool queued = false;
};

struct CachedLayouts::SweepJob {
    std::unordered_set<PlaylistRef, PlaylistRefHash> live;
    std::unordered_set<PlaylistRef, PlaylistRefHash> inMemory;
};

struct CachedLayouts::BuiltJob {
    PlaylistRef ref;
    GroupLayoutPtr layout;
    std::size_t directoryBudget = 0;
};

CachedLayouts::CachedLayouts(std::string directory, Limits limits, Host host, Watch watch)
    : m_directory(std::move(directory)),
      m_limits(limits),
      m_host(std::move(host)),
      m_watch(std::move(watch)),
      m_lane(m_host.executor->makeLane("simplaylist.layoutcache", Priority::Utility)) {}

CachedLayouts::~CachedLayouts() { waitForLane(); }

std::size_t CachedLayouts::memoryBytes(const GroupLayout &layout) {
    std::size_t bytes = 256 + layout.groupStarts.size() * 80 + layout.subgroupStarts.size() * 64;
    for (const std::string &header : layout.groupHeaders) bytes += text::utf16Length(header);
    for (const std::string &header : layout.subgroupHeaders) bytes += text::utf16Length(header);
    return bytes;
}

void CachedLayouts::waitForLane() {
    while (!m_lane->waitIdle(std::chrono::hours(1))) {}
}

std::string CachedLayouts::pathFor(const PlaylistRef &ref) const { return m_directory + "/" + ref.toString() + kFileSuffix; }

CachedLayouts::EntryPtr CachedLayouts::find(const PlaylistRef &ref) const {
    for (const EntryPtr &entry : m_lru) {
        if (entry->ref == ref) return entry;
    }
    return nullptr;
}

void CachedLayouts::touch(const EntryPtr &entry) {
    const auto at = std::find(m_lru.begin(), m_lru.end(), entry);
    if (at != m_lru.begin() && at != m_lru.end()) m_lru.splice(m_lru.begin(), m_lru, at);
}

CachedLayouts::EntryPtr CachedLayouts::insert(const PlaylistRef &ref, GroupLayoutPtr layout) {
    EntryPtr entry = std::make_shared<Entry>();
    entry->ref = ref;
    entry->bytes = memoryBytes(*layout);
    entry->layout = std::move(layout);
    m_lruBytes += entry->bytes;
    m_lru.push_front(entry);
    return entry;
}

// An entry with a write on its way stays, so switching away and back can't read an older file.
// One the disk has refused may go: from then on it's memory-only, and memory has a limit too.
void CachedLayouts::evictOverBudget() {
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

// The task owns its place, so the wait covers it whether it has run or not yet.
template <class Job>
bool CachedLayouts::post(Job job, void (CachedLayouts::*perform)(const Job &)) {
    auto needed = std::make_shared<Job>(std::move(job));
    const Job *at = needed.get();
    std::shared_ptr<void> held = m_host.enter(std::move(needed));
    if (!held) return false;
    m_lane->post([this, perform, at, held = std::move(held)] { (this->*perform)(*at); });
    return true;
}

void CachedLayouts::enqueueWrite(const EntryPtr &entry) {
    if (entry->queuedGeneration == entry->generation) return;
    WriteJob job;
    job.entry = entry;
    job.layout = entry->layout;
    job.generation = entry->generation;
    job.queued = true;
    // Before the post: the write counts it down, and may be done by the time post returns.
    entry->writesQueued.fetch_add(1, std::memory_order_acq_rel);
    if (post(std::move(job), &CachedLayouts::performWrite)) {
        entry->queuedGeneration = entry->generation;
    } else {
        entry->writesQueued.fetch_sub(1, std::memory_order_acq_rel);  // closing: it stays unsaved, and flush takes it
    }
}

std::optional<std::string> CachedLayouts::writeFile(const PlaylistRef &ref, const std::string &text,
                                                    std::optional<WallTime> modified) {
    const std::string path = pathFor(ref);
    // A crash leaves the old file, and at worst a temp file the sweep removes. The date is set before the rename, which
    // keeps it, so nothing sees the file under its name with another.
    const std::string temp = m_directory + "/" + ref.toString() + kTempSuffix;
    WriteOptions options;
    options.atomic = false;
    options.modified = modified;
    Files &files = *m_host.files;
    Status status = files.write(temp, view(text), options);
    if (!status && status.error().kind == ErrorKind::NotFound) {
        (void)files.makeFolder(m_directory, true);
        status = files.write(temp, view(text), options);
    }
    if (status) {
        status = files.rename(temp, path, true);
        // A file marked read-only holds nothing but what this one has newer, so it doesn't stand in the way.
        if (!status && status.error().kind == ErrorKind::Denied && fileAt(files, path) && files.remove(path)) {
            status = files.rename(temp, path, true);
        }
    }
    if (status) return std::nullopt;
    if (fileAt(files, temp)) (void)files.remove(temp);
    // Without the file's name, which says nothing to whoever reads the console.
    std::string why = status.error().message;
    for (const std::string &name : {temp, path}) {
        if (why.compare(0, name.size() + 2, name + ": ") == 0) why.erase(0, name.size() + 2);
    }
    return why;
}

void CachedLayouts::removeFile(const std::string &path) {
    // Never a folder, which remove would take if it's empty.
    const Result<FileInfo> info = m_host.files->stat(path, false);
    if (!info || info.value().type == FileInfo::Type::Folder) return;
    if (m_host.files->remove(path)) m_filesRemoved.fetch_add(1, std::memory_order_relaxed);
}

void CachedLayouts::refused(std::string why) {
    {
        std::lock_guard lock(m_refusalMutex);
        m_refusal = std::move(why);
    }
    m_diskRefused.store(true, std::memory_order_release);
}

void CachedLayouts::performWrite(const WriteJob &job) {
    if (m_watch.beforeWrite) m_watch.beforeWrite();
    const std::optional<std::string> text = layoutfile::encode(*job.layout);
    std::optional<std::string> refusal;
    if (!text || text->size() > m_limits.fileCap) {
        // Can't be cached. A file left from before could never be refreshed, and would be
        // read and corrected on every open, so it goes.
        removeFile(pathFor(job.entry->ref));
    } else {
        refusal = writeFile(job.entry->ref, *text, std::nullopt);
        if (!refusal) m_fileWrites.fetch_add(1, std::memory_order_relaxed);
    }
    if (!refusal) {
        job.entry->savedGeneration.store(job.generation, std::memory_order_release);
    } else {
        job.entry->failedGeneration.store(job.generation, std::memory_order_release);
        refused(std::move(*refusal));
    }
    if (job.queued) job.entry->writesQueued.fetch_sub(1, std::memory_order_acq_rel);
}

void CachedLayouts::reportWriteFailure() {
    std::optional<std::string> why;
    {
        std::lock_guard lock(m_refusalMutex);
        why.swap(m_refusal);
    }
    if (!why || m_logged) return;
    m_logged = true;
    if (m_host.log) m_host.log("layout cache isn't saving to disk: " + *why);
}

GroupLayoutPtr CachedLayouts::readFile(const PlaylistRef &ref, bool countRead, bool *built) {
    const std::string path = pathFor(ref);
    const std::optional<FileInfo> info = fileAt(*m_host.files, path);
    if (!info || info->size > m_limits.syncDecodeCap || info->size > m_limits.fileCap) return nullptr;
    if (built) *built = std::chrono::floor<std::chrono::seconds>(info->modified) == kBuiltDate;

    if (m_watch.readBegins) m_watch.readBegins();
    const Result<Bytes> read = m_host.files->read(path);
    // Nothing, which decodes as a damaged file does, if the disk refuses.
    std::string_view text;
    if (read) text = {reinterpret_cast<const char *>(read.value().data()), read.value().size()};
    if (m_watch.readEnds) m_watch.readEnds(text.size());
    if (countRead) m_fileReads.fetch_add(1, std::memory_order_relaxed);

    if (m_watch.parseBegins) m_watch.parseBegins();
    GroupLayoutPtr layout = layoutfile::decode(text);
    if (m_watch.parseEnds) m_watch.parseEnds();
    return layout;
}

std::optional<LayoutHit> CachedLayouts::lookup(const PlaylistRef &ref, const std::string &specKey,
                                                        std::size_t itemCount, std::uint64_t epoch) {
    reportWriteFailure();
    if (const EntryPtr entry = find(ref)) {
        touch(entry);
        if (entry->layout->specKey != specKey || entry->layout->itemCount != itemCount) return std::nullopt;
        LayoutHit hit;
        hit.layout = entry->layout;
        if (!entry->validatedEpoch) {
            hit.freshness = LayoutFreshness::FromFile;  // read this session, and not put since
        } else if (markedSince(ref, entry->readMarks)) {
            hit.freshness = LayoutFreshness::Marked;
        } else {
            hit.freshness = *entry->validatedEpoch == epoch ? LayoutFreshness::Clean : LayoutFreshness::OtherEpoch;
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

    LayoutHit hit;
    hit.layout = std::move(layout);
    hit.freshness = LayoutFreshness::FromFile;
    return hit;
}

std::optional<double> CachedLayouts::staleAverageGroupSize(const PlaylistRef &ref) {
    const EntryPtr entry = find(ref);
    const GroupLayoutPtr layout = entry ? entry->layout : readFile(ref, false);
    if (!layout || layout->groupStarts.size() == 0) return std::nullopt;
    return (double)layout->itemCount / (double)layout->groupStarts.size();
}

void CachedLayouts::put(const PlaylistRef &ref, GroupLayoutPtr full, std::uint64_t validatedEpoch, std::uint64_t readMarks) {
    reportWriteFailure();
    if (!full || !full->isFull()) return;

    EntryPtr entry = find(ref);
    if (entry) {
        touch(entry);
        if (!sameContents(*entry->layout, *full)) {
            m_lruBytes -= entry->bytes;
            if (!sameMemory(*entry->layout, *full)) entry->bytes = memoryBytes(*full);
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

void CachedLayouts::saveIfNeeded(const PlaylistRef &ref) {
    reportWriteFailure();
    const EntryPtr entry = find(ref);
    if (entry && entry->unsaved()) enqueueWrite(entry);
    evictOverBudget();
}

void CachedLayouts::sweep(const std::vector<PlaylistRef> &live) {
    reportWriteFailure();
    if (live.empty()) return;
    SweepJob job;
    job.live.insert(live.begin(), live.end());
    for (const EntryPtr &entry : m_lru) job.inMemory.insert(entry->ref);
    // Nothing is put for a playlist that's gone, so its mark has nothing left to do.
    for (auto mark = m_marks.begin(); mark != m_marks.end();) {
        mark = job.live.count(mark->first) ? std::next(mark) : m_marks.erase(mark);
    }
    (void)post(std::move(job), &CachedLayouts::performSweep);
}

void CachedLayouts::performSweep(const SweepJob &job) {
    struct File {
        std::string path;
        PlaylistRef ref;
        std::uint64_t size;
        WallTime modified;
    };
    std::vector<File> files;
    std::uint64_t total = 0;

    const Result<std::vector<FolderEntry>> listed = m_host.files->list(m_directory);
    if (!listed) return;
    for (const FolderEntry &found : listed.value()) {
        const std::string &name = found.name;
        // <GUID> and one of two suffixes, or it isn't ours. The lane is serial, so no write is
        // under way, and a temp file here is a crash's.
        if (name.size() <= kGuidLength) continue;
        const std::string suffix = name.substr(kGuidLength);
        if (suffix != kFileSuffix && suffix != kTempSuffix) continue;
        const std::optional<PlaylistRef> ref = PlaylistRef::parse(name.substr(0, kGuidLength));
        if (!ref) continue;

        const std::string path = m_directory + "/" + name;
        if (suffix == kTempSuffix || job.live.count(*ref) == 0) {
            removeFile(path);
            continue;
        }
        const std::optional<FileInfo> info = fileAt(*m_host.files, path);
        if (!info) continue;
        files.push_back({path, *ref, info->size, info->modified});
        total += info->size;
    }

    if (total <= m_limits.dirCap) return;
    // By whole seconds, as disks that keep no more would have it.
    std::sort(files.begin(), files.end(), [](const File &a, const File &b) {
        return std::chrono::floor<std::chrono::seconds>(a.modified) < std::chrono::floor<std::chrono::seconds>(b.modified);
    });
    for (const File &file : files) {
        if (total <= m_limits.dirCap) break;
        if (job.inMemory.count(file.ref) > 0) continue;  // written again, from memory, at its next save
        removeFile(file.path);
        total -= file.size;
    }
}

void CachedLayouts::flush(double timeoutSeconds) {
    const MonoTime deadline = m_host.clock->awake() + std::chrono::duration_cast<MonoTime>(std::chrono::duration<double>(timeoutSeconds));
    if (!m_lane->waitIdle(std::chrono::duration_cast<Millis>(std::chrono::duration<double>(timeoutSeconds)))) {
        // Something on the lane is stuck, so nothing here may touch the same files.
        reportWriteFailure();
        return;
    }

    for (const EntryPtr &entry : m_lru) {
        if (m_host.clock->awake() >= deadline) break;
        if (!entry->unsaved()) continue;
        WriteJob job;
        job.entry = entry;
        job.layout = entry->layout;
        job.generation = entry->generation;
        performWrite(job);
    }
    reportWriteFailure();
}

bool CachedLayouts::hasFile(const PlaylistRef &ref) const { return (bool)m_host.files->stat(pathFor(ref)); }

std::size_t CachedLayouts::layoutBytes(Files &files, const std::string &directory) {
    std::size_t total = 0;
    const Result<std::vector<FolderEntry>> listed = files.list(directory);
    if (!listed) return 0;
    for (const FolderEntry &found : listed.value()) {
        const std::string &name = found.name;
        if (name.size() != kGuidLength + sizeof(kFileSuffix) - 1 || name.substr(kGuidLength) != kFileSuffix) continue;
        if (!PlaylistRef::parse(name.substr(0, kGuidLength))) continue;
        if (const std::optional<FileInfo> info = fileAt(files, directory + "/" + name)) total += (std::size_t)info->size;
    }
    return total;
}

bool CachedLayouts::writeBuilt(const PlaylistRef &ref, GroupLayoutPtr full, std::size_t directoryBudget) {
    reportWriteFailure();
    if (!full || !full->isFull() || find(ref)) return false;
    BuiltJob job;
    job.ref = ref;
    job.layout = std::move(full);
    job.directoryBudget = directoryBudget;
    return post(std::move(job), &CachedLayouts::performBuiltWrite);
}

// On the lane, so no other write of the store's is under way, and what it finds in the folder is what's there.
void CachedLayouts::performBuiltWrite(const BuiltJob &job) {
    if (m_watch.beforeWrite) m_watch.beforeWrite();
    BuiltWrite outcome = BuiltWrite::Written;
    std::optional<std::string> text;
    if (hasFile(job.ref)) {
        // A panel's save got here first, or another launch's file: either is at least as new.
        outcome = BuiltWrite::HadFile;
    } else {
        text = layoutfile::encode(*job.layout);
        if (!text || text->size() > m_limits.syncDecodeCap || text->size() > m_limits.fileCap) {
            outcome = BuiltWrite::TooBig;
        } else if (builtBudgetReached(layoutBytes(*m_host.files, m_directory), job.directoryBudget)) {
            outcome = BuiltWrite::OverBudget;
        } else {
            // Dated before the rename names it: a lookup on main that found it undated would take it for a panel's.
            std::optional<std::string> refusal = writeFile(job.ref, *text, kBuiltDate);
            if (m_watch.afterBuiltRename) m_watch.afterBuiltRename(pathFor(job.ref));
            if (refusal) {
                outcome = BuiltWrite::Failed;
                refused(std::move(*refusal));
            } else {
                m_fileWrites.fetch_add(1, std::memory_order_relaxed);
                m_builtWrites.fetch_add(1, std::memory_order_relaxed);
            }
        }
    }
    if (outcome != BuiltWrite::Written) m_builtRefused.fetch_add(1, std::memory_order_relaxed);
    if (m_watch.builtEnds) m_watch.builtEnds(text ? text->size() : 0, outcome);
}

CachedLayouts::Counts CachedLayouts::counts() const {
    Counts counts;
    counts.fileReads = m_fileReads.load(std::memory_order_relaxed);
    counts.fileWrites = m_fileWrites.load(std::memory_order_relaxed);
    counts.filesRemoved = m_filesRemoved.load(std::memory_order_relaxed);
    counts.builtWrites = m_builtWrites.load(std::memory_order_relaxed);
    counts.builtRefused = m_builtRefused.load(std::memory_order_relaxed);
    return counts;
}

JL_COMPONENT_END
