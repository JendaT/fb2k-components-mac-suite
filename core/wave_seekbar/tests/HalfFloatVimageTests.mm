//
//  HalfFloatVimageTests.mm
//  foo_wave_seekbar_mac
//
//  Halves of all kinds of floats against vImage's, which version 2.3.0 used.
//

#include "TestSupport.h"
#include "wave_seekbar/HalfFloat.h"

#import <Accelerate/Accelerate.h>
#include <bit>
#include <vector>

int main() {
    TEST_CASE("each 7th of all bit patterns");
    constexpr size_t kCount = 1 << 16;
    std::vector<float> from(kCount);
    std::vector<uint16_t> to(kCount);
    size_t wrong = 0;
    for (uint64_t bits = 0; bits < (1ull << 32);) {
        for (float &f : from) { f = std::bit_cast<float>((uint32_t)bits); bits += 7; }
        vImage_Buffer in = { from.data(), 1, kCount, kCount * 4 }, out = { to.data(), 1, kCount, kCount * 2 };
        if (vImageConvert_PlanarFtoPlanar16F(&in, &out, kvImageNoFlags) != kvImageNoError) { ++wrong; break; }
        for (size_t i = 0; i < kCount; ++i) {
            const uint16_t half = jl::wave_seekbar::halfFloat(from[i]);
            if (from[i] != from[i] ? (half & 0x7C00) != 0x7C00 || !(half & 0x3FF) : half != to[i]) {
                if (++wrong < 5) printf("%a: %04x, vImage %04x\n", from[i], half, to[i]);
            }
        }
    }
    CHECK(wrong == 0, "the same");
    return testsupport::summarize("HalfFloatVimage");
}
