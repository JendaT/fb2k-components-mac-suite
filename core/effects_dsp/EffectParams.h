#pragma once
#include "common/Base.h"

// The settings of each effect. eachField names them in the order of the stored preset, see PresetCodec.h.

JL_COMPONENT_BEGIN(effects_dsp)

struct EchoParams {
    float delay_ms = 200.0f;
    float feedback = 0.5f;
    float wet_dry = 0.5f;
    template <class P, class F> static void eachField(P& p, F&& f) { f(p.delay_ms); f(p.feedback); f(p.wet_dry); }
};

struct TremoloParams {
    float freq = 5.0f;
    float depth = 0.5f;
    template <class P, class F> static void eachField(P& p, F&& f) { f(p.freq); f(p.depth); }
};

struct IIRFilterParams {
    std::int32_t filter_type = 0; // BiquadType enum
    float freq = 1000.0f;
    float q = 0.707f;
    float gain_db = 0.0f;
    template <class P, class F> static void eachField(P& p, F&& f) { f(p.filter_type); f(p.freq); f(p.q); f(p.gain_db); }
};

struct PhaserParams {
    float rate = 0.5f;
    float depth = 0.7f;
    float feedback = 0.7f;
    std::int32_t stages = 6;
    float wet_dry = 0.5f;
    template <class P, class F> static void eachField(P& p, F&& f) {
        f(p.rate); f(p.depth); f(p.feedback); f(p.stages); f(p.wet_dry);
    }
};

struct WahWahParams {
    float rate = 1.5f;
    float depth = 0.7f;
    float resonance = 2.5f;
    float center_freq = 700.0f;
    float freq_range = 500.0f;
    template <class P, class F> static void eachField(P& p, F&& f) {
        f(p.rate); f(p.depth); f(p.resonance); f(p.center_freq); f(p.freq_range);
    }
};

struct ReverbParams {
    float room_size = 0.5f;
    float damping = 0.5f;
    float wet = 0.3f;
    float dry = 1.0f;
    float width = 1.0f;
    template <class P, class F> static void eachField(P& p, F&& f) {
        f(p.room_size); f(p.damping); f(p.wet); f(p.dry); f(p.width);
    }
};

struct ChorusParams {
    float delay_ms = 20.0f;
    float rate = 0.5f;
    float depth = 0.5f;
    float feedback = 0.0f;
    float wet_dry = 0.5f;
    template <class P, class F> static void eachField(P& p, F&& f) {
        f(p.delay_ms); f(p.rate); f(p.depth); f(p.feedback); f(p.wet_dry);
    }
};

struct VibratoParams {
    float rate = 5.0f;
    float depth = 0.5f;
    template <class P, class F> static void eachField(P& p, F&& f) { f(p.rate); f(p.depth); }
};

struct PitchShiftParams {
    float pitch_semitones = 0.0f;
    template <class P, class F> static void eachField(P& p, F&& f) { f(p.pitch_semitones); }
};

struct TempoShiftParams {
    float tempo_pct = 0.0f;
    template <class P, class F> static void eachField(P& p, F&& f) { f(p.tempo_pct); }
};

struct RateShiftParams {
    float rate_pct = 0.0f;
    template <class P, class F> static void eachField(P& p, F&& f) { f(p.rate_pct); }
};

JL_COMPONENT_END
