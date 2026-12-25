//
//  DashCache.h
//
//  Coalescing in-memory cache of assembled DASH blobs, keyed by track ID
//  AND resolved quality.
//  Background prefetch fills it ahead of playback; the input decoder reads
//  from it instead of downloading segments inline, so a track prefetched while
//  its predecessor plays opens instantly instead of stalling for the ~3-4s,
//  50+ MB segment download.
//

#pragma once

#include "tidal/DashDownload.h"
#include "tidal/Models.h"
#include <map>

JL_COMPONENT_BEGIN(tidal)

/// Which blob, and where its segments are.
///
/// The quality is the RESOLVED one. A playlist entry can pin a tier ("?q=" in
/// the URL) while the preference asks for another, and the two resolve to
/// different segment templates and different audio. Keying on the track alone
/// let whichever assembly ran first -- usually the prefetcher's, at the global
/// preference -- serve the other one's bytes. The stream cache one layer up
/// already keys this way.
struct DashTrack {
    std::string id;
    Quality quality = Quality::Low;
    std::string mediaTemplate = {};
    std::int64_t segmentCount = 0;
};
DashTrack dashTrack(std::string trackId, const PlaybackInfo &info);

/// A read handle on an assembly that is still downloading. Holding one keeps
/// the download alive; close it, or let it go, when done. A reader can consume
/// bytes as they arrive instead of waiting for the whole track.
class DashStream {
public:
    DashStream(std::shared_ptr<const DashDownload> download, Task giveBack)
        : download_(std::move(download)), giveBack_(std::move(giveBack)) {}
    DashStream(const DashStream &) = delete;
    DashStream &operator=(const DashStream &) = delete;
    ~DashStream() { close(); }

    /// As the download's.
    void withBytes(const std::function<void(ByteView bytes, bool complete, bool failed)> &look) const { download_->withBytes(look); }
    void waitForMore(std::size_t seen, Millis limit) const { download_->waitForMore(seen, limit); }
    SharedBytes waitForBlob(const std::function<bool()> &cancelled) const { return download_->waitForBlob(cancelled); }

    /// Gives back this handle's interest in the download. Idempotent. What has
    /// arrived stays readable.
    void close();

private:
    const std::shared_ptr<const DashDownload> download_;
    std::mutex mutex_;
    Task giveBack_;
};

/// Any thread.
class DashCache {
public:
    explicit DashCache(DashServices services, DashLimits limits = {});
    DashCache(const DashCache &) = delete;
    DashCache &operator=(const DashCache &) = delete;
    ~DashCache() { shutdown(); }

    /// Returns at once: the assembled blob, or null on a miss.
    SharedBytes cached(const std::string &trackId, Quality quality);

    /// Start assembling this track's blob in the background if it is not
    /// already cached or in flight. Best-effort; returns immediately.
    void prefetch(const DashTrack &track);

    /// Return the assembled blob, blocking until it is ready. A cache hit
    /// returns instantly; an in-flight prefetch is awaited (no duplicate
    /// download); otherwise assembly starts now. `cancelled` is polled while
    /// waiting -- when it returns true the wait is abandoned and this returns
    /// null (the shared assembly keeps running for other waiters/prefetch).
    /// Null on assembly failure.
    SharedBytes blob(const DashTrack &track, const std::function<bool()> &cancelled);

    /// Open a progressive read handle, starting the download if nothing is
    /// fetching this track yet. Null when the whole blob is already cached
    /// (use blob(), which returns it instantly).
    std::shared_ptr<DashStream> open(const DashTrack &track);

    /// Cancel every in-flight assembly that only a prefetch wants, except the
    /// given track's. For a decoder that missed the cache: playback went somewhere
    /// the prefetcher did not predict, so its downloads are for a track that no
    /// longer comes next, and they compete with this open for bandwidth.
    void abandonPrefetchesExcept(const std::string &trackId, Quality quality);

    /// Drop all cached blobs, stop in-flight assembly and start none any more
    /// (called on component quit before foobar2000's services tear down).
    void shutdown();

private:
    struct State;
    const std::shared_ptr<State> state_;
};

JL_COMPONENT_END
