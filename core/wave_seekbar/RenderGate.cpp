//
//  RenderGate.cpp
//  foo_wave_seekbar_mac
//

#include "wave_seekbar/RenderGate.h"

JL_COMPONENT_BEGIN(wave_seekbar)

std::uint64_t ErrorLimit::start() const {
    std::lock_guard<std::mutex> lock(_mutex);
    return _start;
}

void ErrorLimit::succeeded(std::uint64_t start) {
    std::lock_guard<std::mutex> lock(_mutex);
    if (start == _start && ++_good >= kGoodFrames) _errors = 0;
}

bool ErrorLimit::failed(std::uint64_t start, bool certain) {
    std::lock_guard<std::mutex> lock(_mutex);
    if (start == _start) {          // the frames behind the first bad one fail with it
        ++_start;
        ++_errors;
        _good = 0;
    }
    return certain || _errors >= kMaxErrors;
}

void ErrorLimit::clear() {
    std::lock_guard<std::mutex> lock(_mutex);
    ++_start;
    _errors = _good = 0;
}

std::optional<RenderGate::Start> RenderGate::begin(std::uint64_t generation) {
    if (_closed || _failedGeneration == generation) return std::nullopt;
    if (generation != _drawnGeneration) {
        _drawnGeneration = generation;
        _errors.clear();
    }
    const std::uint64_t number = _errors.start();
    const bool reset = number != _drawnStart;
    _drawnStart = number;
    return Start{ number, reset };
}

bool RenderGate::drawWarmUp(const Start &start, const std::function<bool()> &draw, const std::function<void()> &wait) const {
    for (int i = 1; i <= kWarmUpFrames; ++i) {
        if (_closed || !draw()) return false;
        if (i % kMaxUnfinishedFrames) continue;
        wait();
        if (!stillGood(start)) return false;
    }
    return true;
}

bool RenderGate::completed(const Start &start, bool succeeded, bool certain) {
    --_unfinished;
    if (!succeeded) return _errors.failed(start.number, certain);
    _errors.succeeded(start.number);
    return false;
}

JL_COMPONENT_END
