//
//  GroupCacheStore.h
//  foo_simplaylist_mac
//
//  The store of cached layouts, core/simplaylist/CachedLayouts.h, over the Mac's files and queues and with the probe's
//  marks: see there for its rules.
//
//  The API is main thread only, but for layoutBytes. Tested by Tests/GroupCacheStoreTests.mm with a temporary directory.
//

#pragma once

#include "ShutdownGate.h"
#include "simplaylist/CachedLayouts.h"
#include "CoreNames.h"

#include <ctime>

namespace simplaylist {

constexpr time_t kBuiltFileTime = CachedLayouts::kBuiltFileTime;

class JL_HIDDEN GroupCacheStore {
public:
    using Limits = CachedLayouts::Limits;
    using Freshness = LayoutFreshness;
    using Hit = LayoutHit;
    using BuiltWrite = CachedLayouts::BuiltWrite;
    using Counts = CachedLayouts::Counts;

    GroupCacheStore(std::string directory, Limits limits, ShutdownGate &gate, std::function<void(const std::string &)> log);

    std::optional<Hit> lookup(const PlaylistRef &ref, const std::string &specKey, size_t itemCount, uint64_t epoch) {
        return m_layouts.lookup(ref, specKey, itemCount, epoch);
    }
    std::optional<double> staleAverageGroupSize(const PlaylistRef &ref) { return m_layouts.staleAverageGroupSize(ref); }
    void put(const PlaylistRef &ref, GroupLayoutPtr full, uint64_t validatedEpoch, uint64_t readMarks) {
        m_layouts.put(ref, std::move(full), validatedEpoch, readMarks);
    }
    void markDirty(const PlaylistRef &ref) { m_layouts.markDirty(ref); }
    uint64_t markSequence() const { return m_layouts.markSequence(); }
    bool markedSince(const PlaylistRef &ref, uint64_t sequence) const { return m_layouts.markedSince(ref, sequence); }
    void saveIfNeeded(const PlaylistRef &ref) { m_layouts.saveIfNeeded(ref); }
    void sweep(const std::vector<PlaylistRef> &live) { m_layouts.sweep(live); }
    void flush(double timeoutSeconds) { m_layouts.flush(timeoutSeconds); }

    bool holds(const PlaylistRef &ref) const { return m_layouts.holds(ref); }
    bool hasFile(const PlaylistRef &ref) const { return m_layouts.hasFile(ref); }
    static size_t layoutBytes(const std::string &directory);
    const std::string &directory() const { return m_layouts.directory(); }
    bool diskRefused() const { return m_layouts.diskRefused(); }
    static bool builtBudgetReached(size_t folderBytes, size_t directoryBudget) {
        return CachedLayouts::builtBudgetReached(folderBytes, directoryBudget);
    }
    bool writeBuilt(const PlaylistRef &ref, GroupLayoutPtr full, size_t directoryBudget) {
        return m_layouts.writeBuilt(ref, std::move(full), directoryBudget);
    }

    Counts counts() const { return m_layouts.counts(); }
    size_t entryCount() const { return m_layouts.entryCount(); }
    void waitForQueueForTesting() { m_layouts.waitForLane(); }
    void setBeforeWriteForTesting(std::function<void()> hook) { m_beforeWrite = std::move(hook); }
    // On the queue, as the write that names a built file returns, with its path.
    void setAfterBuiltRenameForTesting(std::function<void(const std::string &)> hook) { m_afterBuiltRename = std::move(hook); }

private:
    CachedLayouts::Watch watch();

    std::function<void()> m_beforeWrite;
    std::function<void(const std::string &)> m_afterBuiltRename;
    CachedLayouts m_layouts;  // last: it waits for its writes, which call the two above
};

}  // namespace simplaylist
