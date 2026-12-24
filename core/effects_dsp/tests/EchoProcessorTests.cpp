#include "common/tests/Check.h"
#include "effects_dsp/EchoProcessor.h"

using namespace jl::effects_dsp;

namespace {

// What silence turns into right after five seconds of a constant 1 and a reset.
double afterReset(float delayMs) {
    EchoProcessor echo({.delay_ms = delayMs, .feedback = 0, .wet_dry = 1});
    std::vector<double> data(5000, 1.0);
    echo.process(data.data(), data.size(), 1, 1000);
    echo.reset();
    double sample = 0;
    echo.process(&sample, 1, 1, 1000);
    return sample;
}

} // namespace

TEST(delay) {
    EchoProcessor echo({.delay_ms = 2, .feedback = 0.5f, .wet_dry = 0.25f});
    std::vector<double> data = {1, 0, 0, 0, 0, 0, 0};
    echo.process(data.data(), data.size(), 1, 1000);
    const double expected[] = {0.75, 0, 0.25, 0, 0.125, 0, 0.0625};
    for (std::size_t i = 0; i < data.size(); ++i) CHECK_EQ(data[i], expected[i]);
}

// Today's result: a reset clears the first half of the buffer, so a delay up to 2.5 s repeats old audio. It should be 0.
TEST(resetKeepsHalfOfTheBuffer) {
    CHECK_EQ(afterReset(2000), 1.0);
    CHECK_EQ(afterReset(2500), 1.0);
    CHECK_EQ(afterReset(2501), 0.0);
    CHECK_EQ(afterReset(5000), 0.0);
}
