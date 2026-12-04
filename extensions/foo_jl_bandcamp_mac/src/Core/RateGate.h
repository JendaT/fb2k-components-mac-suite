//
//  RateGate.h
//  The timing rules for Bandcamp's public requests after an HTTP 429 (pure: no clock, no threads, no networking).
//  The caller passes the time in seconds and guards the object with its own lock.
//
#pragma once

#include <algorithm>
#include <cctype>
#include <string>

namespace bcgate {

constexpr double kMinWait = 3;             // nothing is sent for at least this long after a 429
constexpr double kMaxWait = 60;            // the doubling stops here
constexpr double kPlaybackMaxWait = 20;    // a song being opened waits at most this long in total

// Who is asking: a song being opened (waits a little, goes first), a background request that may wait (the
// wishlist load, seller lookups of purchases) and one that is dropped while the gate is closed (preloads).
enum class Priority { Playback, Background, Drop };
enum class Verdict { Go, Wait, Refuse };

// "Retry-After" as whole seconds; 0 when absent or not a plain number (a date is not used).
inline double parseRetryAfter(const std::string& value) {
    size_t b = 0, e = value.size();
    while (b < e && std::isspace((unsigned char)value[b])) b++;
    while (e > b && std::isspace((unsigned char)value[e - 1])) e--;
    if (b == e || e - b > 6) return 0;
    double n = 0;
    for (size_t i = b; i < e; i++) {
        if (!std::isdigit((unsigned char)value[i])) return 0;
        n = n * 10 + (value[i] - '0');
    }
    return n;
}

class Gate {
public:
    // A request answered 429. `sentAt`: when it was let through. An answer to a request that went out before the
    // gate last closed is the same refusal and does not double the wait again.
    void rateLimited(double now, double retryAfter, double sentAt) {
        const bool sameRefusal = streak_ > 0 && sentAt < closedAt_;
        if (!sameRefusal) streak_++;
        double wait = std::max(retryAfter, kMinWait);
        const double cap = std::max(kMaxWait, retryAfter);
        for (int i = 1; i < streak_ && wait < cap; i++) wait *= 2;
        wait = std::min(wait, cap);
        closedAt_ = now;
        openAt_ = std::max(sameRefusal ? openAt_ : 0.0, now + wait);
    }

    // A request that got its answer: the streak is over and nothing waits any more.
    void succeeded() { streak_ = 0; openAt_ = 0; }

    // Seconds until a request may be sent (0 when open).
    double remaining(double now) const { return std::max(0.0, openAt_ - now); }
    int streak() const { return streak_; }

    // A song is being opened: until it ends, background requests and preloads wait.
    void playbackBegan() { playback_++; }
    void playbackEnded() { if (playback_ > 0) playback_--; }
    int playbackPending() const { return playback_; }

    // `waited`: seconds this request has waited already.
    Verdict verdict(Priority p, double now, double waited) const {
        const bool closed = remaining(now) > 0;
        switch (p) {
            case Priority::Playback:
                if (!closed) return Verdict::Go;
                return waited >= kPlaybackMaxWait ? Verdict::Refuse : Verdict::Wait;
            case Priority::Background:
                return (closed || playback_ > 0) ? Verdict::Wait : Verdict::Go;
            case Priority::Drop:
                // Preloads run while the first song opens: they let it go first, then follow.
                if (closed) return Verdict::Refuse;
                return playback_ > 0 ? Verdict::Wait : Verdict::Go;
        }
        return Verdict::Refuse;
    }

private:
    int streak_ = 0;
    double closedAt_ = -1;
    double openAt_ = 0;
    int playback_ = 0;
};

}  // namespace bcgate
