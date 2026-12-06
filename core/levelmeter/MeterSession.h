//
//  MeterSession.h
//  core/levelmeter
//
//  One panel's measurement from tick to tick: feeds the engine, lets it fall
//  while there is no sound, and says when there is something new to draw.
//  Knows no clock: seconds come from outside, from any start.
//

#pragma once

#include "common/Settings.h"
#include "levelmeter/MeterDisplay.h"
#include "levelmeter/MeterEngine.h"
#include <span>

JL_COMPONENT_BEGIN(levelmeter)

class MeterSession {
public:
    // Longest time one tick lets the display fall, after a stall.
    static constexpr double kMaxStep = 0.25;

    void applySettings(SettingsStore &store);
    void newTrack(SettingsStore &store);

    // The display timer starts, or starts again.
    void start(double now) { _last = now; }

    // The sound since the last tick as interleaved L/R frames, empty if there
    // is none; `channels` is the source's count. `visible`: a drawing would be
    // seen. `continues`: the sound begins where the last ended. True: draw
    // snapshot().
    bool tick(double now, std::span<const float> lr, double sampleRate, int channels, bool visible, bool continues = true);

    // A click there. False: it resets nothing.
    bool reset(HitArea area);

    const Snapshot &snapshot() const { return _engine.snapshot(); }

private:
    MeterEngine _engine;
    double _last = 0;
    double _restDb = 0;        // the display shows no level at or below this
    bool _restShown = false;   // the settled picture is on screen
};

JL_COMPONENT_END
