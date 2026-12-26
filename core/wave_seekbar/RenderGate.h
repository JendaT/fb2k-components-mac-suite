//
//  RenderGate.h
//  foo_wave_seekbar_mac
//
//  When a GPU design's frames may be drawn: not while earlier ones are still
//  on their way, and no more once the design is given up over errors. One is
//  shared by the view, the thread that encodes and the GPU's callbacks.
//

#pragma once

#include "common/Base.h"

#include <atomic>
#include <cstdint>
#include <functional>
#include <mutex>
#include <optional>

JL_COMPONENT_BEGIN(wave_seekbar)

// When to give a design up over GPU errors. After an error the renderer starts
// again from zero; three starts that end so, without a good while between them,
// are enough. Any thread.
class ErrorLimit {
public:
    // The start a frame belongs to: remember it with the frame, and reset the
    // renderer when it is another than the last frame's.
    std::uint64_t start() const;
    void succeeded(std::uint64_t start);
    // True to give up. `certain`: the same frame would fail again.
    bool failed(std::uint64_t start, bool certain);
    // Another design: its errors are its own.
    void clear();

private:
    static constexpr int kMaxErrors = 3;        // one can be another app's doing
    static constexpr int kGoodFrames = 150;     // more than any design needs to build itself up, and fail again
    mutable std::mutex _mutex;
    std::uint64_t _start = 0;
    int _errors = 0, _good = 0;
};

class RenderGate {
public:
    static constexpr int kMaxUnfinishedFrames = 2;      // on the GPU at once
    static constexpr int kWarmUpFrames = 90;            // what the slowest designs need to build themselves up

    // ---------- the view's thread ----------
    // Skip this frame: one is being encoded, or too many are unfinished
    bool behind() const { return _busy.load() || _unfinished.load() >= kMaxUnfinishedFrames; }
    void queued() { _busy = true; }                     // a frame was given to the encoding thread
    // The next frame is the first of a new size, and should look as if the design had been running
    void warmUp() { _warm = true; }

    // ---------- any thread ----------
    // The view goes away
    void close() { _closed = true; }
    bool closed() const { return _closed; }
    // Whether an error of that request is the first, and still of use to the view
    bool reports(std::uint64_t generation) { return !_closed && _failedGeneration.exchange(generation) != generation; }

    // ---------- the encoding thread ----------
    struct Start {
        std::uint64_t number;       // for completed()
        bool reset;                 // what a failed frame left behind cannot be trusted: from zero
    };
    // A frame of that request; none when it draws no more
    std::optional<Start> begin(std::uint64_t generation);
    // Whether kWarmUpFrames nobody sees come first; asked once
    bool takesWarmUp() { return _warm.exchange(false); }
    bool stillGood(const Start &start) const { return _errors.start() == start.number; }
    // Draws those, so that a design doesn't begin again before the user's eyes:
    // the last picture stays up meanwhile, a few tenths of a second. `draw`
    // gives the GPU one frame of warmUpInput() and answers whether it could;
    // `wait` returns when the GPU has finished them all and completed() was
    // called. False: closed or failed, and the frame itself is not drawn either.
    bool drawWarmUp(const Start &start, const std::function<bool()> &draw, const std::function<void()> &wait) const;
    void encoded() { _busy = false; }                   // the frame given by queued() is done with, drawn or not
    void committed() { ++_unfinished; }

    // ---------- the GPU's callback ----------
    // True to give the design up
    bool completed(const Start &start, bool succeeded, bool certain);

private:
    ErrorLimit _errors;
    std::uint64_t _drawnGeneration = 0, _drawnStart = 0;    // of the last frame
    std::atomic<bool> _busy{ false }, _closed{ false }, _warm{ false };
    std::atomic<int> _unfinished{ 0 };
    std::atomic<std::uint64_t> _failedGeneration{ 0 };      // its error is reported; it draws no more
};

JL_COMPONENT_END
