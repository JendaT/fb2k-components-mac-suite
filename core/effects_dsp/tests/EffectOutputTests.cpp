// The recorded output of all effects, see EffectCases.h.
#include "EffectCases.h"
#include "common/tests/Check.h"

using namespace jl::effects_dsp;

namespace {

const std::map<std::string, cases::Recording>& recordings() {
    static const auto all = cases::readRecordings(JL_FIXTURES "/effects.txt");
    return all;
}

struct Nothing : cases::Effect {
    bool chunk(std::vector<double>&, unsigned, unsigned) override { return true; }
    void flush() override {}
    void endOfPlayback() override {}
    double latency() override { return 0; }
};

} // namespace

TEST(everyCaseIsRecorded) {
    std::size_t recorded = 0;
    for (const cases::Case& c : cases::all()) {
        const bool found = recordings().contains(c.effect + " " + c.name);
        CHECK_EQ(found, c.stops.empty());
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
