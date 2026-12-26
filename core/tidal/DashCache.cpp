//
//  DashCache.cpp
//

#include "tidal/DashCache.h"

#include "tidal/DashCachePolicy.h"
#include "tidal/TidalLog.h"
#include <algorithm>

JL_COMPONENT_BEGIN(tidal)

namespace {

// Blobs, LRU order and in-flight assemblies are all keyed by this. Track IDs
// are digits-only (validated in parseUrl), so "|" cannot occur in one.
std::string blobKey(const std::string &trackId, Quality quality) {
    return trackId + "|" + std::string(qualityName(quality));
}

// One in-flight assembly.
//
// `waiters` and `prefetchWanted` say whether anyone still cares. Skipping
// through a hi-res playlist used to leave one full 50-75 MB download running
// per skipped track, all competing for the same connections the track that
// actually landed needs.
struct Assembly {
    std::shared_ptr<DashDownload> download;
    int waiters = 0;
    bool prefetchWanted = false;
    bool abandoned = false;
};

}

DashTrack dashTrack(std::string trackId, const PlaybackInfo &info) {
    return {std::move(trackId), info.quality, info.dashMediaTemplate.value_or(""), info.dashSegmentCount};
}

void DashStream::close() {
    Task giveBack;
    {
        const std::lock_guard lock(mutex_);
        giveBack.swap(giveBack_);
    }
    if (giveBack) giveBack();
}

/// Downloads are never called into with the lock held: they answer by calling
/// back here. Starting one only queues it.
struct DashCache::State : std::enable_shared_from_this<State> {
    State(DashServices s, DashLimits l)
        : services(std::move(s)), limits(l),
          waits(services.executor->makeLane("com.foobar2000.tidal.dashcache.waits", Priority::UserInitiated)) {}

    const DashServices services;
    const DashLimits limits;
    const std::shared_ptr<Lane> waits;

    std::mutex mutex;
    std::map<std::string, SharedBytes> blobs;
    std::vector<std::string> order;  // LRU, oldest first
    std::map<std::string, std::shared_ptr<Assembly>> assemblies;
    bool stopped = false;

    // With the lock held:

    void touch(const std::string &key) {
        std::erase(order, key);
        order.push_back(key);
    }

    SharedBytes find(const std::string &key) {
        const auto found = blobs.find(key);
        if (found == blobs.end()) return nullptr;
        touch(key);
        return found->second;
    }

    /// The assembly to join, started if need be. Null after shutdown.
    std::shared_ptr<Assembly> ensure(const std::string &key, const DashTrack &track) {
        const auto existing = assemblies.find(key);
        // An abandoned one is winding down and ends without a blob; attaching to
        // it would fail a track the user has just come back to. Start afresh --
        // its end only removes the entry if it is still its own.
        if (existing != assemblies.end() && !existing->second->abandoned) return existing->second;
        if (stopped) return nullptr;

        const auto assembly = std::make_shared<Assembly>();
        assembly->download = std::make_shared<DashDownload>(
            services, waits, limits.trackBytes, track.id, track.mediaTemplate, track.segmentCount,
            [self = shared_from_this(), key, weak = std::weak_ptr(assembly)](SharedBytes blob) { self->ended(key, weak.lock(), std::move(blob)); });
        assemblies[key] = assembly;
        assembly->download->start();
        return assembly;
    }

    /// What has to go. The caller lets it go without the lock.
    std::vector<SharedBytes> evict() {
        std::vector<CachedBlob> held;
        for (const std::string &key : order) held.push_back({key, static_cast<std::int64_t>(blobs[key]->size())});
        std::vector<SharedBytes> gone;
        for (const std::string &key : evictionKeys(held, limits.cacheBytes)) {
            gone.push_back(std::move(blobs[key]));
            blobs.erase(key);
            std::erase(order, key);
        }
        return gone;
    }

    // Without it:

    void ended(const std::string &key, const std::shared_ptr<Assembly> &assembly, SharedBytes blob) {
        std::vector<SharedBytes> evicted;
        {
            const std::lock_guard lock(mutex);
            // A late assembly must not repopulate the cache after shutdown has
            // cleared it.
            if (!stopped && blob) {
                blobs[key].swap(blob);
                touch(key);
                evicted = evict();
            }
            const auto own = assemblies.find(key);
            if (own != assemblies.end() && own->second == assembly) assemblies.erase(own);
        }
        if (!evicted.empty()) logDebug("DASH cache evicted " + std::to_string(evicted.size()) + " blob(s)");
    }

    /// A waiter's slot, given back exactly once. When nothing wants the blob
    /// any more the assembly stops instead of downloading to completion.
    void giveBack(const std::shared_ptr<Assembly> &assembly) {
        {
            const std::lock_guard lock(mutex);
            if (--assembly->waiters > 0 || assembly->prefetchWanted) return;
            assembly->abandoned = true;
        }
        assembly->download->stop();
    }
};

DashCache::DashCache(DashServices services, DashLimits limits)
    : state_(std::make_shared<State>(std::move(services), limits)) {}

SharedBytes DashCache::cached(const std::string &trackId, Quality quality) {
    if (trackId.empty()) return nullptr;
    const std::lock_guard lock(state_->mutex);
    return state_->find(blobKey(trackId, quality));
}

void DashCache::prefetch(const DashTrack &track) {
    if (track.id.empty() || track.segmentCount <= 0) return;
    const std::string key = blobKey(track.id, track.quality);
    const std::lock_guard lock(state_->mutex);
    if (state_->stopped || state_->blobs.contains(key)) return;
    // A prefetch is a standing interest: it keeps the assembly alive even
    // when no decoder is waiting on it yet.
    state_->ensure(key, track)->prefetchWanted = true;
}

SharedBytes DashCache::blob(const DashTrack &track, const std::function<bool()> &cancelled) {
    if (track.id.empty() || track.segmentCount <= 0) return nullptr;
    const std::string key = blobKey(track.id, track.quality);
    std::shared_ptr<Assembly> assembly;
    {
        const std::lock_guard lock(state_->mutex);
        if (SharedBytes found = state_->find(key)) return found;
        assembly = state_->ensure(key, track);
        if (!assembly) return nullptr;
        ++assembly->waiters;
    }
    SharedBytes result = assembly->download->waitForBlob(cancelled);
    state_->giveBack(assembly);
    return result;
}

std::shared_ptr<DashStream> DashCache::open(const DashTrack &track) {
    if (track.id.empty() || track.segmentCount <= 0) return nullptr;
    const std::string key = blobKey(track.id, track.quality);
    std::shared_ptr<Assembly> assembly;
    {
        const std::lock_guard lock(state_->mutex);
        if (state_->blobs.contains(key)) return nullptr;  // whole blob already here: use it
        assembly = state_->ensure(key, track);
        if (!assembly) return nullptr;
        ++assembly->waiters;
    }
    return std::make_shared<DashStream>(assembly->download, [state = state_, assembly] { state->giveBack(assembly); });
}

void DashCache::abandonPrefetchesExcept(const std::string &trackId, Quality quality) {
    const std::string keep = blobKey(trackId, quality);
    std::vector<std::shared_ptr<DashDownload>> dropped;
    {
        const std::lock_guard lock(state_->mutex);
        // Someone is already fetching this track: a second open of it (the
        // waveform seekbar decodes the playing track too) is not a jump, and
        // the prefetch that started for what follows must survive it.
        const auto own = state_->assemblies.find(keep);
        if (own != state_->assemblies.end() && !own->second->abandoned) return;
        for (const auto &[key, assembly] : state_->assemblies) {
            // A decoder is waiting on it: that is a play, not a guess.
            if (key == keep || assembly->waiters > 0 || assembly->abandoned) continue;
            assembly->prefetchWanted = false;
            assembly->abandoned = true;
            dropped.push_back(assembly->download);
        }
    }
    for (const auto &download : dropped) download->stop();
    if (!dropped.empty()) {
        logDebug("Cancelled " + std::to_string(dropped.size()) + " stale prefetch(es) for a cold track open");
    }
}

void DashCache::shutdown() {
    std::map<std::string, SharedBytes> blobs;
    std::vector<std::shared_ptr<DashDownload>> running;
    {
        const std::lock_guard lock(state_->mutex);
        state_->stopped = true;
        blobs.swap(state_->blobs);
        state_->order.clear();
        for (const auto &[key, assembly] : state_->assemblies) running.push_back(assembly->download);
    }
    for (const auto &download : running) download->stop();
}

JL_COMPONENT_END
