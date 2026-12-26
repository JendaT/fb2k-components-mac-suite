//
//  FeatureTrack.h
//  foo_wave_seekbar_mac
//
//  Twelve seconds of a made-up track, from a formula alone: clicks at 125 BPM
//  over a chord that changes in the middle. fixtures/features-2.3.0.bin holds
//  what version 2.3.0 stored of it.
//

#pragma once

#include <cmath>
#include <cstddef>
#include <cstdint>
#include <vector>

namespace featuretrack {

constexpr uint32_t kRate = 11025;
constexpr double kSeconds = 12.0;

inline std::vector<float> samples() {       // stereo
    constexpr double kTurn = 6.283185307179586;
    std::vector<float> pcm(static_cast<size_t>(kRate * kSeconds) * 2);
    for (size_t i = 0; i < pcm.size() / 2; ++i) {
        const double t = static_cast<double>(i) / kRate, since = std::fmod(t + 0.28, 0.48);
        const double root = t < kSeconds / 2 ? 220.0 : 293.66;
        const double chord = std::sin(kTurn * root * t) + 0.5 * std::sin(kTurn * root * 1.5 * t);
        const double click = std::exp(-since * 50.0) * std::sin(kTurn * 1800.0 * since);
        pcm[i * 2] = static_cast<float>(0.2 * chord + 0.6 * click);
        pcm[i * 2 + 1] = static_cast<float>(0.12 * chord + 0.6 * click);
    }
    return pcm;
}

}  // namespace featuretrack
