//
//  TrackFeatureCodec.h
//  foo_wave_seekbar_mac
//
//  TrackFeatures as a cache blob: spectra in 8 bits, curves in 16, the
//  self-similarity left out and computed again. zlib, no foobar2000 SDK.
//

#pragma once

#include "wave_seekbar/TrackFeatures.h"
#include <cstddef>
#include <cstdint>
#include <optional>
#include <vector>

JL_COMPONENT_BEGIN(wave_seekbar)

// Empty when the features aren't valid
std::vector<uint8_t> encodeFeatures(const TrackFeatures& features);

// None for a blob that is damaged or of another version
std::optional<TrackFeatures> decodeFeatures(const uint8_t* data, size_t size);

JL_COMPONENT_END
