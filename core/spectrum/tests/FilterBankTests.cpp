//
//  FilterBankTests.cpp
//
//  The filter bank (FilterBank.h): band table and labels, the clamp near
//  Nyquist, filter stability, calibration (a full-scale sine at a band
//  centre reads 0 dB), selectivity, white noise, DC, reset and hold.
//

#include "common/Codec.h"
#include "common/tests/Check.h"
#include "spectrum/FilterBank.h"

#include <algorithm>
#include <cmath>
#include <complex>
#include <cstddef>
#include <cstdint>
#include <cstdio>
#include <string>
#include <vector>

using namespace jl::spectrum::filterbank;

// A failure names the case it belongs to.
#define CHECK_THAT(ok, what) jl::test::report((ok), __FILE__, __LINE__, context + ": " + (what))

namespace {

std::string context;

constexpr double kPi = 3.14159265358979323846;
const double kRates[] = {32000, 44100, 48000, 96000, 192000};
const int kFractions[] = {1, 3, 6, 12};

// Band level in dB from its mean power (level = sqrt(2 x power)).
double levelDb(double power) { return 10.0 * std::log10(std::max(2.0 * power, 1e-300)); }

// Fixed-seed uniform noise in [-1, 1), the same on every platform.
struct Noise {
    uint64_t s = 0x9E3779B97F4A7C15ull;
    float operator()(size_t) {
        s ^= s >> 12; s ^= s << 25; s ^= s >> 27;
        const uint64_t r = s * 0x2545F4914F6CDD1Dull;
        return (float)((double)(r >> 11) / 9007199254740992.0 * 2.0 - 1.0);
    }
};

struct Sine {
    double w;
    float operator()(size_t i) const { return (float)std::sin(w * (double)i); }
};

// Feed `seconds` of `gen` in blocks of about one display frame; `n` counts
// samples across calls so a signal continues where it left off.
template <typename Gen>
void feed(FilterBank& fb, double fs, double seconds, Gen& gen, size_t& n) {
    const size_t total = (size_t)std::llround(seconds * fs);
    std::vector<float> block(800);
    for (size_t done = 0; done < total;) {
        const size_t m = std::min(block.size(), total - done);
        for (size_t i = 0; i < m; ++i) block[i] = gen(n++);
        fb.process(block.data(), m);
        done += m;
    }
}

// Levels (dB) of `bands` for a full-scale sine at `hz`: settle, then the mean over `measure` seconds.
std::vector<double> sineLevels(const std::vector<Band>& bands, double fs, double hz, double settle, double measure) {
    FilterBank fb;
    fb.design(bands, fs);
    Sine sine{2.0 * kPi * hz / fs};
    size_t n = 0;
    feed(fb, fs, settle, sine, n);
    fb.update();
    feed(fb, fs, measure, sine, n);
    fb.update();
    std::vector<double> out;
    for (double p : fb.power()) out.push_back(levelDb(p));
    return out;
}

// Settling time for a sine: the lowest 1/12-octave band is 1.2 Hz wide and
// still rings after 1 s.
double settleFor(const Band& b) { return std::max(1.0, 4.0 / (b.f2 - b.f1)); }

size_t nearest1k(const std::vector<Band>& bands) {
    size_t best = 0;
    for (size_t i = 1; i < bands.size(); ++i) {
        if (std::fabs(std::log(bands[i].fm / 1000.0)) < std::fabs(std::log(bands[best].fm / 1000.0))) best = i;
    }
    return best;
}

std::string rateName(double fs) {
    char buf[32];
    std::snprintf(buf, sizeof buf, "%g kHz", fs / 1000.0);
    return buf;
}

TEST(compactHz) {
    context = "compactHz";
    CHECK_THAT(compactHz(21.5) == "21.5", "21.5");
    CHECK_THAT(compactHz(147.0) == "147", "147");
    CHECK_THAT(compactHz(1140.0) == "1k14", "1k14");
    CHECK_THAT(compactHz(12500.0) == "12k5", "12k5");
    CHECK_THAT(compactHz(20000.0) == "20k", "20k");
    CHECK_THAT(compactHz(999.6) == "1k", "rounds up into kilo");
    CHECK_THAT(compactHz(31.62) == "31.6", "three significant digits");
    CHECK_THAT(compactHz(0.0) == "0", "zero");

    // Every tenth of a hertz up to 24 kHz, as printf wrote them.
    jl::Fnv1a64 all;
    for (int i = 0; i <= 240000; ++i) {
        for (char c : compactHz(i / 10.0) + "\n") all.add((std::uint8_t)c);
    }
    CHECK_THAT(all.state == 0xb816e900cfe84445ull, "all texts up to 24 kHz");
}

TEST(bandTable) {
    context = "band table";
    CHECK_THAT(bandTable(1, 20, 20000).size() == 10, "1 octave over 20-20000");
    CHECK_THAT(bandTable(3, 20, 20000).size() == 31, "1/3 octave over 20-20000");
    CHECK_THAT(bandTable(6, 20, 20000).size() == 60, "1/6 octave over 20-20000");
    CHECK_THAT(bandTable(12, 20, 20000).size() == 120, "1/12 octave over 20-20000");
    CHECK_THAT(bandTable(5, 20, 20000).size() == 31, "an invalid fraction reads as 1/3");

    // Nominal centres and labels.
    const std::vector<double> nominal3 = {20, 25, 31.5, 40, 50, 63, 80, 100, 125, 160, 200, 250, 315, 400, 500, 630,
                                          800, 1000, 1250, 1600, 2000, 2500, 3150, 4000, 5000, 6300, 8000, 10000,
                                          12500, 16000, 20000};
    const std::vector<std::string> labels3 = {"20", "25", "31.5", "40", "50", "63", "80", "100", "125", "160", "200",
                                              "250", "315", "400", "500", "630", "800", "1k", "1k25", "1k6", "2k",
                                              "2k5", "3k15", "4k", "5k", "6k3", "8k", "10k", "12k5", "16k", "20k"};
    const auto third = bandTable(3, 20, 20000);
    for (size_t i = 0; i < third.size() && i < nominal3.size(); ++i) {
        context = "1/3 octave band " + labels3[i];
        CHECK_THAT(std::fabs(third[i].fm / nominal3[i] - 1.0) < 0.01, "centre within 1% of nominal");
        CHECK_THAT(third[i].label == labels3[i], "label");
        CHECK_THAT(third[i].f1 < third[i].fm && third[i].fm < third[i].f2, "edges around the centre");
        if (i > 0) CHECK_THAT(std::fabs(third[i].f1 / third[i - 1].f2 - 1.0) < 1e-12, "edges meet");
    }
    const std::vector<double> nominal1 = {31.5, 63, 125, 250, 500, 1000, 2000, 4000, 8000, 16000};
    const std::vector<std::string> labels1 = {"31.5", "63", "125", "250", "500", "1k", "2k", "4k", "8k", "16k"};
    const auto octave = bandTable(1, 20, 20000);
    for (size_t i = 0; i < octave.size() && i < nominal1.size(); ++i) {
        context = "1 octave band " + labels1[i];
        CHECK_THAT(std::fabs(octave[i].fm / nominal1[i] - 1.0) < 0.01, "centre within 1% of nominal");
        CHECK_THAT(octave[i].label == labels1[i], "label");
    }

    // Even fractions have no band at 1 kHz.
    context = "1/6 octave";
    const auto sixth = bandTable(6, 20, 20000);
    const auto below = std::find_if(sixth.begin(), sixth.end(), [](const Band& b) { return b.fm > 900 && b.fm < 1000; });
    CHECK_THAT(below != sixth.end() && below->label == "944", "944 Hz below 1 kHz");
    CHECK_THAT(below != sixth.end() && below + 1 != sixth.end() && (below + 1)->label == "1k06", "1059 Hz above it");

    context = "narrow range";
    const auto one = bandTable(1, 1100, 1200);
    CHECK_THAT(one.size() == 1, "a range that selects no band yields one");
    CHECK_THAT(!one.empty() && one[0].label == "1k", "the band nearest the range's centre");
    const auto oneThird = bandTable(3, 10300, 10400);
    CHECK_THAT(oneThird.size() == 1, "1/3 octave: one band");
    CHECK_THAT(!oneThird.empty() && oneThird[0].label == "10k", "1/3 octave: the nearest band");
}

TEST(sampleRates) {
    const auto third = bandTable(3, 20, 20000);
    for (double fs : kRates) {
        context = "1/3 octave at " + rateName(fs);
        FilterBank fb;
        fb.design(third, fs);
        CHECK_THAT(fb.size() == third.size(), "band count does not depend on the sample rate");
        CHECK_THAT(fb.power().size() == third.size(), "one power per band");
    }

    context = "44.1 kHz";
    const FilterEdges top = filterEdges(third.back(), 44100);
    CHECK_THAT(top.active, "the 20 kHz band is kept");
    CHECK_THAT(std::fabs(top.f2 - 0.95 * 22050) < 1e-9 && top.f2 < third.back().f2, "its upper edge is clamped");
    CHECK_THAT(filterEdges(third[third.size() - 2], 44100).f2 == third[third.size() - 2].f2, "16 kHz is not clamped");

    context = "32 kHz";
    CHECK_THAT(!filterEdges(third.back(), 32000).active, "no filter for 20 kHz");
    CHECK_THAT(!filterEdges(third[third.size() - 2], 32000).active, "no filter for 16 kHz");
    CHECK_THAT(filterEdges(third[third.size() - 3], 32000).active, "12.5 kHz has a filter");
    FilterBank fb;
    fb.design(third, 32000);
    Noise noise;
    size_t n = 0;
    feed(fb, 32000, 0.5, noise, n);
    fb.update();
    CHECK_THAT(fb.power()[third.size() - 1] == 0.0 && fb.power()[third.size() - 2] == 0.0, "16k and 20k read zero");
    CHECK_THAT(fb.power()[third.size() - 3] > 0.0, "12.5k reads noise");
}

TEST(poles) {
    context = "poles";
    const double rates[] = {32000, 44100, 48000, 88200, 96000, 176400, 192000};
    int sections = 0;
    double worst = 0.0;
    for (int fraction : kFractions) {
        for (double fs : rates) {
            for (const auto& range : {std::pair<double, double>{20, 20000}, {10, 24000}}) {
                for (const Band& b : bandTable(fraction, range.first, range.second)) {
                    const FilterEdges e = filterEdges(b, fs);
                    if (!e.active) continue;
                    for (const Section& s : designBandPass(e.f1, e.f2, fs)) {
                        // Roots of z^2 + a1 z + a2.
                        const std::complex<double> d = std::sqrt(std::complex<double>(s.a1 * s.a1 - 4.0 * s.a2, 0.0));
                        const double r = std::max(std::abs((-s.a1 + d) * 0.5), std::abs((-s.a1 - d) * 0.5));
                        worst = std::max(worst, r);
                        CHECK_THAT(std::isfinite(s.b0) && std::isfinite(s.a1) && std::isfinite(s.a2), "finite coefficients");
                        CHECK_THAT(r < 1.0, "pole inside the unit circle");
                        ++sections;
                    }
                }
            }
        }
    }
    printf("  poles: %d sections, largest radius %.9f\n", sections, worst);
}

void checkCalibration(const Band& b, double fs, const std::string& what) {
    context = what + " at " + rateName(fs);
    const FilterEdges e = filterEdges(b, fs);
    const bool clamped = e.f2 < b.f2;
    const double level = sineLevels({b}, fs, b.fm, settleFor(b), 1.0)[0];
    const double tolerance = clamped ? 1.0 : 0.3;
    if (std::fabs(level) > tolerance) printf("  %s: %.3f dB\n", context.c_str(), level);
    CHECK_THAT(std::fabs(level) <= tolerance, clamped ? "full-scale sine reads 0 dB +/-1 (clamped band)"
                                                 : "full-scale sine reads 0 dB +/-0.3");
}

TEST(calibration) {
    const auto third = bandTable(3, 20, 20000);
    for (const Band& b : third) checkCalibration(b, 48000, "1/3 octave " + b.label);
    for (double fs : {44100.0, 96000.0, 192000.0}) {
        checkCalibration(third.front(), fs, "1/3 octave lowest");
        checkCalibration(third[nearest1k(third)], fs, "1/3 octave 1k");
        checkCalibration(third.back(), fs, "1/3 octave highest");
    }
    for (int fraction : {1, 6, 12}) {
        const auto bands = bandTable(fraction, 20, 20000);
        const std::string name = "1/" + std::to_string(fraction) + " octave";
        checkCalibration(bands.front(), 48000, name + " lowest");
        checkCalibration(bands[nearest1k(bands)], 48000, name + " near 1k");
        checkCalibration(bands.back(), 48000, name + " highest");
    }
}

TEST(selectivity) {
    for (int fraction : kFractions) {
        context = "selectivity 1/" + std::to_string(fraction) + " octave";
        const auto all = bandTable(fraction, 20, 20000);
        const size_t c = nearest1k(all);
        if (c < 2 || c + 2 >= all.size()) {
            CHECK_THAT(false, "two bands either side of 1 kHz");
            continue;
        }
        const std::vector<Band> five(all.begin() + (std::ptrdiff_t)c - 2, all.begin() + (std::ptrdiff_t)c + 3);
        const auto lv = sineLevels(five, 48000, all[c].fm, 1.0, 1.0);
        printf("  1/%d octave, sine at %s: %.1f %.1f [%.2f] %.1f %.1f dB\n", fraction, all[c].label.c_str(),
               lv[0], lv[1], lv[2], lv[3], lv[4]);
        CHECK_THAT(std::fabs(lv[2]) <= 0.3, "own band 0 dB");
        CHECK_THAT(lv[1] <= -15.0 && lv[3] <= -15.0, "adjacent bands at most -15 dB");
        CHECK_THAT(lv[0] <= -33.0 && lv[4] <= -33.0, "two bands away at most -33 dB");
    }
}

TEST(whiteNoise) {
    context = "white noise";
    // Bands from 200 Hz up: below that 20 s is too short for a steady reading.
    const auto bands = bandTable(3, 200, 20000);
    FilterBank fb;
    fb.design(bands, 48000);
    Noise noise;
    size_t n = 0;
    feed(fb, 48000, 1.0, noise, n);
    fb.update();
    feed(fb, 48000, 20.0, noise, n);
    fb.update();
    // White noise has equal power per Hz, so level minus 10 log10(bandwidth)
    // is the same in every band.
    std::vector<double> norm;
    double mean = 0.0;
    for (size_t i = 0; i < bands.size(); ++i) {
        norm.push_back(levelDb(fb.power()[i]) - 10.0 * std::log10(bands[i].f2 - bands[i].f1));
        mean += norm.back();
    }
    mean /= (double)norm.size();
    double worst = 0.0;
    for (size_t i = 0; i < bands.size(); ++i) {
        worst = std::max(worst, std::fabs(norm[i] - mean));
        if (std::fabs(norm[i] - mean) > 0.5) printf("  white noise %s: %+.2f dB\n", bands[i].label.c_str(), norm[i] - mean);
    }
    printf("  white noise: %zu bands, largest deviation %.2f dB\n", bands.size(), worst);
    CHECK_THAT(worst <= 0.5, "level per Hz equal across bands within 0.5 dB");
}

TEST(dc) {
    context = "DC";
    const auto bands = bandTable(3, 20, 20000);
    FilterBank fb;
    fb.design(bands, 48000);
    auto dc = [](size_t) { return 1.0f; };
    size_t n = 0;
    feed(fb, 48000, 2.0, dc, n);
    fb.update();
    feed(fb, 48000, 1.0, dc, n);
    fb.update();
    double worst = -400.0;
    for (double p : fb.power()) worst = std::max(worst, levelDb(p));
    printf("  DC: loudest band %.1f dB\n", worst);
    CHECK_THAT(worst < -100.0, "every band below -100 dB after 2 s");
}

TEST(resetAndHold) {
    context = "reset";
    const auto bands = bandTable(3, 20, 20000);
    FilterBank fb;
    fb.design(bands, 48000);
    Noise noise;
    size_t n = 0;
    feed(fb, 48000, 0.5, noise, n);
    fb.update();
    const std::vector<double> before = fb.power();
    CHECK_THAT(before[10] > 0.0, "noise reads above zero");

    context = "hold";
    fb.update();
    CHECK_THAT(fb.power() == before, "no samples since the last update: the powers hold");
    fb.resetStream();
    CHECK_THAT(fb.power() == before, "a stream reset keeps the powers");
    fb.update();
    CHECK_THAT(fb.power() == before, "and they hold until audio comes");

    context = "reset";
    feed(fb, 48000, 0.5, noise, n);
    fb.reset();
    bool allZero = true;
    for (double p : fb.power()) allZero = allZero && p == 0.0;
    CHECK_THAT(allZero, "reset() zeroes the powers");
    auto silence = [](size_t) { return 0.0f; };
    feed(fb, 48000, 0.5, silence, n);
    fb.update();
    allZero = true;
    for (double p : fb.power()) allZero = allZero && p == 0.0;
    CHECK_THAT(allZero, "zero input after reset() gives exactly zero");
}

} // namespace

