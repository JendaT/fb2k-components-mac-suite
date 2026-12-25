//
//  LiveSpectrumVdspTests.mm
//  foo_jl_wave_seekbar_mac
//
//  The live bands against the formula written with Accelerate, whose window and
//  magnitudes are rounded a little differently; the samples to the last bit.
//

#include "TestSupport.h"
#include "wave_seekbar/LiveSpectrum.h"

#import <Accelerate/Accelerate.h>
#include <cstring>
#include <limits>
#include <random>
#include <vector>

using jl::wave_seekbar::LiveSpectrum;

namespace {

constexpr size_t kBands = LiveSpectrum::kBands, kSamples = LiveSpectrum::kSamples;

float clean(float v) { return std::isfinite(v) ? std::clamp(v, -8.0f, 8.0f) : 0.0f; }

// Everything worked out anew for every frame
void reference(const double* data, size_t frames, size_t channels, double rate, float* bands, float* stereo) {
    const size_t n = LiveSpectrum::frameCount(rate);
    std::vector<float> window(n), in(n), left(n), right(n), re(n / 2), im(n / 2), mag(n / 2);
    vDSP_hann_window(window.data(), n, vDSP_HANN_NORM);
    const size_t second = channels > 1 ? 1 : 0;
    for (size_t i = 0; i < n; ++i) {
        const bool there = i < std::min(frames, n);
        left[i] = there ? clean((float)data[i * channels]) : 0;
        right[i] = there ? clean((float)data[i * channels + second]) : 0;
        in[i] = (left[i] + right[i]) * 0.5f * window[i];
    }
    const auto log2n = (vDSP_Length)std::lround(std::log2((double)n));
    FFTSetup setup = vDSP_create_fftsetup(log2n, kFFTRadix2);
    DSPSplitComplex split = {re.data(), im.data()};
    vDSP_ctoz((const DSPComplex*)in.data(), 2, &split, 1, n / 2);
    vDSP_fft_zrip(setup, &split, 1, log2n, FFT_FORWARD);
    vDSP_destroy_fftsetup(setup);
    split.imagp[0] = 0;
    vDSP_zvabs(&split, 1, mag.data(), 1, n / 2);
    const float scale = 1.0f / (float)n;
    vDSP_vsmul(mag.data(), 1, &scale, mag.data(), 1, n / 2);

    const size_t last = n / 2 - 1;
    for (size_t b = 0; b < kBands; ++b) {
        const double f0 = 30 * std::pow(16000.0 / 30, (double)b / kBands), f1 = 30 * std::pow(16000.0 / 30, (double)(b + 1) / kBands);
        const double k0 = f0 * (double)n / rate, k1 = f1 * (double)n / rate;
        float m = 0;
        if (k0 > (double)last) {
            m = 0;
        } else if (k1 - k0 < 1.5) {
            const double k = std::min((k0 + k1) / 2, (double)last);
            const size_t i = (size_t)k;
            const float f = (float)(k - (double)i);
            m = mag[i] * (1 - f) + mag[std::min(i + 1, last)] * f;
        } else {
            for (size_t i = (size_t)k0; i <= std::min((size_t)k1, last); ++i) m = std::max(m, mag[i]);
        }
        const float db = 20 * std::log10(std::max(m, 1e-9f)) + 3 * (float)std::log2(f0 / 1000);
        bands[b] = std::clamp((db + 85) / 80, 0.0f, 1.0f);
    }
    const size_t step = n / LiveSpectrum::kBaseSize, start = n / 2 - kSamples * step / 2;
    for (size_t i = 0; i < kSamples; ++i) {
        float l = 0, r = 0;
        for (size_t k = 0; k < step; ++k) { l += left[start + i * step + k]; r += right[start + i * step + k]; }
        stereo[2 * i] = l / (float)step;
        stereo[2 * i + 1] = r / (float)step;
    }
}

struct Frame {
    std::vector<float> bands = std::vector<float>(kBands, -1.0f), stereo = std::vector<float>(kSamples * 2, -1.0f);
    bool operator==(const Frame& o) const { return bands == o.bands && stereo == o.stereo; }
    // A thousandth of a dB is 1.25e-5
    bool near(const Frame& o) const {
        for (size_t b = 0; b < kBands; ++b) {
            if (!(std::fabs(bands[b] - o.bands[b]) < 6e-5f)) return false;
        }
        return stereo == o.stereo;
    }
};

std::vector<double> noise(size_t count, double level, unsigned seed) {
    std::mt19937 random(seed);
    std::normal_distribution<double> value(0.0, level);
    std::vector<double> out(count);
    for (double& v : out) v = value(random);
    return out;
}

void testSameAsReference() {
    LiveSpectrum spectrum;      // one for all, so every change of rate is seen
    unsigned seed = 0;
    // 44.1 and 48 kHz share a frame length but not their bands
    for (double rate : { 44100.0, 48000.0, 44100.0, 8000.0, 11025.0, 22050.0, 32000.0, 88200.0, 96000.0, 176400.0,
                         192000.0, 352800.0, 384000.0, 768000.0, 48000.0, 1.0, 1e9 }) {
        for (size_t channels : { (size_t)1, (size_t)2, (size_t)6 }) {
            for (double level : { 0.0, 1e-6, 0.1, 20.0 }) {
                TEST_CASE(std::to_string((long long)rate) + " Hz, " + std::to_string(channels) + " channels, level "
                          + std::to_string(level));
                const size_t n = LiveSpectrum::frameCount(rate);
                const std::vector<double> pcm = noise(n * channels, level, ++seed);
                for (size_t frames : { n, n / 3, (size_t)1 }) {
                    Frame got, want;
                    CHECK(spectrum.compute(pcm.data(), frames, channels, rate, got.bands.data(), got.stereo.data()), "computes");
                    reference(pcm.data(), frames, channels, rate, want.bands.data(), want.stereo.data());
                    CHECK(got.near(want), "the plain formula");
                }
            }
        }
    }
}

void testOddInput() {
    TEST_CASE("odd input");
    LiveSpectrum spectrum;
    Frame got, want;
    std::vector<double> pcm = noise(4096 * 2, 0.1, 7);
    pcm[10] = std::numeric_limits<double>::quiet_NaN();
    pcm[4001] = std::numeric_limits<double>::infinity();
    pcm[5000] = -1e300;
    CHECK(spectrum.compute(pcm.data(), 4096, 2, 44100.0, got.bands.data(), got.stereo.data()), "computes");
    reference(pcm.data(), 4096, 2, 44100.0, want.bands.data(), want.stereo.data());
    CHECK(got.near(want), "samples that aren't numbers");
    // More frames than wanted: the first ones
    pcm.resize(9000 * 2, 0.5);
    CHECK(spectrum.compute(pcm.data(), 9000, 2, 44100.0, want.bands.data(), want.stereo.data()) && got == want, "too many frames");

    const Frame before = got;
    const double nan = std::numeric_limits<double>::quiet_NaN();
    CHECK(!spectrum.compute((const double*)nullptr, 4096, 2, 44100.0, got.bands.data(), got.stereo.data())
          && !spectrum.compute(pcm.data(), 0, 2, 44100.0, got.bands.data(), got.stereo.data())
          && !spectrum.compute(pcm.data(), 4096, 0, 44100.0, got.bands.data(), got.stereo.data())
          && !spectrum.compute(pcm.data(), 4096, 2, 0.0, got.bands.data(), got.stereo.data())
          && !spectrum.compute(pcm.data(), 4096, 2, nan, got.bands.data(), got.stereo.data()), "nothing to work from");
    CHECK(got == before, "and the buffers keep what they hold");
}

}  // namespace

int main() {
    testSameAsReference();
    testOddInput();
    return testsupport::summarize("LiveSpectrumVdsp");
}
