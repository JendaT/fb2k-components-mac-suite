//
//  HeroArtSet.h
//  foo_jl_album_art_mac
//
//  The Hero view's images for one track: which one it starts on, how a step
//  moves, and which decoded images it keeps.
//
//  - available holds the artwork types the track has (AlbumArtConfig.h's
//    ArtworkType values) in enum order: Front, Back, Disc, Icon, Artist.
//  - The start is the layout's type= if the track has it, else Front, else
//    the first available.
//  - A step moves by delta and wraps both ways; the slideshow steps +1, which
//    is enum order from the current image.
//  - Decoded images kept: the current one and the next in slideshow order, at
//    most two, so a Hero holds at most two full-size images.
//
//  Pure C++17. Tested by Tests/HeroArtSetTests.mm.
//

#pragma once

#include <cstddef>
#include <vector>

namespace albumart_hero {

inline constexpr int kArtworkFront = 0;

inline size_t heroStartIndex(const std::vector<int>& available, int layoutType) {
    for (size_t i = 0; i < available.size(); ++i) {
        if (available[i] == layoutType) return i;
    }
    for (size_t i = 0; i < available.size(); ++i) {
        if (available[i] == kArtworkFront) return i;
    }
    return 0;
}

inline size_t heroStep(size_t current, size_t count, int delta) {
    if (count == 0) return 0;
    const long long n = static_cast<long long>(count);
    long long next = (static_cast<long long>(current % count) + delta) % n;
    if (next < 0) next += n;
    return static_cast<size_t>(next);
}

inline std::vector<size_t> heroKeepDecoded(size_t current, size_t count) {
    if (count == 0) return {};
    const size_t at = current % count;
    if (count == 1) return {at};
    return {at, heroStep(at, count, 1)};
}

}  // namespace albumart_hero
