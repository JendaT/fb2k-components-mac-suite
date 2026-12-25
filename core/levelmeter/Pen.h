//
//  Pen.h
//  core/levelmeter
//
//  What both styles draw with: the canvas, its text sizes and the palette's
//  colours. Coordinates are points from the top left; y grows downward.
//

#pragma once

#include "common/Drawing.h"
#include <cstdint>
#include <string_view>

JL_COMPONENT_BEGIN(levelmeter)

// A palette colour, its own alpha multiplied by `alpha`.
Paint ink(uint32_t argb, double alpha = 1.0);
Colour inkColour(uint32_t argb, double alpha = 1.0);   // for shadows and gradients, which take no Paint

struct Pen {
    Canvas &canvas;
    TextMeasurer &measurer;

    void fill(const Rect &r, const Paint &p) const { canvas.fill(Shape::of(r), p); }
    // The radius is limited to half of the shorter side.
    void fillRounded(const Rect &r, double radius, const Paint &p, const Shadow *shadow = nullptr) const;
    // Centred or aligned in a box, in a smaller size if it is wider than that.
    void text(std::string_view s, const Rect &box, Font font, const Paint &p, Align align = Align::Centre) const;
};

JL_COMPONENT_END
