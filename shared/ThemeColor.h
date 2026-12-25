#pragma once

//
// Theme colours stored as 0xAARRGGBB, read in the Display P3 colour space.
//
// On a wide-gamut screen P3 values look more saturated than the same
// numbers read as sRGB; on an sRGB screen the system maps them back, so
// nothing is lost there. Use these helpers for every stored colour (drawing,
// colour wells, gradients) so what is picked is what is drawn.
//

#import <Cocoa/Cocoa.h>
#include <stdint.h>

#include "common/VisualTheme.h"

static inline NSColor *JLColorFromARGB(uint32_t argb) {
    using jl::ArgbPart, jl::argbPart;
    return [NSColor colorWithDisplayP3Red:argbPart(argb, ArgbPart::Red)
                                    green:argbPart(argb, ArgbPart::Green)
                                     blue:argbPart(argb, ArgbPart::Blue)
                                    alpha:argbPart(argb, ArgbPart::Alpha)];
}

// Opaque black when the colour cannot be expressed in Display P3.
static inline uint32_t JLARGBFromColor(NSColor *color) {
    NSColor *c = [color colorUsingColorSpace:[NSColorSpace displayP3ColorSpace]];
    if (!c) return 0xFF000000u;
    return jl::argbOf(c.redComponent, c.greenComponent, c.blueComponent, c.alphaComponent);
}

// Colour space for gradients and bitmaps built from theme colours, so they
// keep the P3 saturation instead of being clipped to sRGB. Caller releases.
static inline CGColorSpaceRef JLCreateThemeColorSpace(void) {
    return CGColorSpaceCreateWithName(kCGColorSpaceDisplayP3);
}
