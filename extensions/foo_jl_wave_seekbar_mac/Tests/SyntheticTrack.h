//
//  SyntheticTrack.h
//  foo_wave_seekbar_mac
//
//  A track made of integers alone, so every compiler and platform makes the
//  same samples: the recorded analysis in Tests/fixtures/reference is of
//  this one. Silence, a fade in, a beat with bass and noise that differs
//  between the channels, a passage over full scale, a quiet one, a fade out.
//

#pragma once

#include <algorithm>
#include <cstddef>
#include <cstdint>
#include <cstdlib>
#include <vector>

namespace synthetic {

constexpr uint32_t kSampleRate = 8000;
constexpr uint64_t kFrames = 60 * 8000 + 137;   // the last blocks are partial

// Interleaved stereo
inline std::vector<float> samples() {
    std::vector<float> out;
    out.reserve(kFrames * 2);
    uint32_t noise = 0x1234567u;
    // -256 .. 256 over `period` frames
    auto triangle = [](int64_t n, int64_t period) {
        const int64_t p = n % period;
        return std::abs(p * 1024 / period - 512) - 256;
    };
    for (int64_t n = 0; n < (int64_t)kFrames; ++n) {
        int64_t level = 180;                                                // of 256
        if (n < 40000) level = 0;                                           // 0-5 s
        else if (n < 80000) level = (n - 40000) * 180 / 40000;              // to 10 s
        else if (n >= 240000 && n < 256000) level = 420;                    // 30-32 s: over full scale
        else if (n >= 360000 && n < 400000) level = 24;                     // 45-50 s
        else if (n >= 440000) level = 180 * ((int64_t)kFrames - n) / ((int64_t)kFrames - 440000);
        const int64_t beat = std::max<int64_t>(48, 256 - (n % 4000) * 256 / 3000);   // 120 a minute
        const int64_t bass = triangle(n, 130) * beat / 256;
        const int64_t tone = triangle(n, 18 + (n / 60000) * 2);
        for (int ch = 0; ch < 2; ++ch) {
            noise = noise * 1664525u + 1013904223u;
            const int64_t hiss = (int64_t)(noise >> 23) - 256;
            const int64_t mix = ch == 0 ? bass * 5 + tone * 2 + hiss : bass * 2 + tone + hiss * 2;   // within +-2048
            out.push_back((float)(mix * level) / (2048.0f * 256.0f) * 1.25f);
        }
    }
    return out;
}

}  // namespace synthetic
