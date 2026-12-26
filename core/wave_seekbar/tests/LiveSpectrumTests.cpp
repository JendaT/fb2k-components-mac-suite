//
//  LiveSpectrumTests.cpp
//  foo_wave_seekbar_mac
//
//  The live data of the GPU designs on tones whose bands and samples are known.
//

#include "TestSupport.h"
#include "wave_seekbar/LiveSpectrum.h"

#include <numbers>

using jl::wave_seekbar::LiveSpectrum;

namespace {

constexpr size_t kBands = LiveSpectrum::kBands, kSamples = LiveSpectrum::kSamples;

double bandOf(double hz) { return std::log(hz / 30.0) / std::log(16000.0 / 30.0) * static_cast<double>(kBands); }

void testTones() {
    LiveSpectrum spectrum;
    std::vector<float> bands(kBands), stereo(kSamples * 2);
    for (double rate : { 44100.0, 48000.0, 96000.0, 192000.0, 384000.0 }) {
        for (double hz : { 100.0, 1000.0, 8000.0 }) {
            TEST_CASE(std::to_string(static_cast<int>(hz)) + " Hz at " + std::to_string(static_cast<int>(rate)));
            const size_t n = LiveSpectrum::frameCount(rate), step = n / LiveSpectrum::kBaseSize;
            std::vector<double> pcm(n * 2);
            for (size_t i = 0; i < n; ++i) {
                pcm[2 * i] = 0.1 * std::sin(2.0 * std::numbers::pi * hz * static_cast<double>(i) / rate);
                pcm[2 * i + 1] = pcm[2 * i] * 0.5;
            }
            CHECK(spectrum.compute(pcm.data(), n, 2, rate, bands.data(), stereo.data()), "computes");
            const auto top = std::max_element(bands.begin(), bands.end());
            CHECK(std::fabs(static_cast<double>(top - bands.begin()) - bandOf(hz)) < (hz < 500.0 ? 25.0 : 3.0), "the tone's band is the highest");
            // Mono of 0.075, times the window's mean of sqrt(2/3), or less between two bins
            const double level = 80.0 * static_cast<double>(*top) - 85.0 - 3.0 * std::log2(hz / 1000.0);
            const double full = 20.0 * std::log10(0.075 * std::sqrt(2.0 / 3.0));
            CHECK(level < full + 0.1 && level > full - 3.0, "its level");
            double off = 0.0;
            for (size_t i = 0; i < kSamples; ++i) {
                double left = 0.0;
                for (size_t k = 0; k < step; ++k) left += pcm[2 * (n / 2 - kSamples * step / 2 + i * step + k)];
                off = std::max(off, std::fabs(static_cast<double>(stereo[2 * i]) - left / static_cast<double>(step)));
            }
            CHECK(off < 1e-6 && stereo[2 * 100 + 1] == stereo[2 * 100] * 0.5f, "the samples around the middle");
        }
    }
}

void testSilence() {
    TEST_CASE("silence and one channel");
    LiveSpectrum spectrum;
    std::vector<float> bands(kBands, 1.0f), stereo(kSamples * 2, 1.0f);
    std::vector<float> pcm(4096, 0.0f);
    CHECK(spectrum.compute(pcm.data(), 4096, 1, 44100.0, bands.data(), stereo.data()), "computes");
    CHECK(std::ranges::all_of(bands, [](float v) { return v == 0.0f; }) && std::ranges::all_of(stereo, [](float v) { return v == 0.0f; }), "all zero");
    pcm[2048] = 0.25f;
    CHECK(spectrum.compute(pcm.data(), 4096, 1, 44100.0, bands.data(), stereo.data()) && stereo[kSamples] == 0.25f && stereo[kSamples + 1] == 0.25f,
          "one channel is both, now in the middle");
}

}  // namespace

int main() {
    testTones();
    testSilence();
    return testsupport::summarize("LiveSpectrum");
}
