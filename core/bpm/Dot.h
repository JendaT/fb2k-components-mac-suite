//
//  Dot.h
//  foo_jl_bpm_mac
//

#pragma once

#include "common/Base.h"

#include <cstddef>

JL_COMPONENT_BEGIN(bpm)

// The sum of a[i] * b[i]. Sixteen running sums: a compiler may not reorder a
// single one, which would leave it unable to use vector instructions.
inline float dot(const float *a, const float *b, size_t count) {
    constexpr size_t kLanes = 16;
    float lanes[kLanes] = {};
    size_t i = 0;
    for (; i + kLanes <= count; i += kLanes) {
        for (size_t k = 0; k < kLanes; k++) lanes[k] += a[i + k] * b[i + k];
    }
    for (size_t width = kLanes / 2; width > 0; width /= 2) {
        for (size_t k = 0; k < width; k++) lanes[k] += lanes[k + width];
    }
    float sum = lanes[0];
    for (; i < count; i++) sum += a[i] * b[i];
    return sum;
}

JL_COMPONENT_END
