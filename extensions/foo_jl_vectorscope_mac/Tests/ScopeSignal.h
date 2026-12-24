//
//  ScopeSignal.h
//  foo_jl_vectorscope_mac
//
//  The audio behind the reference data in fixtures/. Built from integers, so
//  it is the same on every machine: changing it means recording again.
//

#pragma once

#include <cstdint>

constexpr int kSignalRate = 48000;

struct StereoSample { float left, right; };

// Triangle wave of `period` samples, -1..1.
inline float signalTriangle(int64_t n, int64_t period) {
    const int64_t p = ((n % period) + period) % period;
    const int64_t up = p * 4 < period * 2 ? p * 4 - period : period * 3 - p * 4;
    return (float)up / (float)period;
}

// -1..1, no memory of the sample before.
inline float signalNoise(int64_t n) {
    uint32_t x = (uint32_t)n * 2654435761u + 12345u;
    x ^= x >> 15;
    x *= 2246822519u;
    x ^= x >> 13;
    return (float)(int32_t)((x >> 8) & 0xFFFF) / 32768.0f - 1.0f;
}

// A mono bass, a wide middle leaning left, an out-of-phase top and a little
// noise that differs between the channels.
inline StereoSample signalAt(int64_t n) {
    const float bass = 0.25f * signalTriangle(n, 640);
    const float middle = signalTriangle(n, 60);
    const float late = signalTriangle(n + 11, 60);
    const float top = 0.0625f * signalTriangle(n, 8);
    return { bass + 0.1875f * middle + top + 0.015625f * signalNoise(2 * n),
             bass + 0.125f * late - top + 0.015625f * signalNoise(2 * n + 1) };
}
