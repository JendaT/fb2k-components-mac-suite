//
//  ArtWash.h
//  foo_simplaylist_mac
//
//  Album colours (P13 S1, experimental, off by default): the wash an album group is tinted with, taken from its cover
//  by Core/ArtPalette.h, a copy of Album Art's unit (D398).
//
//  - The colour is worked out once per decoded cover, off main, in ArtImage.mm's artDecode, and only while the option
//    is on (washWanted). It rides on the decoded NSImage as an associated object, so it lives and dies with the image:
//    the cache's budget evictions, clearCache and recheck invalidations need nothing of their own, and the view needs no
//    new data-source call. A hit and a miss decode the same bytes, so they get the same colour.
//  - attachWash only before the image is handed to anyone else (the decode's own thread); washOf on main, from the
//    draw. A placeholder, an invalid palette (a cover with too few opaque pixels) or a cover decoded while the option
//    was off has none.
//  - washWanted is one relaxed atomic: with the option off, artDecode pays one load and nothing else. The cache sets it
//    from the stored key when it is created, and from the stored key again on every SettingsChanged it hears, panel or
//    none (followWashWanted: on the way on it clears the memory cache once, so covers come back with washes).
//
//  Colours are sRGB: the dark scheme's wash for a dark drawing appearance, the light one's otherwise. The draw lays it
//  SourceOver at topAlpha at a group's top, falling to floorAlpha (ArtPalette.h's wash contrast rule keeps labels
//  readable over both).
//
//  Header-only, AppKit and the Objective-C runtime only, no SDK: the view includes it, and check_sdk_free compiles it
//  through the view.
//

#pragma once

#import <Cocoa/Cocoa.h>
#import <objc/runtime.h>

#include "ArtPalette.h"

#include <atomic>
#include <cstring>

namespace simplaylist::art {

// sRGB, components 0..1; the alphas are SourceOver alphas.
struct WashColor {
    CGFloat r = 0, g = 0, b = 0;
    CGFloat topAlpha = 0, floorAlpha = 0;
};

struct ArtWash {
    WashColor dark, light;

    const WashColor &forAppearance(bool darkAppearance) const { return darkAppearance ? dark : light; }
};

namespace detail {

// The association's key: its address. An inline variable has one address in the whole binary.
inline const char kWashAssociation = 0;

inline WashColor washColorOf(const palette::Scheme &s) {
    WashColor c;
    c.r = (CGFloat)s.wash.r;
    c.g = (CGFloat)s.wash.g;
    c.b = (CGFloat)s.wash.b;
    c.topAlpha = (CGFloat)s.washTopAlpha;
    c.floorAlpha = (CGFloat)s.washFloorAlpha;
    return c;
}

inline std::atomic<bool> &washWantedFlag() {
    static std::atomic<bool> wanted{false};
    return wanted;
}

}  // namespace detail

// The palette's two washes. For a valid palette: an invalid one has nothing worth drawing, and the caller attaches none.
inline ArtWash washFromPalette(const palette::Palette &p) {
    ArtWash wash;
    wash.dark = detail::washColorOf(p.dark);
    wash.light = detail::washColorOf(p.light);
    return wash;
}

// Before the image is shared: on the thread that made it, ahead of the hop that hands it over.
inline void attachWash(NSImage *image, const ArtWash &wash) {
    if (!image) return;
    NSData *bytes = [NSData dataWithBytes:&wash length:sizeof wash];
    objc_setAssociatedObject(image, &detail::kWashAssociation, bytes, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

// The image's wash, if it has one.
inline bool washOf(NSImage *image, ArtWash *out) {
    if (!image) return false;
    NSData *bytes = objc_getAssociatedObject(image, &detail::kWashAssociation);
    if (![bytes isKindOfClass:[NSData class]] || bytes.length != sizeof(ArtWash)) return false;
    if (out) std::memcpy(out, bytes.bytes, sizeof(ArtWash));
    return true;
}

// Whether a decode works the wash out. Relaxed: a decode that reads the old value gives a cover with or without a wash,
// and the clear that follows a flip to on drops whatever was decoded before it.
inline void setWashWanted(bool wanted) {
    detail::washWantedFlag().store(wanted, std::memory_order_relaxed);
}

inline bool washWanted() {
    return detail::washWantedFlag().load(std::memory_order_relaxed);
}

// The settings path's follow (AlbumArtCache, on main): sets the flag to the stored option, and says whether this turned
// it on, the one time per turn on that the caller clears the memory cache. On again, or off, asks for nothing.
inline bool followWashWanted(bool wanted) {
    const bool was = detail::washWantedFlag().exchange(wanted, std::memory_order_relaxed);
    return wanted && !was;
}

}  // namespace simplaylist::art
