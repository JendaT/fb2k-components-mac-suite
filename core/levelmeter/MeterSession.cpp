//
//  MeterSession.cpp
//  core/levelmeter
//

#include "levelmeter/MeterSession.h"
#include "levelmeter/LevelMeterConfig.h"
#include <algorithm>

JL_COMPONENT_BEGIN(levelmeter)

void MeterSession::applySettings(SettingsStore &store) {
    _engine.configure(loadEngineSettings(store));
    _restDb = loadDisplaySettings(store, true).restDb();
}

void MeterSession::newTrack(SettingsStore &store) {
    _engine.breakFullScaleRun();
    if (getConfigBool(store, kKeyResetOnTrack, kDefaultResetOnTrack)) _engine.resetLoudness();
    // Maxima, hold markers and clip lights start fresh for the new track.
    if (getConfigBool(store, kKeyResetPeaksOnTrack, kDefaultResetPeaksOnTrack)) _engine.resetPeaks();
}

bool MeterSession::tick(double now, std::span<const float> lr, double sampleRate, int channels, bool visible, bool continues) {
    const double dt = std::min(std::max(now - _last, 0.0), kMaxStep);
    _last = now;

    const std::size_t frames = lr.size() / 2;
    if (frames > 0) {
        if (!continues) _engine.breakFullScaleRun();
        _engine.process(lr.data(), frames, sampleRate, channels);
    } else if (_engine.settled(_restDb)) {
        // Everything has fallen back: nothing left to measure, and once that
        // picture is on screen, nothing to animate.
        if (_restShown) return false;
    } else {
        _engine.idle(dt);
    }
    _engine.advance(dt);

    if (!visible) return false;
    _restShown = _engine.settled(_restDb);
    return true;
}

bool MeterSession::reset(HitArea area) {
    switch (area) {
        case HitArea::Peaks: _engine.resetPeaks(); return true;
        case HitArea::Loudness: _engine.resetLoudness(); return true;
        case HitArea::None: break;
    }
    return false;
}

JL_COMPONENT_END
