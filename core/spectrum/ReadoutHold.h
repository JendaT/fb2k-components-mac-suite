//
//  ReadoutHold.h
//
//  The level of the readout under the mouse holds still, so that it can be
//  read while the music moves: it rises at once, stays for a moment, then
//  falls at a steady rate to the live one. At another frequency it starts
//  again.
//

#pragma once

#include <algorithm>
#include <cmath>
#include "common/Base.h"

JL_COMPONENT_BEGIN(spectrum)

class ReadoutHold {
public:
    static constexpr double kHoldSeconds = 0.5;
    static constexpr double kFallDbPerSec = 12.0;

    // The level to show for the live one at `at`, 0..1 along the axis; levels
    // are 0..1 over `rangeDb`. A frequency within `tolerance` is the same one.
    // `now` in seconds.
    double show(double at, double live, double now, double tolerance, double rangeDb) {
        if (!_held || std::fabs(at - _at) > tolerance) {
            *this = {};
            _held = true;
            _at = at;
            _level = live;
            _peakTime = now;
        } else if (live >= _level) {
            _level = live;
            _peakTime = now;
        } else if (now - _peakTime > kHoldSeconds) {
            // A frame that comes late doesn't let it drop at one go.
            const double dt = std::clamp(now - _shownTime, 0.0, 0.1);
            _level = std::max(live, _level - kFallDbPerSec * dt / std::max(rangeDb, 1.0));
        }
        _live = live;
        _shownTime = now;
        return _level;
    }

    // The box only grows at one frequency, so it doesn't twitch.
    double widen(double width) { return _width = std::max(_width, width); }

    // It is still above the live level, and needs frames until it isn't.
    bool settling() const { return _held && _level > _live; }

private:
    bool _held = false;
    double _at = 0, _level = 0, _live = 0, _width = 0;
    double _peakTime = 0;                         // when the level last rose
    double _shownTime = 0;
};

JL_COMPONENT_END
