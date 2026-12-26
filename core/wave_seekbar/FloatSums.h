//
//  FloatSums.h
//  foo_wave_seekbar_mac
//
//  Sums, products and extremes of long runs of floats. They are taken in 32
//  lanes that are joined at the end: compilers make vector code of that at any
//  optimisation level, and the result doesn't depend on where the values lie.
//

#pragma once

#include "common/Base.h"
#include <algorithm>
#include <cstddef>

JL_COMPONENT_BEGIN(wave_seekbar)
namespace sums {

constexpr size_t kLanes = 32;

// sum of of(i) for i in [0, n). On arm64 a product of long runs has vDSP_dotpr's last bits.
template <class Of> float over(size_t n, Of of) {
    float lane[kLanes] = {};
    size_t i = 0;
    for (; i + kLanes <= n; i += kLanes) {
        for (size_t k = 0; k < kLanes; ++k) lane[k] += of(i + k);
    }
    float quad[4];
    for (size_t k = 0; k < 4; ++k) {
        quad[k] = ((lane[8 + k] + lane[12 + k]) + (lane[16 + k] + lane[20 + k])) +
                  ((lane[24 + k] + lane[28 + k]) + (lane[4 + k] + lane[k]));
    }
    for (; i + 4 <= n; i += 4) {
        for (size_t k = 0; k < 4; ++k) quad[k] += of(i + k);
    }
    float sum = (quad[0] + quad[1]) + (quad[2] + quad[3]);
    for (; i < n; ++i) sum += of(i);
    return sum;
}

inline float total(const float* a, size_t n) {
    return over(n, [a](size_t i) { return a[i]; });
}
inline float product(const float* a, const float* b, size_t n) {
    return over(n, [a, b](size_t i) { return a[i] * b[i]; });
}
inline float squares(const float* a, size_t n) { return product(a, a, n); }

// The value of the lot that `better` prefers; n > 0
template <class Better> float best(const float* a, size_t n, Better better) {
    float value = a[0];
    size_t i = 0;
    if (n >= kLanes) {
        float lane[kLanes];
        std::copy_n(a, kLanes, lane);
        for (i = kLanes; i + kLanes <= n; i += kLanes) {
            for (size_t k = 0; k < kLanes; ++k) lane[k] = better(a[i + k], lane[k]) ? a[i + k] : lane[k];
        }
        for (float v : lane) value = better(v, value) ? v : value;
    }
    for (; i < n; ++i) value = better(a[i], value) ? a[i] : value;
    return value;
}
inline float highest(const float* a, size_t n) {
    return best(a, n, [](float x, float y) { return x > y; });
}
inline float lowest(const float* a, size_t n) {
    return best(a, n, [](float x, float y) { return x < y; });
}

}  // namespace sums
JL_COMPONENT_END
