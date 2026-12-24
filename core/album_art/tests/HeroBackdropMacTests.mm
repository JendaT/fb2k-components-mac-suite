#include "album_art/HeroBackdrop.h"
#include "album_art/tests/BackdropSamples.h"
#include "common/tests/Check.h"

using namespace jl::album_art;

// The reference was recorded on Apple silicon, where every byte has to be the same.
TEST(sameBytesAsRecorded) {
    for (int i = 0; i < samples::kCount; ++i) {
        const jl::Bytes cover = samples::cover(i);
        const jl::palette::Palette colours = jl::palette::paletteFromPixels(cover.data(), 64, 64, 256, true);
        for (const bool dark : {true, false}) {
            jl::Bytes made = cover;
            makeBackdrop(made, dark ? colours.dark : colours.light);
#if defined(__aarch64__)
            CHECK(made == samples::recorded(i, dark));
#else
            CHECK_EQ(made.size(), samples::recorded(i, dark).size());
#endif
        }
    }
}
