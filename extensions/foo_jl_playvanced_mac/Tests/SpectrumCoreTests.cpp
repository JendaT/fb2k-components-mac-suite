//
//  SpectrumCoreTests.cpp
//  foo_jl_playvanced_mac
//

#include "../src/Core/SpectrumCore.h"
#include "TestHarness.h"
#include <cmath>
#include <vector>

using namespace pv;

static std::vector<float> sine(double hz, float amp) {
    std::vector<float> w(kFftSamples);
    for (size_t i = 0; i < w.size(); i++) w[i] = amp * (float)std::sin(2.0 * M_PI * hz * (double)i / 44100.0);
    return w;
}

// The band a frequency lands in, from Winamp's warp formula.
static int expectedBand(double hz) {
    double bin = hz / 44100.0 * kFftSamples;
    double bla = 255.0 / std::pow(2.0, 75.0 / 12.0);
    for (int x = 0; x < (int)kBandCount; x++) {
        double lo = (std::pow(2.0, x / 12.0) - 1.0) * bla + 1.0;
        double hi = (std::pow(2.0, (x + 1) / 12.0) - 1.0) * bla + 1.0;
        if (bin >= lo && bin < hi) return x;
    }
    return -1;
}

static int argmax(const Bands &b) {
    int best = 0;
    for (size_t i = 1; i < b.size(); i++) if (b[i] > b[best]) best = (int)i;
    return best;
}

static float luminance(RGB s) {
    return 0.2126f * srgbToLinear(s.r) + 0.7152f * srgbToLinear(s.g) + 0.0722f * srgbToLinear(s.b);
}

int main() {
    std::vector<float> silence(kFftSamples, 0.0f);

    g_context = "silence";
    {
        WideAnalyser a;
        const Bands &l = a.step(silence.data(), 0.0);
        bool allZero = true;
        for (float v : l) if (v != 0.0f) allZero = false;
        CHECK(allZero, "levels zero");
        CHECK(a.settled(), "settled");
    }

    g_context = "sine peak band";
    for (double hz : {1000.0, 5000.0}) {
        WideAnalyser a;
        auto w = sine(hz, 0.5f);
        a.step(w.data(), 0.0);
        int want = expectedBand(hz), got = argmax(a.levels());
        CHECK(want >= 0, "band found");
        CHECK(std::abs(got - want) <= 1, "peak band near expected");
        CHECK(a.levels()[got] > 0.2f, "level audible");
        CHECK(!a.settled(), "not settled");
    }

    g_context = "fall";
    {
        WideAnalyser a;
        auto w = sine(1000.0, 0.5f);
        a.step(w.data(), 0.0);
        int band = argmax(a.levels());
        float before = a.levels()[band];
        a.step(silence.data(), 0.05);
        float after = a.levels()[band];
        CHECK(std::fabs((before - after) - kWideFall * 0.05f) < 1e-4f || after == 0.0f, "falls at WIDE_FALL");
        CHECK(std::fabs(kWideFall - 3.0f) < 0.01f, "WIDE_FALL is 3/s");
        // Keeps falling until rest.
        double t = 0.05;
        for (int i = 0; i < 400; i++) { t += 1.0 / 60.0; a.step(silence.data(), t); }
        CHECK(a.levels()[band] == 0.0f, "level at rest");
        CHECK(a.settled(), "settled after fall");
        // dt clamp: a huge gap counts as 250 ms.
        WideAnalyser b;
        b.step(w.data(), 0.0);
        float lv = b.levels()[band];
        b.step(silence.data(), 1000.0);
        CHECK(std::fabs((lv - b.levels()[band]) - kWideFall * 0.25f) < 1e-4f || b.levels()[band] == 0.0f, "dt clamped");
    }

    g_context = "peak";
    {
        WideAnalyser a;
        auto w = sine(1000.0, 0.5f);
        a.step(w.data(), 0.0);
        int band = argmax(a.levels());
        float top = a.peaks()[band];
        CHECK(top > 0.2f, "peak set");
        double t = 0;
        while (t < 0.30) { t += 0.01; a.step(silence.data(), t); }
        CHECK(a.peaks()[band] == top, "peak holds under 0.35 s");
        while (t < 0.60) { t += 0.01; a.step(silence.data(), t); }
        CHECK(a.peaks()[band] < top, "peak falls after hold");
    }

    g_context = "brightness";
    for (int r = 0; r <= 255; r += 51)
        for (int g = 0; g <= 255; g += 51)
            for (int b = 0; b <= 255; b += 51) {
                RGB c{r / 255.0f, g / 255.0f, b / 255.0f};
                CHECK(luminance(withinBrightness(c, true)) <= 0.35f + 1e-3f, "dark <= 0.35");
                float l = luminance(withinBrightness(c, false));
                CHECK(l >= 0.2f - 1e-3f && l <= 0.4f + 1e-3f, "light in [0.2, 0.4]");
            }

    g_context = "colours";
    {
        std::vector<RGB> cs{{1, 0, 0}, {0, 0, 1}};
        RGB mid = sweep(cs, 0.5f);
        CHECK(std::fabs(mid.r - 0.5f) < 1e-5f && std::fabs(mid.b - 0.5f) < 1e-5f, "sweep midpoint");
        CHECK(sweep(cs, 0.0f).r == 1.0f && sweep(cs, 1.0f).b == 1.0f, "sweep ends");
        // 3 red pixels, 1 blue, 2 grey: red dominant, blue second, grey ignored.
        uint8_t px[] = {200,20,20, 210,30,30, 190,10,10, 20,20,200, 100,100,100, 90,90,90};
        auto hues = coverHues(px, 6);
        CHECK_EQ(hues.size(), 2, "two hue buckets");
        CHECK(hues[0].r > hues[0].b, "red first");
        RGB accent{0.0f, 0.5f, 1.0f};
        CHECK_EQ(visColours({}, accent, true).size(), 2, "fallback two colours");
        CHECK_EQ(visColours(hues, accent, true).size(), 2, "cover colours");
        HSV a = toHSV(accent), rot = toHSV(toRGB({fmodf(a.h + 1.0f / 6.0f, 1.0f), a.s, a.v}));
        CHECK(std::fabs(rot.h - std::fmod(a.h + 1.0f / 6.0f, 1.0f)) < 1e-3f, "hsv roundtrip");
    }

    TEST_MAIN_END();
}
