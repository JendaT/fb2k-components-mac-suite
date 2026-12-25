//
//  LoopDeck.h
//  foo_wave_seekbar_mac
//
//  The desk between the seekbars (main thread) and the "Beat loop" DSP
//  (playback thread): requests one way, the DSP's status the other, under one
//  lock that is held only to copy them. The caller gives the time, from a
//  clock that also runs while the computer sleeps. No SDK, no clock.
//

#pragma once

#include "common/DateTime.h"
#include "wave_seekbar/LoopEngine.h"

#include <cmath>
#include <cstdint>
#include <mutex>
#include <optional>
#include <utility>
#include <vector>

JL_COMPONENT_BEGIN(wave_seekbar)

struct LoopStatus {
    uint64_t epoch = 0;         // the DSP's seek: unique to it and to each seek, never 0 (0: no DSP yet)
    bool synced = false;        // it knows the track time of what it plays
    double startTime = 0.0;     // when synced: the track time of the first frame after the seek
    bool pristine = true;       // nothing changed since the seek
    bool live = true;           // passing the audio through
    bool looping = false;
    unsigned rate = 0;
    double loopStart = 0.0, loopEnd = 0.0;
    double bufferedFrom = 0.0, bufferedTo = 0.0;   // the track audio it holds
    double outSeconds = 0.0;    // output since the seek
    double ahead = 0.0;         // decoded audio waiting, seconds (0 while waiting for a pre-roll's start)
    double blockSeconds = 0.0;  // how much audio foobar2000 hands the DSP at a time (recent average)
    double lastTakenMs = 0.0;   // how long the last request waited for the DSP to take it
    uint64_t lastTakenId = 0;
    uint64_t boundArmId = 0;    // the arm the last seek took
    uint64_t lastActionId = 0;
    uint64_t rejectedId = 0;
    // The last pre-roll (a seek of ours starting early): from the seek to its
    // first frame out, the decoder's seek and the audio before the target
    // decoded (0: none yet)
    double prerollMs = 0.0;
    std::vector<LoopSegment> timeline;
};

// An arm not taken by a seek within this long is dropped
constexpr double kArmTimeout = 2.0;
// The view sends its low latency, reserve and cap at every position check;
// what is older than this lapses, so a seekbar that went away or stopped
// its checks leaves nothing behind
constexpr double kFreshSeconds = 1.0;

inline double secondsBetween(MonoTime from, MonoTime to) { return std::chrono::duration<double>(to - from).count(); }

class LoopDeck {
public:
    // What the DSP takes between two blocks
    struct Requests {
        std::vector<LoopAction> actions;
        MonoTime lastQueuedAt{};                    // the last action's
        bool haveSync = false;                      // a new measurement since the last time
        uint64_t syncEpoch = 0;
        double syncT0 = 0.0;
        double reserve = 0.0, aheadCap = INFINITY;  // lapsed: neither
        bool responsive = false;
    };

    // From the seekbars. See fb2k/BeatLoop.h, which passes these on.
    uint64_t armSeek(double target, const LoopAction *then, double playFrom, MonoTime now) {
        std::lock_guard<std::mutex> guard(_lock);
        _arm = LoopArm();
        _arm.id = _armId = ++_nextId;
        _arm.target = target;
        _arm.playFrom = playFrom;
        if (then) {
            _arm.then = *then;
            _arm.then->id = ++_nextId;
        }
        _armedAt = now;
        return _armId;
    }
    uint64_t act(LoopAction action, MonoTime now) {
        std::lock_guard<std::mutex> guard(_lock);
        action.id = ++_nextId;
        _actions.push_back(action);
        _lastQueuedAt = now;
        return action.id;
    }
    void sync(uint64_t epoch, double t0) {
        std::lock_guard<std::mutex> guard(_lock);
        _syncSerial++;
        _syncEpoch = epoch;
        _syncT0 = t0;
    }
    // Returns whether any seekbar's is on now
    bool setLowLatency(const void *owner, bool on, MonoTime now) {
        std::lock_guard<std::mutex> guard(_lock);
        std::erase_if(_lowLatency, [&](const auto &entry) { return entry.first == owner; });
        if (on) _lowLatency.emplace_back(owner, now);
        return lowLatencyOnLocked(now);
    }
    bool lowLatencyOn(MonoTime now) {
        std::lock_guard<std::mutex> guard(_lock);
        return lowLatencyOnLocked(now);
    }
    void setReserve(const void *owner, double seconds, double aheadCap, MonoTime now) {
        std::lock_guard<std::mutex> guard(_lock);
        _reserve = seconds;     // the engine bounds both
        _aheadCap = aheadCap;
        _reserveAt = now;
        _reserveOwner = owner;
    }
    void clearReserve(const void *owner, MonoTime now) {
        std::lock_guard<std::mutex> guard(_lock);
        if (_reserveOwner != owner) return;
        _reserve = 0.0;
        _aheadCap = INFINITY;
        _reserveAt = now;
        _reserveOwner = nullptr;
    }
    LoopStatus status() const {
        std::lock_guard<std::mutex> guard(_lock);
        return _status;
    }

    // From the DSP. A seek: a fresh arm is this seek, a stale one is dropped,
    // and so are the actions, which were for the audio before it.
    std::optional<LoopArm> takeArm(MonoTime now) {
        std::lock_guard<std::mutex> guard(_lock);
        std::optional<LoopArm> taken;
        if (_armId != 0 && secondsBetween(_armedAt, now) <= kArmTimeout) taken = _arm;
        _armId = 0;
        _actions.clear();
        return taken;
    }
    // `syncSerial`: the last measurement this DSP took, kept by it
    Requests take(uint64_t &syncSerial, MonoTime now) {
        std::lock_guard<std::mutex> guard(_lock);
        Requests r;
        r.actions.swap(_actions);
        r.lastQueuedAt = _lastQueuedAt;
        if (_syncSerial != syncSerial) {
            syncSerial = _syncSerial;
            r.haveSync = true;
            r.syncEpoch = _syncEpoch;
            r.syncT0 = _syncT0;
        }
        if (secondsBetween(_reserveAt, now) <= kFreshSeconds) {
            r.reserve = _reserve;
            r.aheadCap = _aheadCap;
        }
        r.responsive = lowLatencyOnLocked(now);
        return r;
    }
    // `write` changes the status under the lock; the timeline stays unless it is replaced
    template <class Write> void publish(Write write) {
        std::lock_guard<std::mutex> guard(_lock);
        write(_status);
    }

private:
    // The lapsed go
    bool lowLatencyOnLocked(MonoTime now) {
        std::erase_if(_lowLatency, [&](const auto &entry) { return secondsBetween(entry.second, now) > kFreshSeconds; });
        return !_lowLatency.empty();
    }

    mutable std::mutex _lock;
    uint64_t _nextId = 0;
    uint64_t _armId = 0;        // the seek coming; 0: none
    LoopArm _arm;
    MonoTime _armedAt{};
    std::vector<LoopAction> _actions;
    MonoTime _lastQueuedAt{};
    uint64_t _syncSerial = 0;
    uint64_t _syncEpoch = 0;
    double _syncT0 = 0.0;
    // The reserve and the cap as a view last sent them, when, and which view
    double _reserve = 0.0;
    double _aheadCap = INFINITY;
    MonoTime _reserveAt{};
    const void *_reserveOwner = nullptr;
    // The seekbars whose low latency is on, each with when it last said so
    std::vector<std::pair<const void *, MonoTime>> _lowLatency;
    LoopStatus _status;
};

// What the mixer does to foobar2000's output buffer (see applyMixerBuffer in
// fb2k/BeatLoop.h). Nothing: it stays, and so does what is stored.
struct MixerBuffer {
    std::optional<int64_t> save;        // to store as the user's own first; 0: nothing kept any more
    std::optional<double> seconds;      // the buffer to set
    int64_t ownMs = 0;                  // the user's own, for the console
};
inline MixerBuffer mixerBuffer(bool mixerOn, int mixerMs, double current, int64_t saved) {
    const auto same = [&](double seconds) { return std::fabs(current - seconds) < 0.0005; };
    MixerBuffer out;
    if (mixerOn && mixerMs > 0) {
        const double want = mixerMs / 1000.0;
        if (same(want)) return out;
        out.ownMs = saved > 0 ? saved : std::llround(current * 1000.0);
        if (saved <= 0) out.save = out.ownMs;
        out.seconds = want;
    } else if (saved > 0) {
        out.save = 0;
        out.ownMs = saved;
        const double own = static_cast<double>(saved) / 1000.0;
        if (!same(own)) out.seconds = own;
    }
    return out;
}

JL_COMPONENT_END
