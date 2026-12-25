//
//  SpectrogramLayoutTests.cpp
//
//  The texts of frequencies and which of them are labelled. Places are in
//  fixtures/layout.txt and panel.txt (SpectrogramPanelTests).
//

#include "common/tests/Check.h"
#include "spectrogram/SpectrogramLayout.h"
#include <limits>

using namespace jl::spectrogram;
constexpr double kNone = std::numeric_limits<double>::quiet_NaN();

TEST(compactFrequencies) {
    CHECK_EQ(compactHz(-1), "0");
    CHECK_EQ(compactHz(0), "0");
    CHECK_EQ(compactHz(0.5), "0.5");
    CHECK_EQ(compactHz(1), "1");
    CHECK_EQ(compactHz(1.125), "1.13");
    CHECK_EQ(compactHz(21.54), "21.5");
    CHECK_EQ(compactHz(100), "100");
    CHECK_EQ(compactHz(147.4), "147");
    CHECK_EQ(compactHz(999.4), "999");
    CHECK_EQ(compactHz(999.6), "1k");
    CHECK_EQ(compactHz(1135), "1k14");
    CHECK_EQ(compactHz(1100), "1k1");
    CHECK_EQ(compactHz(12500), "12k5");
    CHECK_EQ(compactHz(20000), "20k");
    CHECK_EQ(compactHz(100000), "100k");
}

TEST(readoutFrequencies) {
    CHECK_EQ(readoutHz(5), "5.0 Hz");
    CHECK_EQ(readoutHz(99.96), "100.0 Hz");
    CHECK_EQ(readoutHz(100), "100 Hz");
    CHECK_EQ(readoutHz(102.5), "102 Hz");                          // ties to even, as printf on the Mac
    CHECK_EQ(readoutHz(999.7), "1000 Hz");
    CHECK_EQ(readoutHz(1000), "1.00 kHz");
    CHECK_EQ(readoutHz(1125), "1.12 kHz");
    CHECK_EQ(readoutHz(kNone), "nan Hz");
}

TEST(notes) {
    CHECK_EQ(noteName(440), "A4");
    CHECK_EQ(noteName(138.59), "C#3");
    CHECK_EQ(noteName(8.18), "C-1");
    CHECK_EQ(noteName(7.9), "");
    CHECK_EQ(noteName(0), "");
    CHECK_EQ(noteName(24000), "F#10");
    CHECK_EQ(noteName(kNone), "C-1");
}

TEST(decades) {
    for (double hz : {1.0, 10.0, 100.0, 1000.0, 10000.0, 100000.0}) CHECK(isDecade(hz));
    for (double hz : {0.0, 20.0, 999.0, 1001.0, 5000.0}) CHECK(!isDecade(hz));
}

TEST(labelsKeepTheirDistance) {
    config::Display d;
    for (int scale : {0, 1, 2}) {
        d.scale = scale;
        d.minHz = 20;
        d.maxHz = 20000;
        for (double length : {30.0, 200.0, 1000.0}) {
            const std::vector<double> labels = labelFrequencies(d, length, 15);
            // On a short linear axis no multiple of the step is left.
            CHECK_EQ(labels.empty(), scale == 2 && length == 30);
            for (std::size_t a = 0; a < labels.size(); ++a) {
                for (std::size_t b = 0; b < a; ++b) {
                    const auto at = [&](double hz) { return SpectrogramEngine::fractionForHz(scale, d.minHz, d.maxHz, hz) * length; };
                    CHECK(std::fabs(at(labels[a]) - at(labels[b])) >= 15);
                }
            }
        }
    }
}
