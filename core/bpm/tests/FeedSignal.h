//
//  FeedSignal.h
//  core/bpm
//
//  An invented track and a stand-in for the beat network, for
//  TrackFeedTests: a click on every beat, louder on every fourth, over a
//  quiet tone, and a "network" whose logits follow how the log-mel bands
//  rise.
//

#pragma once

#include "bpm/LogMelSpectrogram.h"

#include <cmath>
#include <cstdint>
#include <numbers>
#include <vector>

// Interleaved; the second channel is quieter than the first
inline std::vector<double> clickTrack(double rate, unsigned channels, double seconds, double bpm) {
    const auto frames = static_cast<std::size_t>(rate * seconds);
    std::vector<double> out(frames * channels);
    for (std::size_t i = 0; i < frames; i++) {
        const double t = static_cast<double>(i) / rate, beats = t * bpm / 60.0;
        const double since = (beats - std::floor(beats)) * 60.0 / bpm;
        const double level = static_cast<std::int64_t>(beats) % 4 == 0 ? 0.8 : 0.25;
        const double value = level * std::exp(-since * 60.0) * std::sin(2.0 * std::numbers::pi * 440.0 * since) +
                             0.01 * std::sin(2.0 * std::numbers::pi * 110.0 * t);
        for (unsigned c = 0; c < channels; c++) out[i * channels + c] = value / (1.0 + c);
    }
    return out;
}

inline bool risingBands(const float *input, std::int64_t rows, float *beat, float *downbeat) {
    constexpr std::size_t bands = jl::bpm::kMelBands;
    for (std::int64_t r = 0; r < rows; r++) {
        double rise = 0.0;
        for (std::size_t b = 0; r > 0 && b < 40; b++) {
            const std::size_t at = static_cast<std::size_t>(r) * bands + b;
            rise += static_cast<double>(input[at]) - static_cast<double>(input[at - bands]);
        }
        beat[r] = static_cast<float>(rise / 40.0 - 0.5);
        downbeat[r] = static_cast<float>(rise / 40.0 - 4.2);
    }
    return true;
}
