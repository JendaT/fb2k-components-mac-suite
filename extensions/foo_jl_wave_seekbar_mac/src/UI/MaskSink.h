//
//  MaskSink.h
//  foo_wave_seekbar_mac
//
//  Draws the waveform's masks into a CoreGraphics context.
//

#pragma once

#include "wave_seekbar/SeekbarPainter.h"

#include <CoreGraphics/CoreGraphics.h>

JL_COMPONENT_BEGIN(wave_seekbar)

struct MacMaskSink final : MaskSink {
    explicit MacMaskSink(CGContextRef context) : ctx(context) {}
    void moveTo(double x, double y) override { CGContextMoveToPoint(ctx, x, y); }
    void lineTo(double x, double y) override { CGContextAddLineToPoint(ctx, x, y); }
    void close() override { CGContextClosePath(ctx); }
    void fill() override { CGContextFillPath(ctx); }
    void stroke() override { CGContextStrokePath(ctx); }
    void drop() override { CGContextBeginPath(ctx); }

    const CGContextRef ctx;
};

JL_COMPONENT_END
