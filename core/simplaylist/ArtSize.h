//
//  ArtSize.h
//  foo_simplaylist_mac
//
//  What size a cover is decoded to in memory, the key it's held under at that size, and when a panel whose
//  size is changing may ask for it. A panel draws its covers at one size, so a cover is decoded to exactly the
//  device pixels it's drawn at: resampled once from the store's copy, then drawn 1:1. The store's copy is the
//  most there is to give, so a cover drawn larger than that is drawn up.
//
//  No I/O and no SDK.
//

#pragma once

#include "common/Numbers.h"

#include <algorithm>
#include <cmath>
#include <cstdint>
#include <iterator>
#include <limits>
#include <optional>
#include <string>
#include <string_view>
#include <vector>

JL_COMPONENT_BEGIN(simplaylist)
namespace art {

// The smallest a panel draws a cover is 32 pt, which is this at 1x.
inline constexpr int kArtMinPixels = 32;
// What the store holds of a cover.
inline constexpr int kArtMaxPixels = 512;

// The device pixels this many points cover at this backing scale. A view with no window has a scale of
// 0, which counts as 1.
inline double artDrawnPixels(double points, double scale) {
    return std::round(points * (scale > 0 ? scale : 1.0));
}

// What a cover is decoded to for a panel drawing it at this many points.
inline int artDecodePixels(double points, double scale) {
    const double drawn = artDrawnPixels(points, scale);
    if (!(drawn > kArtMinPixels)) return kArtMinPixels;
    if (!(drawn < kArtMaxPixels)) return kArtMaxPixels;
    return static_cast<int>(drawn);
}

// A coordinate in the view, moved to the nearest device pixel of its layer. Away from one, a 1:1 draw
// resamples every pixel it has.
inline double artOnWholePixels(double coordinate, double scale) {
    const double pixelsPerPoint = scale > 0 ? scale : 1.0;
    return std::round(coordinate * pixelsPerPoint) / pixelsPerPoint;
}

// What a cover keeps from the group column's edge when the column has room for that.
inline constexpr double kArtColumnGap = 6;

// Where a cover of this side goes across a group column: centred, or at the gap if that would take it
// nearer the edge, which is how a cover wider than its column runs on past the right of it.
inline double artColumnX(double columnWidth, double side) {
    return std::max((columnWidth - side) / 2, kArtColumnGap);
}

// How far across the view art can reach, for the largest side a cover is drawn at: the column, or further
// for a cover wider than that, with a point for the moves to whole pixels of its corner and of its side.
inline double artColumnReach(double columnWidth, double largestSide) {
    return std::max(columnWidth, artColumnX(columnWidth, largestSide) + largestSide + 1);
}

// A cover at a size: which cover (artStoreKey in ArtStore.h), a #, and the pixels. What's known about
// missing art goes by the cover alone, as a track with no art has none at any size.
inline std::string artSizeKey(std::string_view cover, int pixels) {
    std::string key(cover);
    key.push_back('#');
    key.append(std::to_string(pixels));
    return key;
}

// A cover can hold a # of its own, so a key is read from its last one.
inline std::string_view artKeyCover(std::string_view key) {
    const size_t mark = key.rfind('#');
    return mark == std::string_view::npos ? key : key.substr(0, mark);
}

// Keys come from artSizeKey. One that doesn't read as that gets the largest size, which costs memory
// where a wrong small size would cost the picture.
inline int artKeyPixels(std::string_view key) {
    const size_t mark = key.rfind('#');
    if (mark == std::string_view::npos) return kArtMaxPixels;
    const std::optional<int64_t> pixels = jl::num::parseInt(key.substr(mark + 1));
    if (!pixels || *pixels <= 0 || *pixels > std::numeric_limits<int>::max()) return kArtMaxPixels;
    return (int)*pixels;
}

// Keeps a list of the sizes covers have been decoded to, smallest first. Every size in memory is on it,
// which is what makes a walk over it reach all of a cover's images. A size stays on it after its images
// have aged out, so it never has to be worked out which it can lose. It's only as long as the sizes a
// panel has held long enough to ask, and there are only so many from kArtMinPixels to kArtMaxPixels.
inline void artAddSize(std::vector<int> &sizes, int pixels) {
    const auto place = std::lower_bound(sizes.begin(), sizes.end(), pixels);
    if (place == sizes.end() || *place != pixels) sizes.insert(place, pixels);
}

// Where to look for the same cover at another size while the wanted one comes: larger first, nearest
// first, as scaling down loses nothing, then smaller, nearest first. sizes is smallest first.
inline std::vector<int> artStandInSizes(const std::vector<int> &sizes, int wanted) {
    std::vector<int> order;
    order.reserve(sizes.size());
    const auto above = std::upper_bound(sizes.begin(), sizes.end(), wanted);
    order.insert(order.end(), above, sizes.end());
    for (auto size = std::make_reverse_iterator(std::lower_bound(sizes.begin(), sizes.end(), wanted)); size != sizes.rend(); ++size) {
        order.push_back(*size);
    }
    return order;
}

// When a panel may ask for art at its size. With decoding by the pixel, every step of the Album Art Size
// slider is a size of its own, and asking at each would read every cover in view at sizes nobody stays at.
// So a size asks once it has held for this long, with what's held at any other size standing in until then.
// A panel's first size has nothing to stand in and no steps before it, so that one asks at once.
class ArtSizeHold {
public:
    static constexpr double kHoldSeconds = 0.150;

    // A draw at this size. How many seconds are left before it may ask, or 0 if it may ask now. now only
    // goes forward.
    double draw(int pixels, double now) {
        if (m_pixels == 0) {
            m_pixels = pixels;
            return 0;
        }
        if (pixels != m_pixels) {
            m_pixels = pixels;
            m_since = now;
            m_holding = true;
        }
        if (!m_holding) return 0;
        const double left = m_since + kHoldSeconds - now;
        if (left > 0) return left;
        m_holding = false;
        return 0;
    }

    bool holding() const { return m_holding; }

private:
    int m_pixels = 0;  // 0 until the first draw
    double m_since = 0;
    bool m_holding = false;
};

}  // namespace art
JL_COMPONENT_END
