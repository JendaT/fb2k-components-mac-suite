// The bytes of presets that the host stores: against a table of their fields, and against what the SDK's own parser and
// builder made of presets of every length (fixtures/presets.txt).
#include <fstream>
#include <sstream>
#include "EffectCases.h"
#include "common/tests/Check.h"
#include "effects_dsp/EffectParams.h"
#include "effects_dsp/PresetCodec.h"

using namespace jl::effects_dsp;
using jl::Bytes;
using cases::preset;

namespace {

std::string hexOf(const Bytes& data) { return data.empty() ? "-" : jl::hexLower(data); }

Bytes bytesOf(const std::string& hex) {
    Bytes out;
    for (std::size_t i = 0; hex != "-" && i + 2 <= hex.size(); i += 2) {
        out.push_back(static_cast<std::uint8_t>(std::stoi(hex.substr(i, 2), nullptr, 16)));
    }
    return out;
}

template <class Params> void both(const Params& params, const Bytes& expected, const Bytes& byDefault) {
    CHECK_EQ(hexOf(encodePreset(params)), hexOf(expected));
    CHECK_EQ(hexOf(encodePreset(Params{})), hexOf(byDefault));
}

template <class Params> Bytes again(const Bytes& in) { return encodePreset(decodePreset<Params>(in)); }

const std::map<std::string, Bytes (*)(const Bytes&)> effects = {
    {"echo", again<EchoParams>}, {"tremolo", again<TremoloParams>}, {"iir_filter", again<IIRFilterParams>},
    {"phaser", again<PhaserParams>}, {"wahwah", again<WahWahParams>}, {"reverb", again<ReverbParams>},
    {"chorus", again<ChorusParams>}, {"vibrato", again<VibratoParams>}, {"pitch_shift", again<PitchShiftParams>},
    {"tempo_shift", again<TempoShiftParams>}, {"rate_shift", again<RateShiftParams>},
};

} // namespace

TEST(fieldsInOrder) {
    both(EchoParams{.delay_ms = 1, .feedback = 2, .wet_dry = 3}, preset(1.0f, 2.0f, 3.0f), preset(200.0f, 0.5f, 0.5f));
    both(TremoloParams{.freq = 1, .depth = 2}, preset(1.0f, 2.0f), preset(5.0f, 0.5f));
    both(IIRFilterParams{.filter_type = -7, .freq = 1, .q = 2, .gain_db = 3}, preset(std::int32_t{-7}, 1.0f, 2.0f, 3.0f),
        preset(std::int32_t{0}, 1000.0f, 0.707f, 0.0f));
    both(PhaserParams{.rate = 1, .depth = 2, .feedback = 3, .stages = 4, .wet_dry = 5},
        preset(1.0f, 2.0f, 3.0f, std::int32_t{4}, 5.0f), preset(0.5f, 0.7f, 0.7f, std::int32_t{6}, 0.5f));
    both(WahWahParams{.rate = 1, .depth = 2, .resonance = 3, .center_freq = 4, .freq_range = 5},
        preset(1.0f, 2.0f, 3.0f, 4.0f, 5.0f), preset(1.5f, 0.7f, 2.5f, 700.0f, 500.0f));
    both(ReverbParams{.room_size = 1, .damping = 2, .wet = 3, .dry = 4, .width = 5},
        preset(1.0f, 2.0f, 3.0f, 4.0f, 5.0f), preset(0.5f, 0.5f, 0.3f, 1.0f, 1.0f));
    both(ChorusParams{.delay_ms = 1, .rate = 2, .depth = 3, .feedback = 4, .wet_dry = 5},
        preset(1.0f, 2.0f, 3.0f, 4.0f, 5.0f), preset(20.0f, 0.5f, 0.5f, 0.0f, 0.5f));
    both(VibratoParams{.rate = 1, .depth = 2}, preset(1.0f, 2.0f), preset(5.0f, 0.5f));
    both(PitchShiftParams{.pitch_semitones = 1}, preset(1.0f), preset(0.0f));
    both(TempoShiftParams{.tempo_pct = 1}, preset(1.0f), preset(0.0f));
    both(RateShiftParams{.rate_pct = 1}, preset(1.0f), preset(0.0f));
}

TEST(everyLength) {
    std::ifstream file(JL_FIXTURES "/presets.txt", std::ios::binary);
    std::size_t effectCount = 0;
    Bytes (*current)(const Bytes&) = nullptr;
    for (std::string line; std::getline(file, line);) {
        std::istringstream words(line);
        std::string kind, first, second, third;
        words >> kind >> first >> second >> third;
        if (kind == "effect") {
            current = effects.at(first);
            CHECK_EQ(hexOf(current({})), third);
            ++effectCount;
        } else {
            CHECK_EQ(hexOf(current(bytesOf(first))), second);
        }
    }
    CHECK_EQ(effectCount, effects.size());
}
