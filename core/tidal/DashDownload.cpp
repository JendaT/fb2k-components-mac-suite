//
//  DashDownload.cpp
//

#include "tidal/DashDownload.h"

#include "common/Numbers.h"
#include "common/Path.h"
#include "tidal/DashCachePolicy.h"
#include "tidal/TidalLog.h"
#include <algorithm>
#include <new>

JL_COMPONENT_BEGIN(tidal)

namespace {

constexpr Millis kCancelPoll{100};
constexpr std::size_t kMegabyte = 1024 * 1024;

bool isTransient(int status) { return status == 429 || (status >= 500 && status < 600); }

std::string reasonOf(const Error &error) {
    const std::string_view reason = failureReason(error);
    return std::string(reason.empty() ? std::string_view(error.message) : reason);
}

}

DashDownload::DashDownload(DashServices services, std::shared_ptr<Lane> waits, std::size_t maxBytes, std::string trackId,
                           std::string mediaTemplate, std::int64_t segmentCount, Ended ended)
    : services_(std::move(services)), waits_(std::move(waits)), maxBytes_(maxBytes), trackId_(std::move(trackId)),
      mediaTemplate_(std::move(mediaTemplate)), segmentCount_(segmentCount), ended_(std::move(ended)) {}

void DashDownload::start() {
    services_.executor->post(Priority::UserInitiated, [self = shared_from_this()] { self->begin(); });
}

void DashDownload::stop() { end(false, nullptr); }

bool DashDownload::hasEnded() const {
    const std::lock_guard lock(mutex_);
    return finished_;
}

void DashDownload::begin() {
    if (hasEnded()) return;
    std::vector<std::string> urls = dashSegmentUrls(mediaTemplate_, segmentCount_);
    if (urls.empty()) return end(false, nullptr);
    const std::size_t count = urls.size();
    {
        const std::lock_guard lock(mutex_);
        started_ = services_.clock->wall();
        urls_ = std::move(urls);
        pending_.resize(count);
        // ~1 MB per segment, so the buffer does not repeatedly reallocate on
        // its way to a 50-75 MB hi-res blob. Clamped, so a hostile
        // server-declared segment count cannot demand gigabytes of address
        // space before a single byte arrives.
        try {
            bytes_->reserve(std::min<std::size_t>(count, 512) * kMegabyte);
        } catch (const std::bad_alloc &) {
            // The track may still fit: it is often smaller, and grows bit by bit.
        }
    }
    for (std::size_t i = 0; i < std::min(kSegmentParallelism, count); ++i) fetchNext();
}

void DashDownload::fetchNext() {
    std::size_t index = 0;
    {
        const std::lock_guard lock(mutex_);
        if (nextToFetch_ >= urls_.size()) return;
        index = nextToFetch_++;
    }
    attempt(index, 0);
}

void DashDownload::attempt(std::size_t index, int number) {
    if (hasEnded()) return;
    HttpRequest request;
    request.url = urls_[index];
    request.idleTimeout = kSegmentIdleTimeout;
    request.totalTimeout = kSegmentTotalTimeout;
    services_.http->send(std::move(request), cancel_, [self = shared_from_this(), index, number](Result<HttpResponse> result) {
        self->arrived(index, number, std::move(result));
    });
}

void DashDownload::arrived(std::size_t index, int number, Result<HttpResponse> result) {
    if (hasEnded()) return;  // cancelled on the wire, or too late to matter
    const int status = result ? result.value().status : 0;
    if (status >= 200 && status < 300) return append(index, std::move(result.value().body));

    const auto failSegment = [&] {
        end(false, [&] {
            logError(("DASH segment " + std::to_string(index + 1) + " of " + std::to_string(urls_.size()) + " failed for " +
                      trackId_).c_str());
        });
    };
    if (result && status == 0) return failSegment();  // no HTTP answer, so nothing to say about it

    if ((result && !isTransient(status)) || number + 1 == kSegmentMaxAttempts) {
        logError(("DASH GET " + std::string(path::fileName(urls_[index], path::Style::Posix)) + " → " +
                  (result ? "HTTP " + std::to_string(status) : reasonOf(result.error())) + " (after " +
                  std::to_string(number + 1) + " attempt" + (number == 0 ? "" : "s") + ")").c_str());
        return failSegment();
    }

    TimerToken timer = waits_->after(kSegmentBackoff[number],
                                     [self = shared_from_this(), index, number] { self->attempt(index, number + 1); });
    const std::lock_guard lock(mutex_);
    // Kept even if it ended meanwhile: the timer then finds nothing to do.
    timers_.push_back(std::move(timer));
}

void DashDownload::append(std::size_t index, Bytes segment) {
    std::size_t size = 0;
    bool isWhole = false;
    WallTime started{};
    {
        const std::lock_guard lock(mutex_);
        if (finished_) return;
        pending_[index] = std::move(segment);
        // Appended as soon as every earlier one is in, so at most a few are
        // held aside -- never a second copy of the whole track.
        for (; nextToAppend_ < pending_.size() && pending_[nextToAppend_]; ++nextToAppend_) {
            bytes_->insert(bytes_->end(), pending_[nextToAppend_]->begin(), pending_[nextToAppend_]->end());
            pending_[nextToAppend_].reset();
        }
        size = bytes_->size();
        isWhole = nextToAppend_ == pending_.size();
        started = started_;
    }
    changed_.notify_all();

    if (size > maxBytes_) {
        return end(false, [&] {
            logError(("DASH assembly for " + trackId_ + " exceeded " + std::to_string(maxBytes_ / kMegabyte) + " MB, aborting").c_str());
        });
    }
    if (!isWhole) return fetchNext();
    end(size > 0, [&] {
        // Whether a prefetch finished before its track was needed is the first
        // question for any gap between tracks.
        const double seconds = std::chrono::duration<double>(services_.clock->wall() - started).count();
        logDebug("DASH assembled " + trackId_ + ": " + std::to_string(urls_.size()) + " segments, " +
                 num::fixed(static_cast<double>(size) / kMegabyte, 1) + " MB in " + num::fixed(seconds, 1) + "s");
    });
}

/// The first call decides, and only its report is written.
void DashDownload::end(bool succeeded, const std::function<void()> &report) {
    std::vector<TimerToken> timers;
    std::vector<std::optional<Bytes>> pending;
    Ended ended;
    {
        const std::lock_guard lock(mutex_);
        if (finished_) return;
        finished_ = true;
        failed_ = !succeeded;
        timers.swap(timers_);
        pending.swap(pending_);
        ended.swap(ended_);
    }
    changed_.notify_all();
    if (!succeeded) cancel_.cancel();  // one failed segment dooms the track, so the others stop
    if (report) report();
    ended(succeeded ? SharedBytes(bytes_) : nullptr);
    {
        const std::lock_guard lock(mutex_);
        handedOver_ = true;
    }
    changed_.notify_all();
}

void DashDownload::withBytes(const std::function<void(ByteView, bool, bool)> &look) const {
    const std::lock_guard lock(mutex_);
    look(*bytes_, finished_ && !failed_, failed_);
}

void DashDownload::waitForMore(std::size_t seen, Millis limit) const {
    std::unique_lock lock(mutex_);
    changed_.wait_for(lock, limit, [&] { return finished_ || bytes_->size() > seen; });
}

SharedBytes DashDownload::waitForBlob(const std::function<bool()> &cancelled) const {
    std::unique_lock lock(mutex_);
    while (!changed_.wait_for(lock, kCancelPoll, [this] { return handedOver_; })) {
        lock.unlock();
        if (cancelled && cancelled()) return nullptr;
        lock.lock();
    }
    return failed_ ? nullptr : SharedBytes(bytes_);
}

JL_COMPONENT_END
