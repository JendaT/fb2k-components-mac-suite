#include "effects_dsp/EffectSchema.h"
#include <cmath>
#include <type_traits>
#include "common/Numbers.h"
#include "effects_dsp/BiquadFilter.h"
#include "effects_dsp/PresetCodec.h"

JL_COMPONENT_BEGIN(effects_dsp)
namespace {

bool usesGain(std::span<const float> values) { return biquad_type_uses_gain(static_cast<BiquadType>(static_cast<int>(values[0]))); }

template <class Params> struct Rows;
template <> struct Rows<EchoParams> { static constexpr EffectRow rows[] = {
    {"Delay (ms)", 1.0f, 5000.0f, 0},
    {"Feedback", 0.0f, 1.0f, 2},
    {"Wet/Dry Mix", 0.0f, 1.0f, 2},
}; };
template <> struct Rows<TremoloParams> { static constexpr EffectRow rows[] = {
    {"Rate (Hz)", 0.1f, 20.0f, 1},
    {"Depth", 0.0f, 1.0f, 2},
}; };
template <> struct Rows<IIRFilterParams> { static constexpr EffectRow rows[] = {
    {"Filter Type", 0, 0, 0, biquad_type_names},
    {"Frequency (Hz)", 20.0f, 20000.0f, 0},
    {"Q / Bandwidth", 0.01f, 100.0f, 3},
    {"Gain (dB)", -30.0f, 30.0f, 1, {}, usesGain},
}; };
template <> struct Rows<PhaserParams> { static constexpr EffectRow rows[] = {
    {"Rate (Hz)", 0.05f, 5.0f, 2},
    {"Depth", 0.0f, 1.0f, 2},
    {"Feedback", 0.0f, 0.99f, 2},
    {"Stages", 2.0f, 12.0f, 0},
    {"Wet/Dry Mix", 0.0f, 1.0f, 2},
}; };
template <> struct Rows<WahWahParams> { static constexpr EffectRow rows[] = {
    {"Rate (Hz)", 0.1f, 10.0f, 2},
    {"Depth", 0.0f, 1.0f, 2},
    {"Resonance", 0.5f, 10.0f, 1},
    {"Center Freq (Hz)", 200.0f, 5000.0f, 0},
    {"Freq Range (Hz)", 100.0f, 3000.0f, 0},
}; };
template <> struct Rows<ReverbParams> { static constexpr EffectRow rows[] = {
    {"Room Size", 0.0f, 1.0f, 2},
    {"Damping", 0.0f, 1.0f, 2},
    {"Wet Level", 0.0f, 1.0f, 2},
    {"Dry Level", 0.0f, 1.0f, 2},
    {"Stereo Width", 0.0f, 1.0f, 2},
}; };
template <> struct Rows<ChorusParams> { static constexpr EffectRow rows[] = {
    {"Delay (ms)", 1.0f, 50.0f, 1},
    {"Rate (Hz)", 0.05f, 5.0f, 2},
    {"Depth", 0.0f, 1.0f, 2},
    {"Feedback", 0.0f, 0.95f, 2},
    {"Wet/Dry Mix", 0.0f, 1.0f, 2},
}; };
template <> struct Rows<VibratoParams> { static constexpr EffectRow rows[] = {
    {"Rate (Hz)", 0.1f, 14.0f, 1},
    {"Depth", 0.0f, 1.0f, 2},
}; };
template <> struct Rows<PitchShiftParams> { static constexpr EffectRow rows[] = {{"Pitch (semitones)", -12.0f, 12.0f, 1}}; };
template <> struct Rows<TempoShiftParams> { static constexpr EffectRow rows[] = {{"Tempo (%)", -50.0f, 100.0f, 1}}; };
template <> struct Rows<RateShiftParams> { static constexpr EffectRow rows[] = {{"Rate (%)", -50.0f, 100.0f, 1}}; };

template <class Params> std::vector<float> readValues(ByteView preset) {
    const Params params = decodePreset<Params>(preset);
    std::vector<float> values;
    Params::eachField(params, [&values](auto field) {
        const std::size_t choices = Rows<Params>::rows[values.size()].choices.size();
        const bool unknown = choices > 0 && !(field >= 0 && static_cast<std::size_t>(field) < choices);
        values.push_back(unknown ? -1.0f : static_cast<float>(field));
    });
    return values;
}

template <class Params> Bytes writeValues(std::span<const float> values) {
    Params params;
    std::size_t i = 0;
    Params::eachField(params, [&](auto& field) {
        const float value = values[i++];
        if constexpr (std::is_same_v<std::remove_reference_t<decltype(field)>, float>) field = value;
        else field = num::clampToInt32(num::toInt64(static_cast<double>(std::round(value))));   // halves away from zero
    });
    return encodePreset(params);
}

} // namespace

template <class Params> const EffectSchema& effectSchema() {
    static constexpr EffectSchema schema{EffectInfo<Params>::id, EffectInfo<Params>::name, Rows<Params>::rows,
        readValues<Params>, writeValues<Params>};
    return schema;
}

template const EffectSchema& effectSchema<EchoParams>();
template const EffectSchema& effectSchema<TremoloParams>();
template const EffectSchema& effectSchema<IIRFilterParams>();
template const EffectSchema& effectSchema<PhaserParams>();
template const EffectSchema& effectSchema<WahWahParams>();
template const EffectSchema& effectSchema<ReverbParams>();
template const EffectSchema& effectSchema<ChorusParams>();
template const EffectSchema& effectSchema<VibratoParams>();
template const EffectSchema& effectSchema<PitchShiftParams>();
template const EffectSchema& effectSchema<TempoShiftParams>();
template const EffectSchema& effectSchema<RateShiftParams>();

JL_COMPONENT_END
