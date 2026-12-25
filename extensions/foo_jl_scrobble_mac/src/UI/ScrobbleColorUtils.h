//
//  ScrobbleColorUtils.h
//  foo_jl_scrobble_mac
//
//  The widget's own background colour as an NSColor
//

#pragma once

#import <AppKit/AppKit.h>

#include "Bridge.h"
#include "scrobble/WidgetColour.h"

/// For the colour well in the preferences
static inline NSColor *ScrobbleColorFromARGBOrWindowBackground(uint32_t argb) {
    const auto colour = jl::scrobble::pickedBackground(argb);
    return colour ? jl::colour({*colour}, nil) : NSColor.windowBackgroundColor;
}

/// Opaque black if the colour can't be converted
static inline uint32_t ScrobbleARGBFromColor(NSColor *color) {
    NSColor *c = [color colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
    if (!c) return 0xFF000000;
    return jl::scrobble::settingOfColour({c.redComponent, c.greenComponent, c.blueComponent, c.alphaComponent});
}
