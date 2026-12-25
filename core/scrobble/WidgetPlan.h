//
//  WidgetPlan.h
//  foo_jl_scrobble_mac
//
//  One picture of the stats widget: the steps to paint it, in this order, over
//  the background. In points, y down.
//

#pragma once

#include "common/Drawing.h"

JL_COMPONENT_BEGIN(scrobble)

namespace Plan {

struct Clip { Shape shape; };                                   // until EndClip, within the clip before it
struct EndClip {};

struct Fill {
    Shape shape;
    Paint paint;
    std::optional<Shadow> shadow = {};
    bool replaces = false;                                      // puts a translucent colour in place of what is there, not over it
};

struct Line {
    Shape shape;
    Paint paint;
    Stroke stroke;                                              // with round ends the corners are round, too
};

struct Text {
    enum class Fit { Free, Wrapped, Cut };                      // from the corner of the box in one line, in the box's lines, or in one that ends in "..."
    std::string text;
    Rect box;
    Font font;
    Paint paint;
    Fit fit = Fit::Free;
    bool centred = false;
};

struct Picture {
    std::string url;
    Rect box;
    std::optional<Rect> part = {};                              // of the picture, in its own size. Nothing: all of it, stretched
};
struct ProfilePicture { Rect box; };                            // all of it

struct Symbol {
    enum class Kind { Reload, Slideshow, SlideshowOn };
    Kind kind;
    Rect box;                                                   // the symbol goes to its middle, in its own size
    std::vector<Paint> layers;                                  // SlideshowOn: the arrow, then the box around it
    const char* spokenName;
};
inline constexpr double kSymbolSize = 12;                       // as a medium font of this size

struct Shade { Gradient gradient; };                            // reaches as far as its radius

using Step = std::variant<Clip, EndClip, Fill, Line, Text, Picture, ProfilePicture, Symbol, Shade>;

} // namespace Plan

using WidgetPlan = std::vector<Plan::Step>;

JL_COMPONENT_END
