//
//  TrackFeatures.h
//  foo_wave_seekbar_mac
//
//  What the GPU designs know about a track: the tables their shaders read.
//  Plain data, no foobar2000 SDK or Cocoa. The layout is the shaders' contract
//  (docs/GPU-RENDERERS.md); rows and columns are stored row by row.
//

#pragma once

#include "common/Base.h"
#include <cstddef>
#include <cstdint>
#include <memory>
#include <vector>

JL_COMPONENT_BEGIN(wave_seekbar)

constexpr size_t kTrackColumns = 4096;
constexpr size_t kTrackRows = 8;          // rgba each
constexpr size_t kSpecBands = 128;        // 30 Hz to 16 kHz, log
constexpr size_t kSsmSize = 512;
constexpr size_t kChromaBands = 12;
constexpr size_t kFineBands = 64;
constexpr size_t kMaxSegments = 64;
constexpr double kFineRate = 60.0;        // analysed at; longer tracks are pooled
constexpr size_t kMaxFineFrames = 108000;
constexpr double kMinTrackSeconds = 2.0;  // no features below

struct TrackFeatures {
    double duration = 0.0;                // seconds, as decoded
    double bpm = 120.0;
    double beatOffset = 0.0;              // seconds of a beat
    double fineRate = kFineRate;          // of the tables below: 60, 30, 15...
    size_t fineCount = 0;
    size_t segmentCount = 0;
    std::vector<float> track;             // kTrackRows * kTrackColumns * 4
    std::vector<float> spec;              // kSpecBands * kTrackColumns, 0..1
    std::vector<float> chroma;            // kChromaBands * kTrackColumns, 0..1
    std::vector<float> ssm;               // kSsmSize * kSsmSize, 0..1
    std::vector<float> fineFeat;          // fineCount * 4: bass, mid, high, onset
    std::vector<uint8_t> fineSpec;        // fineCount * kFineBands, 0..255 for 0..1
    std::vector<float> segments;          // kMaxSegments * 4: start, end, kind, energy

    bool isValid() const {
        return duration >= kMinTrackSeconds && fineCount >= 2 && fineRate > 0.0 && segmentCount <= kMaxSegments &&
               track.size() == kTrackRows * kTrackColumns * 4 && spec.size() == kSpecBands * kTrackColumns &&
               chroma.size() == kChromaBands * kTrackColumns && ssm.size() == kSsmSize * kSsmSize &&
               fineFeat.size() == fineCount * 4 && fineSpec.size() == fineCount * kFineBands &&
               segments.size() == kMaxSegments * 4;
    }
};
using FeaturesPtr = std::shared_ptr<const TrackFeatures>;

JL_COMPONENT_END
