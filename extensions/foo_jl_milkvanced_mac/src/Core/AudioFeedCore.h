//
//  AudioFeedCore.h
//  foo_jl_milkvanced_mac
//
//  Interleaved PCM -> interleaved stereo float for projectM (no SDK).
//

#pragma once

#include <cstddef>
#include <vector>

namespace milk {

// mono duplicated; >2 channels: L = mean of even-index channels, R = mean of odd-index; clamped to [-1, 1].
inline void downmixToStereo(const float *in, size_t frames, unsigned channels, std::vector<float> &out) {
    out.clear();
    if (!in || frames == 0 || channels == 0) return;
    out.resize(frames * 2);
    auto clamp = [](float v) { if (v != v) return 0.0f; return v > 1.0f ? 1.0f : (v < -1.0f ? -1.0f : v); };
    for (size_t f = 0; f < frames; f++) {
        const float *s = in + f * channels;
        float l, r;
        if (channels == 1) {
            l = r = s[0];
        } else if (channels == 2) {
            l = s[0]; r = s[1];
        } else {
            float sl = 0, sr = 0; unsigned nl = 0, nr = 0;
            for (unsigned c = 0; c < channels; c++) {
                if (c % 2 == 0) { sl += s[c]; nl++; } else { sr += s[c]; nr++; }
            }
            l = sl / (float)nl; r = sr / (float)nr;
        }
        out[f * 2] = clamp(l);
        out[f * 2 + 1] = clamp(r);
    }
}

} // namespace milk
