// The recorded output of all effects, see EffectCases.h.
#include "EffectCases.h"
#include "StretchEffect.h"
#include "common/tests/Check.h"
#include "effects_dsp/ChorusProcessor.h"
#include "effects_dsp/EchoProcessor.h"
#include "effects_dsp/IIRFilterProcessor.h"
#include "effects_dsp/PhaserProcessor.h"
#include "effects_dsp/PresetCodec.h"
#include "effects_dsp/ReverbProcessor.h"
#include "effects_dsp/TremoloProcessor.h"
#include "effects_dsp/VibratoProcessor.h"
#include "effects_dsp/WahWahProcessor.h"

using namespace jl::effects_dsp;

namespace {

const std::map<std::string, cases::Recording>& recordings() {
    static const auto all = cases::readRecordings(std::string(JL_FIXTURES "/") + cases::referenceName());
    return all;
}

struct Nothing : cases::Effect {
    bool chunk(std::vector<double>&, unsigned, unsigned) override { return true; }
    void flush() override {}
    void endOfPlayback() override {}
    double latency() override { return 0; }
};

template <class Processor> struct InPlace : Nothing {
    explicit InPlace(const jl::Bytes& preset) : processor(decodePreset<typename Processor::Params>(preset)) {}
    bool chunk(std::vector<double>& data, unsigned channels, unsigned rate) override {
        processor.process(data.data(), data.size() / channels, channels, rate);
        return true;
    }
    void flush() override { processor.reset(); }
    Processor processor;
};

// Bit by bit where the arithmetic is that of the reference; elsewhere within the tolerance, relative to values above 1.
template <class Tested> void compare(const std::string& effect, double tolerance, bool sameBits = cases::fusesMultiplyAdd()) {
    for (const cases::Case& c : cases::all()) {
        if (c.effect != effect || cases::stops(c)) continue;
        Tested tested(c.preset);
        const cases::Recording now = cases::record(c, tested);
        const cases::Recording& then = recordings().at(c.effect + " " + c.name);
        const int before = jl::test::failures;
        CHECK_EQ(now.chunks, then.chunks);
        CHECK_EQ(now.samples.size(), then.samples.size());
        if (sameBits) CHECK_EQ(now.hash, then.hash);
        for (std::size_t i = 0; i < std::min(now.samples.size(), then.samples.size()); ++i) {
            const double is = now.samples[i], was = then.samples[i];
            if (std::isnan(was)) CHECK(std::isnan(is));
            else CHECK_NEAR(is, was, sameBits ? 0 : tolerance * std::max(1.0, std::fabs(was)));
        }
        if (jl::test::failures != before) std::printf("     in the case %s %s\n", c.effect.c_str(), c.name.c_str());
    }
}

} // namespace

TEST(everyCaseIsRecorded) {
    std::size_t recorded = 0;
    for (const cases::Case& c : cases::all()) {
        const bool found = recordings().contains(c.effect + " " + c.name);
        CHECK_EQ(found, !cases::stops(c));
        recorded += found;
    }
    CHECK_EQ(recordings().size(), recorded);
}

// The input is the same here as where the reference was recorded, bit by bit.
TEST(input) {
    int passed = 0;
    for (const cases::Case& c : cases::all()) {
        if (c.effect != "echo" || (c.name != "no-delay" && c.name != "too-long")) continue;
        Nothing nothing;
        const cases::Recording now = cases::record(c, nothing);
        const cases::Recording& then = recordings().at("echo " + c.name);
        CHECK_EQ(now.chunks, then.chunks);
        CHECK_EQ(now.hash, then.hash);
        ++passed;
    }
    CHECK_EQ(passed, 2);
}

TEST(echo) { compare<InPlace<EchoProcessor>>("echo", 1e-12); }
TEST(tremolo) { compare<InPlace<TremoloProcessor>>("tremolo", 1e-7); }
TEST(iir_filter) { compare<InPlace<IIRFilterProcessor>>("iir_filter", 1e-6); }
TEST(wahwah) { compare<InPlace<WahWahProcessor>>("wahwah", 1e-6); }
TEST(phaser) { compare<InPlace<PhaserProcessor>>("phaser", 1e-5); }
TEST(chorus) { compare<InPlace<ChorusProcessor>>("chorus", 1e-6); }
TEST(vibrato) { compare<InPlace<VibratoProcessor>>("vibrato", 1e-6); }
TEST(reverb) { compare<InPlace<ReverbProcessor>>("reverb", 1e-5); }

// The library's code for stereo gives another last bit with each level of optimization, so never bit by bit.
TEST(pitchShift) { compare<StretchEffect<PitchShiftParams, Stretch::Pitch>>("pitch_shift", 1e-6, false); }
TEST(tempoShift) { compare<StretchEffect<TempoShiftParams, Stretch::Tempo>>("tempo_shift", 1e-6, false); }
TEST(rateShift) { compare<StretchEffect<RateShiftParams, Stretch::Rate>>("rate_shift", 1e-6, false); }
