//
//  DashDownload.h
//
//  The segments of one DASH track, fetched a few at a time and put together
//  in order in memory
//

#pragma once

#include "common/Http.h"
#include <condition_variable>
#include <mutex>

JL_COMPONENT_BEGIN(tidal)

struct DashServices {
    std::shared_ptr<HttpClient> http;
    std::shared_ptr<Executor> executor;
    std::shared_ptr<Clock> clock;
};

struct DashLimits {
    /// Total blob budget. Hi-res tracks run ~50-75 MB each, so this keeps a
    /// handful resident -- the currently playing track plus a prefetched next
    /// one, with headroom for replays.
    std::int64_t cacheBytes = std::int64_t{320} * 1024 * 1024;
    /// A track larger than this is given up.
    std::size_t trackBytes = std::size_t{1024} * 1024 * 1024;
};

/// Segments fetched at once per track. One at a time, a 53 MB hi-res track
/// took ~7s on a link that could carry it in a fraction of that: each ~700 KB
/// GET is latency-bound, not bandwidth-bound. Stays under the client's
/// connections per host so a concurrent prefetch is not starved outright.
inline constexpr std::size_t kSegmentParallelism = 4;
inline constexpr int kDashConnectionsPerHost = 6;

/// Bounded retry for a single segment: one dropped GET out of dozens used to
/// discard a 50-75 MB assembly that was nearly complete. Transient causes only
/// -- a transport error, 5xx or 429. A 4xx is a verdict, not a hiccup, so it
/// fails immediately (an expired signed URL needs a fresh resolve, not another
/// attempt).
inline constexpr int kSegmentMaxAttempts = 3;
inline constexpr Millis kSegmentBackoff[kSegmentMaxAttempts - 1] = {Millis(500), Millis(1000)};

inline constexpr Millis kSegmentIdleTimeout{30000}, kSegmentTotalTimeout{120000};

/// Any thread. Only as a shared_ptr.
class DashDownload : public std::enable_shared_from_this<DashDownload> {
public:
    /// The whole track, or null when it failed or was stopped.
    using Ended = std::function<void(SharedBytes track)>;

    /// `waits` is where retries wait. `ended` runs once, on any thread, before
    /// waitForBlob returns.
    DashDownload(DashServices services, std::shared_ptr<Lane> waits, std::size_t maxBytes, std::string trackId,
                 std::string mediaTemplate, std::int64_t segmentCount, Ended ended);

    /// Once. Returns at once.
    void start();

    /// Ends it as failed. A no-op once it has ended.
    void stop();

    /// Calls `look` with the bytes received so far, under the lock: copy what
    /// you need and return promptly, and do not keep the view. Bytes only ever
    /// grow, in order. `complete` means nothing more will arrive; `failed` means
    /// it stopped short and the bytes will never be whole.
    void withBytes(const std::function<void(ByteView bytes, bool complete, bool failed)> &look) const;

    /// Until there are more bytes than `seen`, the download has ended, or `limit`
    /// has passed.
    void waitForMore(std::size_t seen, Millis limit) const;

    /// Until it has ended. `cancelled` is polled; when it says true, null.
    SharedBytes waitForBlob(const std::function<bool()> &cancelled) const;

private:
    void begin();
    void fetchNext();
    void attempt(std::size_t index, int number);
    void arrived(std::size_t index, int number, Result<HttpResponse> result);
    void append(std::size_t index, Bytes segment);
    void end(bool succeeded, const std::function<void()> &report);
    bool hasEnded() const;

    const DashServices services_;
    const std::shared_ptr<Lane> waits_;
    const std::size_t maxBytes_;
    const std::string trackId_;
    const std::string mediaTemplate_;
    const std::int64_t segmentCount_;
    const CancelToken cancel_;

    mutable std::mutex mutex_;
    mutable std::condition_variable changed_;
    Ended ended_;
    WallTime started_{};
    std::vector<std::string> urls_;                  // set once, before the first request
    std::vector<std::optional<Bytes>> pending_;      // came before an earlier segment did
    std::size_t nextToFetch_ = 0, nextToAppend_ = 0;
    std::vector<TimerToken> timers_;
    std::shared_ptr<Bytes> bytes_ = std::make_shared<Bytes>();  // unchanged once finished_
    bool finished_ = false, failed_ = false;
    bool handedOver_ = false;                        // ended_ has run
};

JL_COMPONENT_END
