//
//  SpectrumCore.h
//  foo_jl_playvanced_mac
//
//  Pure C++ port of spotifast's player-bar spectrum: Winamp's 512-point FFT,
//  its 75 semitone bands, the "wide" analyser (smooth falls, peak caps), and
//  the colour helpers that keep bars readable behind the bar's text.
//  No SDK, no Cocoa.
//

#pragma once

#include <array>
#include <cstddef>
#include <cstdint>
#include <vector>

namespace pv {

constexpr size_t kFftSamples = 512;
constexpr size_t kSpectrumBins = kFftSamples / 2;
constexpr size_t kBandCount = 75;
constexpr float kMaxHeight = 15.0f;
constexpr float kWideFall = (12.0f / 16.0f) / kMaxHeight / 0.016667f;   // heights per second
constexpr float kPeakHold = 0.35f;
constexpr float kPeakGravity = 2.4f;
constexpr float kChannelSum = 2.0f;
constexpr double kMaxStepSeconds = 0.25;
constexpr double kFirstStepSeconds = 0.016667;

using Bands = std::array<float, kBandCount>;

// Winamp's bands from a 256-bin magnitude spectrum (each band clipped at 255).
Bands bands(const std::array<float, kSpectrumBins> &spectrum);

class Fft {
public:
    Fft();
    // wave: kFftSamples floats; out: kSpectrumBins magnitudes (Hann window, x0.5).
    void spectrum(const float *wave, float *out);
private:
    std::vector<size_t> m_bitReversed;
    std::vector<float> m_envelope;
    std::vector<std::pair<float, float>> m_twiddles;
    std::vector<float> m_real, m_imag;
};

class WideAnalyser {
public:
    WideAnalyser();
    // mono512: kFftSamples mono samples in -1..1. nowSeconds: any monotonic clock.
    const Bands &step(const float *mono512, double nowSeconds);
    const Bands &levels() const { return m_levels; }
    const Bands &peaks() const { return m_peaks; }
    bool settled() const;
    void reset();
private:
    Fft m_fft;
    std::array<float, kFftSamples> m_wave;
    std::array<float, kSpectrumBins> m_spectrum;
    Bands m_levels, m_peaks, m_held, m_speed;
    bool m_hasLast = false;
    double m_last = 0;
};

// ---- Colour (RGB floats 0..1; sRGB unless noted, as egui's Color32) ----

struct RGB { float r = 0, g = 0, b = 0; };
struct HSV { float h = 0, s = 0, v = 0; };   // h 0..1, computed on sRGB values

float srgbToLinear(float c);
float linearToSrgb(float c);
HSV toHSV(RGB c);
RGB toRGB(HSV c);

// Colour `t` (0..1) of the way along `colours`, lerped in sRGB; black if empty.
RGB sweep(const std::vector<RGB> &colours, float t);

// Keeps hue, moves relative luminance into the band the theme's text reads on:
// <= 0.35 dark; [0.2, 0.4] light.
RGB withinBrightness(RGB srgb, bool dark);

// Up to 4 most populated hue buckets (12 buckets) of RGB8 pixels (3 bytes each,
// pixels with S >= 0.25 and V >= 0.15 only), bucket mean colour, dominant first.
std::vector<RGB> coverHues(const uint8_t *rgb, size_t pixelCount);

// Final bass-to-treble colours: cover hues made vivid (S >= 0.55, V = 1) and kept
// within brightness; with no hues, accent for bass and accent rotated 60 degrees.
std::vector<RGB> visColours(const std::vector<RGB> &coverHues, RGB accent, bool dark);

}  // namespace pv
