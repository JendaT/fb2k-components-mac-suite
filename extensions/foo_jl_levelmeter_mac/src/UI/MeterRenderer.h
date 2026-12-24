//
//  MeterRenderer.h
//  foo_jl_levelmeter_mac
//
//  Draws the meter into the current NSGraphicsContext. Needs no SDK, so the
//  preview tool can render it to images. Coordinates are top-left origin:
//  call it from a flipped view (or a flipped context).
//

#pragma once

#import <Cocoa/Cocoa.h>
#include "../Core/CoreNames.h"

namespace meter {

// Which part of the meter a click landed on.
enum class HitArea {
    None,
    Peaks,      // readouts, clip lights, level bars: reset maxima
    Loudness,   // loudness bars and figures: reset the measurement
};

// What a draw call covers. Static is what only changes with the settings or
// the size (background, scales, names); Live is the rest, drawn over it.
// Overlay is drawn over Live and also only changes with the settings or the
// size: the analog pivot housing, glass glare and window shadow sit above
// the needles. All draws the three in that order.
enum class Pass {
    All,
    Static,
    Live,
    Overlay,
};

// Hidden, as everything with core types in its signature: the loader merges
// exported names of different components.
class JL_HIDDEN MeterRenderer {
public:
    // Draw `pass` inside `bounds`.
    void draw(CGContextRef ctx, CGRect bounds, const DisplaySettings &s, const Snapshot &snap,
              Pass pass = Pass::All);

    // What a click at `p` would reset (uses the last layout drawn).
    HitArea hitTest(CGPoint p) const;

private:
    void drawDigital(CGContextRef ctx, CGRect bounds, const DisplaySettings &s, const Snapshot &snap, Pass pass);
    void drawAnalog(CGContextRef ctx, CGRect bounds, const DisplaySettings &s, const Snapshot &snap, Pass pass);

    meter_layout::Result _layout;
    bool _analog = false;
    CGRect _bounds = CGRectZero;
};

} // namespace meter
