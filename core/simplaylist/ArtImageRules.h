//
//  ArtImageRules.h
//  foo_simplaylist_mac
//
//  The numbers of a cover's pixels: what size it's drawn into for the store and for a panel, whether a draw left
//  anything, and how it's encoded. No I/O and no SDK.
//

#pragma once

#include "common/Geometry.h"
#include "ArtSize.h"
#include "ArtStore.h"

#include <algorithm>
#include <cmath>
#include <cstddef>
#include <cstdint>

JL_COMPONENT_BEGIN(simplaylist)
namespace art {

// What the store holds of a cover, on its longer side. Nothing is decoded larger than this: a cover drawn larger is
// drawn up.
inline constexpr double kArtStorePixels = kArtMaxPixels;

// The largest cover file read. It's read whole, and eight workers can do that at once (kArtLoadSlots.total).
inline constexpr uint64_t kMaxCoverFileBytes = 128 * 1024 * 1024;

// The most pixels a cover may have by its headers: a small damaged or hostile file can ask for gigabytes once it is drawn.
inline constexpr double kArtMaxSourcePixels = 100e6;

// For a panel drawing at this many pixels. Each side is capped on its own, so a cover that isn't square comes out
// stretched to the square every draw stretches it to anyway. Kept in shape, a 2:1 cover at 128 px would be 128 x 64, and
// the draw would blow its short side up. Nothing that keeps a cover's shape reads these images.
inline Size artSizeForPanel(Size source, double pixels) {
    return {std::max(1.0, std::round(std::min(source.w, pixels))), std::max(1.0, std::round(std::min(source.h, pixels)))};
}

// For the store: at most kArtStorePixels on the longer side, in the cover's own shape. A later reader could want that,
// and pixels stretched here couldn't be got back.
inline Size artSizeForStore(Size source) {
    const double scale = std::min(1.0, kArtStorePixels / std::max(source.w, source.h));
    return {std::max(1.0, std::round(source.w * scale)), std::max(1.0, std::round(source.h * scale))};
}

// Four bytes a pixel, with the alpha in the byte alphaAt says.
struct ArtPixels {
    const uint8_t *bytes = nullptr;
    int64_t width = 0, height = 0;
    size_t rowBytes = 0;
    int alphaAt = 3;

    template <typename Test>
    bool any(Test test) const {
        for (int64_t y = 0; y < height; y++) {
            const uint8_t *alpha = bytes + static_cast<size_t>(y) * rowBytes + alphaAt;
            for (int64_t x = 0; x < width; x++, alpha += 4) {
                if (test(*alpha)) return true;
            }
        }
        return false;
    }
};

// Whether a draw left any mark. A source cut short can report its size and then draw nothing at all, with no error
// anywhere: a PNG cut in its first data chunk, a JPEG cut just after its headers. A cover is never wholly clear, and this
// stops at its first pixel with anything in it.
inline bool artDrewAnything(const ArtPixels &pixels) {
    return pixels.bytes && pixels.any([](uint8_t alpha) { return alpha != 0; });
}

inline bool artIsOpaque(const ArtPixels &pixels) {
    return pixels.bytes && !pixels.any([](uint8_t alpha) { return alpha != 255; });
}

// JPEG at this quality, or PNG if any pixel isn't opaque.
inline constexpr double kArtJpegQuality = 0.9;
inline ArtKind artKindFor(bool opaque) { return opaque ? ArtKind::Jpeg : ArtKind::Png; }

// What a decoded cover takes in memory: 64 KB at the default size and about 1 MB at the largest.
inline size_t artImageBytes(size_t width, size_t height) { return width * height * 4; }

}  // namespace art
JL_COMPONENT_END
