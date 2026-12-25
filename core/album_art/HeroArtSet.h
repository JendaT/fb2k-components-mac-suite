//
//  HeroArtSet.h
//
//  The Hero view's images for one track: which one it starts on, how a step
//  moves, and which decoded images it keeps.
//
//  - available holds the artwork types the track has (ArtworkType.h's
//    values) in enum order: Front, Back, Disc, Icon, Artist.
//  - The start is the layout's type= if the track has it, else Front, else
//    the first available.
//  - A step moves by delta and wraps both ways; the slideshow steps +1, which
//    is enum order from the current image.
//  - Decoded images kept: the current one and the next in slideshow order, at
//    most two, so a Hero holds at most two full-size images.
//  - A decode lands only in the art set whose bytes it read (HeroDecodeTicket).
//  - One fetch's order (heroFetchInOrder): which image comes first, which one
//    the palette comes from, and that one broken type never hides the others.
//    HeroReport passes on what it emits, and tells the rest if it ends early.
//
//  Tested by tests/HeroArtSetTests.cpp.
//

#pragma once

#include "common/Base.h"

#include <algorithm>
#include <cstddef>
#include <cstdint>
#include <functional>
#include <utility>
#include <vector>

JL_COMPONENT_BEGIN(album_art)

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

// A decode asked for on main. It reads the bytes of the art set shown then (a
// track's images, from one start image landing to the next), so it may land
// only while that art set is still the one shown and no fetch or stop has come
// since (the generation). A decode asked for while a new track's fetch is out
// reads the previous track's bytes: once the new start image lands, its result
// must never be stored as the new track's image, nor remove one of its types.
struct HeroDecodeTicket {
    uint64_t generation = 0;
    uint64_t artSet = 0;
};

inline bool heroDecodeLands(const HeroDecodeTicket& asked, uint64_t generation, uint64_t artSet) {
    return asked.generation == generation && asked.artSet == artSet;
}

// One Hero fetch, in order, with the host calls passed in (fb2k/ArtFetch.cpp
// gives the SDK's; the tests give fakes). Types are 0 ..< typeCount.
// - has(type) -> bool: the track has that type. The caller maps a check that
//   fails (anything but an abort) to false, so that type is missing and the
//   others go on.
// - query(type) -> B: that type's bytes; an empty B (false in a bool test)
//   when it has none or its query failed, mapped the same way.
// - emit(available, type, bytes, first, paletteBytes): available lists the
//   types still believed present, in enum order. The first call has first
//   true, and only that one: the image shown first, with paletteBytes, the
//   start image's bytes, when the start image is another type (empty
//   otherwise). A track with no art gets only that call, with type
//   layoutType, empty bytes and no types. With includeOthers every other type
//   follows, one call each, in slideshow order from the image shown first,
//   with empty bytes for one whose query gave nothing.
// - An abort is an exception thrown by has or query: it passes through, and
//   nothing more is emitted.
// The start image, which the palette and backdrops come from, is the first in
// order from heroStartIndex(available, layoutType) whose query gives bytes;
// one that gives none is dropped and the next tried. keepType >= 0 (a refetch
// that keeps the shown image; -1 for none) is shown first instead when the
// track still has it and its query gives bytes, so the background stays the
// start image's while the shown image stays the shown one.
template <typename B, typename Has, typename Query, typename Emit>
void heroFetchInOrder(int typeCount, int layoutType, int keepType, bool includeOthers, Has&& has, Query&& query,
                      Emit&& emit) {
    std::vector<int> available;
    for (int type = 0; type < typeCount; ++type) {
        if (has(type)) available.push_back(type);
    }
    auto drop = [&available](int type) {
        available.erase(std::remove(available.begin(), available.end(), type), available.end());
    };
    auto rotatedFrom = [&available](size_t start) {
        std::vector<int> order;
        for (size_t k = 0; k < available.size(); ++k) order.push_back(available[(start + k) % available.size()]);
        return order;
    };

    int startType = -1;
    B startBytes{};
    for (int type : rotatedFrom(heroStartIndex(available, layoutType))) {
        B bytes = query(type);
        if (bytes) {
            startType = type;
            startBytes = bytes;
            break;
        }
        drop(type);
    }
    if (startType < 0) {
        emit(std::vector<int>{}, layoutType, B{}, true, B{});
        return;
    }

    int shownType = startType;
    B shownBytes = startBytes;
    B paletteBytes{};
    if (keepType >= 0 && keepType != startType &&
        std::find(available.begin(), available.end(), keepType) != available.end()) {
        B kept = query(keepType);
        if (kept) {
            shownType = keepType;
            shownBytes = kept;
            paletteBytes = startBytes;
        } else {
            drop(keepType);
        }
    }
    emit(available, shownType, shownBytes, true, paletteBytes);
    if (!includeOthers) return;
    if (shownType != startType) emit(available, startType, startBytes, false, B{});

    const size_t shownIndex = static_cast<size_t>(
        std::find(available.begin(), available.end(), shownType) - available.begin());
    for (int type : rotatedFrom(shownIndex)) {
        if (type == shownType || type == startType) continue;
        B bytes = query(type);
        if (!bytes) drop(type);
        emit(available, type, bytes, false, B{});
    }
}

// emit for the panel: available, type, bytes, first, paletteBytes.
using OnHeroImage = std::function<void(const std::vector<int>& available, int type, SharedBytes bytes, bool first, SharedBytes paletteBytes)>;

// What a Hero fetch emits, on its way to the panel. A fetch that an error ends still answers for every type: a step that
// waits for one would wait for ever. After an abort nothing more is told: the panel has moved on.
template <typename B, typename Emit> class HeroReport {
public:
    explicit HeroReport(Emit emit) : emit_(std::move(emit)) {}

    void operator()(const std::vector<int>& available, int type, B bytes, bool first, B paletteBytes) {
        available_ = available;
        sent_.push_back(type);
        if (first) firstSent_ = true;
        emit_(available, type, std::move(bytes), first, std::move(paletteBytes));
    }
    // Nothing was sent, or what was sent last lists no type.
    bool nothingAvailable() const { return available_.empty(); }

    // Once the fetch has ended, but not by an abort. Without a first image: one call with nothing, on the layout's type.
    // Else the types that are still missing follow as missing.
    void finish(int layoutType, bool includeOthers) {
        if (!firstSent_) {
            emit_(std::vector<int>{}, layoutType, B{}, true, B{});
            return;
        }
        if (!includeOthers) return;
        std::vector<int> rest;
        for (int type : available_) {
            if (std::find(sent_.begin(), sent_.end(), type) == sent_.end()) rest.push_back(type);
        }
        for (int type : rest) {
            std::erase(available_, type);
            emit_(available_, type, B{}, false, B{});
        }
    }

private:
    Emit emit_;
    bool firstSent_ = false;
    std::vector<int> available_, sent_;                            // the list sent last, and the types told so far
};

JL_COMPONENT_END
