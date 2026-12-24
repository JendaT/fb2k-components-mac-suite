//
//  MaskSink.h
//  foo_wave_seekbar_mac
//
//  Draws the shapes of MaskPaths.h into a CoreGraphics context.
//

#pragma once

#include <CoreGraphics/CoreGraphics.h>

struct MaskSink {
    CGContextRef ctx;
    void moveTo(double x, double y) const { CGContextMoveToPoint(ctx, x, y); }
    void lineTo(double x, double y) const { CGContextAddLineToPoint(ctx, x, y); }
    void close() const { CGContextClosePath(ctx); }
    void fill() const { CGContextFillPath(ctx); }
};
