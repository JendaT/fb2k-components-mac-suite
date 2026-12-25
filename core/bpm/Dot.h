//
//  Dot.h
//  core/bpm
//

#pragma once

#include "common/Base.h"

#include <cstddef>
#include <cstring>

JL_COMPONENT_BEGIN(bpm)

// Four floats that the compiler keeps in one register. With a plain array of
// running sums, clang at -Os reads and writes them in memory at every step, at
// more than twice the time.
using FourFloats = float __attribute__((vector_size(16)));

inline FourFloats fourAt(const float *p) {
    FourFloats v;
    std::memcpy(&v, p, sizeof v);
    return v;
}

// The sum of a[i] * b[i]. Sixteen running sums: a compiler may not reorder a
// single one, which would leave it unable to use vector instructions.
inline float dot(const float *a, const float *b, size_t count) {
    FourFloats s0{}, s1{}, s2{}, s3{};
    size_t i = 0;
    for (; i + 16 <= count; i += 16) {
        s0 += fourAt(a + i) * fourAt(b + i);
        s1 += fourAt(a + i + 4) * fourAt(b + i + 4);
        s2 += fourAt(a + i + 8) * fourAt(b + i + 8);
        s3 += fourAt(a + i + 12) * fourAt(b + i + 12);
    }
    s0 += s2;
    s1 += s3;
    s0 += s1;
    float sum = (s0[0] + s0[2]) + (s0[1] + s0[3]);
    for (; i < count; i++) sum += a[i] * b[i];
    return sum;
}

JL_COMPONENT_END
