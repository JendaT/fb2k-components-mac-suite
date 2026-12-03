//
//  SpectrumCore.cpp
//  foo_jl_playvanced_mac
//

#include "SpectrumCore.h"
#include <algorithm>
#include <cmath>

namespace pv {

namespace {
constexpr float kTau = 6.28318530717958647692f;
constexpr float kSpecScale = 0.5f;
}

// ---- FFT ----

Fft::Fft() : m_real(kFftSamples, 0.0f), m_imag(kFftSamples, 0.0f) {
    const size_t n = kFftSamples;
    m_bitReversed.resize(n);
    for (size_t i = 0; i < n; i++) m_bitReversed[i] = i;
    size_t j = 0;
    for (size_t i = 0; i < n; i++) {
        if (j > i) std::swap(m_bitReversed[i], m_bitReversed[j]);
        size_t m = n >> 1;
        while (m >= 1 && j >= m) { j -= m; m >>= 1; }
        j += m;
    }
    m_envelope.resize(n);
    for (size_t i = 0; i < n; i++) {
        float phase = (float)i / (float)n * kTau;
        m_envelope[i] = 0.5f + 0.5f * std::sin(phase - kTau / 4.0f);
    }
    for (size_t size = 2; size <= n; size <<= 1) {
        float theta = -kTau / (float)size;
        m_twiddles.emplace_back(std::cos(theta), std::sin(theta));
    }
}

void Fft::spectrum(const float *wave, float *out) {
    const size_t n = kFftSamples;
    for (size_t i = 0; i < n; i++) {
        size_t from = m_bitReversed[i];
        m_real[i] = wave[from] * m_envelope[from];
        m_imag[i] = 0.0f;
    }
    size_t stage = 0;
    for (size_t size = 2; size <= n; size <<= 1, stage++) {
        float wpr = m_twiddles[stage].first, wpi = m_twiddles[stage].second;
        float wr = 1.0f, wi = 0.0f;
        size_t half = size >> 1;
        for (size_t m = 0; m < half; m++) {
            for (size_t i = m; i < n; i += size) {
                size_t j = i + half;
                float tr = wr * m_real[j] - wi * m_imag[j];
                float ti = wr * m_imag[j] + wi * m_real[j];
                m_real[j] = m_real[i] - tr;
                m_imag[j] = m_imag[i] - ti;
                m_real[i] += tr;
                m_imag[i] += ti;
            }
            float previous = wr;
            wr = wr * wpr - wi * wpi;
            wi = wi * wpr + previous * wpi;
        }
    }
    for (size_t i = 0; i < kSpectrumBins; i++)
        out[i] = std::sqrt(m_real[i] * m_real[i] + m_imag[i] * m_imag[i]) * kSpecScale;
}

// ---- Bands ----

Bands bands(const std::array<float, kSpectrumBins> &spectrum) {
    const float bla = 255.0f / std::pow(2.0f, 75.0f / 12.0f);
    auto warp = [&](float x) { return (std::pow(2.0f, x / 12.0f) - 1.0f) * bla; };
    auto sample = [&](size_t i) { return i < kSpectrumBins ? spectrum[i] : 0.0f; };
    auto hermite = [](float x, float y0, float y1, float y2, float y3) {
        float c1 = 0.5f * (y2 - y0);
        float c3 = 1.5f * (y1 - y2) + 0.5f * (y3 - y0);
        float c2 = y0 - y1 + c1 - c3;
        return ((c3 * x + c2) * x + c1) * x + y1;
    };
    Bands columns{};
    float next = warp(0.0f) + 1.0f;
    for (size_t x = 0; x < kBandCount; x++) {
        float low = next;
        next = warp((float)x + 1.0f) + 1.0f;
        float value = 0.0f;
        size_t bin = (size_t)std::floor(low);
        size_t end = std::min((size_t)std::floor(next), kSpectrumBins - 1);
        float fraction = low;
        float mult = ((float)bin + 1.0f) - low;
        bool herm = true;
        for (;;) {
            if (bin == end) { mult = next - fraction; herm = true; }
            if (herm) {
                value += hermite(fraction - (float)bin,
                                 sample(bin == 0 ? 0 : bin - 1), sample(bin),
                                 sample(bin + 1), sample(bin + 2)) * mult;
            } else {
                value += sample(bin);
            }
            herm = false;
            bin++;
            if (bin > end) break;
            fraction = (float)bin;
        }
        columns[x] = std::min(value, 255.0f);
    }
    return columns;
}

// ---- WideAnalyser ----

WideAnalyser::WideAnalyser() { reset(); }

void WideAnalyser::reset() {
    m_wave.fill(0.0f);
    m_spectrum.fill(0.0f);
    m_levels.fill(0.0f);
    m_peaks.fill(0.0f);
    m_held.fill(0.0f);
    m_speed.fill(0.0f);
    m_hasLast = false;
    m_last = 0;
}

const Bands &WideAnalyser::step(const float *mono512, double nowSeconds) {
    double dt = m_hasLast ? std::max(0.0, nowSeconds - m_last) : kFirstStepSeconds;
    float elapsed = (float)std::min(dt, kMaxStepSeconds);
    m_last = nowSeconds;
    m_hasLast = true;

    for (size_t i = 0; i < kFftSamples; i++) m_wave[i] = mono512[i] * kChannelSum;
    m_fft.spectrum(m_wave.data(), m_spectrum.data());
    Bands columns = bands(m_spectrum);
    for (size_t i = 0; i < kBandCount; i++) {
        float target = std::min(columns[i], kMaxHeight) / kMaxHeight;
        float level = std::max(m_levels[i] - kWideFall * elapsed, target);
        if (level < 0.01f) level = 0.0f;
        m_levels[i] = level;
    }
    for (size_t i = 0; i < kBandCount; i++) {
        float level = m_levels[i];
        if (level >= m_peaks[i]) {
            m_peaks[i] = level;
            m_held[i] = 0.0f;
            m_speed[i] = 0.0f;
        } else if (m_held[i] < kPeakHold) {
            m_held[i] += elapsed;
        } else {
            m_speed[i] += kPeakGravity * elapsed;
            m_peaks[i] = std::max(m_peaks[i] - m_speed[i] * elapsed, level);
        }
        if (m_peaks[i] < 0.01f) m_peaks[i] = 0.0f;
    }
    return m_levels;
}

bool WideAnalyser::settled() const {
    for (size_t i = 0; i < kBandCount; i++)
        if (m_levels[i] != 0.0f || m_peaks[i] != 0.0f) return false;
    return true;
}

// ---- Colour ----

float srgbToLinear(float c) {
    return c <= 0.04045f ? c / 12.92f : std::pow((c + 0.055f) / 1.055f, 2.4f);
}

float linearToSrgb(float c) {
    c = std::min(std::max(c, 0.0f), 1.0f);
    return c <= 0.0031308f ? c * 12.92f : 1.055f * std::pow(c, 1.0f / 2.4f) - 0.055f;
}

HSV toHSV(RGB c) {
    float mx = std::max({c.r, c.g, c.b}), mn = std::min({c.r, c.g, c.b});
    float d = mx - mn;
    HSV o;
    o.v = mx;
    o.s = mx > 0 ? d / mx : 0;
    if (d <= 0) { o.h = 0; return o; }
    float h;
    if (mx == c.r) h = std::fmod((c.g - c.b) / d, 6.0f);
    else if (mx == c.g) h = (c.b - c.r) / d + 2.0f;
    else h = (c.r - c.g) / d + 4.0f;
    if (h < 0) h += 6.0f;
    o.h = h / 6.0f;
    return o;
}

RGB toRGB(HSV c) {
    float h = (c.h - std::floor(c.h)) * 6.0f;
    float chroma = c.v * c.s;
    float x = chroma * (1.0f - std::fabs(std::fmod(h, 2.0f) - 1.0f));
    float r = 0, g = 0, b = 0;
    int sector = (int)h;
    switch (sector) {
        case 0: r = chroma; g = x; break;
        case 1: r = x; g = chroma; break;
        case 2: g = chroma; b = x; break;
        case 3: g = x; b = chroma; break;
        case 4: r = x; b = chroma; break;
        default: r = chroma; b = x; break;
    }
    float m = c.v - chroma;
    return {r + m, g + m, b + m};
}

RGB sweep(const std::vector<RGB> &colours, float t) {
    if (colours.empty()) return {};
    size_t last = colours.size() - 1;
    if (last == 0) return colours[0];
    float place = std::min(std::max(t, 0.0f), 1.0f) * (float)last;
    size_t index = std::min((size_t)place, last - 1);
    float f = place - (float)index;
    const RGB &a = colours[index], &b = colours[index + 1];
    return {a.r + (b.r - a.r) * f, a.g + (b.g - a.g) * f, a.b + (b.b - a.b) * f};
}

RGB withinBrightness(RGB srgb, bool dark) {
    constexpr float kDarkCeiling = 0.35f, kLightFloor = 0.2f, kLightCeiling = 0.4f;
    float r = srgbToLinear(srgb.r), g = srgbToLinear(srgb.g), b = srgbToLinear(srgb.b);
    float lum = 0.2126f * r + 0.7152f * g + 0.0722f * b;
    float ceiling = dark ? kDarkCeiling : kLightCeiling;
    if (lum > ceiling) {
        float k = ceiling / lum;
        r *= k; g *= k; b *= k;
    } else if (!dark && lum < kLightFloor) {
        float toward = (kLightFloor - lum) / std::max(1.0f - lum, 1.1920929e-7f);
        r += (1.0f - r) * toward;
        g += (1.0f - g) * toward;
        b += (1.0f - b) * toward;
    }
    return {linearToSrgb(r), linearToSrgb(g), linearToSrgb(b)};
}

std::vector<RGB> coverHues(const uint8_t *rgb, size_t pixelCount) {
    constexpr int kBuckets = 12;
    struct Acc { double r = 0, g = 0, b = 0; size_t n = 0; };
    Acc acc[kBuckets];
    for (size_t i = 0; i < pixelCount; i++) {
        RGB c{rgb[i * 3] / 255.0f, rgb[i * 3 + 1] / 255.0f, rgb[i * 3 + 2] / 255.0f};
        HSV h = toHSV(c);
        if (h.s < 0.25f || h.v < 0.15f) continue;
        int bucket = std::min((int)(h.h * kBuckets), kBuckets - 1);
        acc[bucket].r += c.r; acc[bucket].g += c.g; acc[bucket].b += c.b; acc[bucket].n++;
    }
    std::vector<int> order;
    for (int i = 0; i < kBuckets; i++) if (acc[i].n) order.push_back(i);
    std::stable_sort(order.begin(), order.end(), [&](int a, int b) { return acc[a].n > acc[b].n; });
    if (order.size() > 4) order.resize(4);
    std::vector<RGB> out;
    for (int i : order) {
        double n = (double)acc[i].n;
        out.push_back({(float)(acc[i].r / n), (float)(acc[i].g / n), (float)(acc[i].b / n)});
    }
    return out;
}

std::vector<RGB> visColours(const std::vector<RGB> &hues, RGB accent, bool dark) {
    auto keep = [&](RGB c, float hueShift) {
        HSV h = toHSV(c);
        h.h = h.h + hueShift;
        h.h -= std::floor(h.h);
        h.s = std::max(h.s, 0.55f);
        h.v = 1.0f;
        return withinBrightness(toRGB(h), dark);
    };
    std::vector<RGB> out;
    if (!hues.empty()) {
        for (const RGB &c : hues) out.push_back(keep(c, 0.0f));
    } else {
        out.push_back(keep(accent, 0.0f));
        out.push_back(keep(accent, 1.0f / 6.0f));
    }
    return out;
}

}  // namespace pv
