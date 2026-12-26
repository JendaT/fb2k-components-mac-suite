//
//  SeekbarPainter.h
//  foo_wave_seekbar_mac
//
//  What the seekbar draws that Canvas has no words for: the waveform's masks
//  and the picture coloured through them, the dimming of the played part and
//  the cursor effects. Core works out every place, colour and size; the
//  platform's painter draws them, over what the Canvas of the same frame drew
//  so far and inside its clips and offsets.
//
//  Points unless it says pixels, y up. What it is handed is only valid during
//  the call.
//

#pragma once

#include "common/Drawing.h"

#include <cstddef>
#include <cstdint>
#include <optional>
#include <string>
#include <variant>
#include <vector>

JL_COMPONENT_BEGIN(wave_seekbar)

// A mask being drawn, in pixels: a path that is filled or stroked in white,
// over and over
struct MaskSink {
    virtual ~MaskSink() = default;
    virtual void moveTo(double x, double y) = 0;
    virtual void lineTo(double x, double y) = 0;
    virtual void close() = 0;
    // Both draw what was added and start a new path
    virtual void fill() = 0;
    virtual void stroke() = 0;
    // Starts a new path without drawing
    virtual void drop() = 0;
};

// How a mask is coloured: each part a colour, a gradient or a strip of
// colours, one RGBA pixel (Display P3, opaque) for each column, all of them
// within its rect
struct PictureLayer {
    struct Part {
        Rect rect;      // pixels
        std::variant<Colour, Gradient, std::vector<std::uint8_t>> ink;
    };
    int mask = 0;
    std::vector<Part> parts;
};

// The played part, dimmed in the colours of the display itself (device RGB on
// the Mac), which neither of Canvas's colour spaces is
struct DimStep {
    enum class Kind {
        Fill,       // the rect
        Fade,       // the rect, from the alpha on its left edge to nothing on its right, from x = 0 on
        Line,       // a line rect.w wide centred on rect.x
    } kind = Kind::Fill;
    bool wave = false;      // in the waveform's colour, else in the background's
    double alpha = 1.0;
    Rect rect;
};

// Dots of one colour, filled as one shape: where they overlap they don't add up
struct DotBatch {
    Colour colour;
    std::vector<Rect> dots;     // each a circle's box
};

// A row of heat, to be scaled up smoothly to pixels and then coloured with
// fx::FireField::colour: sRGB, premultiplied
struct HeatRow {
    const std::uint8_t *heat = nullptr;     // columns * rows, top row first
    int columns = 0, rows = 0;
    std::size_t pixelColumns = 0, pixelRows = 0;
    Rect rect;                              // where the pixels go, one to one
};

// Earthcrusher's tile: the broken pieces with their cracks, and the glow in
// the cracks. RGBA, premultiplied, Display P3, top row first; and the grey
// ramps they fade out with, from the far end on the left to the cursor
struct CrackImages {
    int size = 0;
    std::vector<std::uint8_t> pieces, embers;
    std::vector<std::uint8_t> piecesRamp, embersRamp;
};

struct ScorchPlan {
    Rect zone;                      // nothing is drawn outside it
    // The waveform's columns under the zone, of mask 0: only they crack
    std::size_t maskFrom = 0, maskTo = 0;
    Rect maskRect;                  // where those columns go
    Gradient wash;                  // over the zone
    Rect tile;                      // the crack images repeat from here
    double piecesAlpha = 0.0;       // through the ramp stretched over the zone
    double embersAlpha = 0.0;       // 0: none; through the ramp stretched over embersRect
    Rect embersRect;
    bool screen = false;            // the embers lighten what is under them
};

// A piece of a line of text in its own colour
struct ColouredText {
    std::string text;
    Colour colour;
};

struct LinePass {
    Colour colour;
    double width = 1.0;
};

struct SeekbarPainter {
    virtual ~SeekbarPainter() = default;

    // The masks, 0 to 2, black where nothing is drawn. A sink is good until
    // endMask, null when there is no memory; `round`: line joins and caps.
    virtual MaskSink *beginMask(std::size_t width, std::size_t height, double lineWidth, bool round) = 0;
    virtual bool endMask(int slot) = 0;
    virtual void dropMasks() = 0;
    // The picture of that size, clear where no layer paints
    virtual bool makePicture(std::size_t width, std::size_t height, const std::vector<PictureLayer> &layers) = 0;
    virtual void dropPicture() = 0;
    virtual void drawPicture(const Rect &rect, bool smooth) = 0;

    virtual void dim(const std::vector<DimStep> &steps, const Colour &background, const Colour &wave) = 0;
    // `screen`: light, which brightens what is under it instead of covering it
    virtual void glow(const Rect &clip, const std::vector<Gradient> &layers, bool screen) = 0;
    virtual void dots(const std::vector<DotBatch> &batches, const Rect *clip, bool screen) = 0;
    virtual void fireRow(const HeatRow &row, const Rect &clip) = 0;
    // `rgba`: sRGB, premultiplied, top row first; scaled up smoothly
    virtual void fireWall(const std::uint8_t *rgba, int width, int height, const Rect &rect, const Rect &clip) = 0;
    virtual void setCrackImages(const CrackImages &images) = 0;
    virtual void scorch(const ScorchPlan &plan) = 0;
    // The same line in every pass, mitred up to `miterLimit`
    virtual void jaggedLine(const std::vector<Point> &line, const std::vector<LinePass> &passes, double miterLimit) = 0;

    // One line in several colours, laid out as a whole; its corner as Canvas's text
    virtual void text(const std::vector<ColouredText> &line, Point corner, const Font &font) = 0;
    // Each rect filled by itself, so they add up where they overlap; there can be thousands
    virtual void fillEach(const std::vector<Rect> &rects, const Colour &colour) = 0;

    // The cog for text `points` high; none when the system has no such icon
    virtual std::optional<Size> cogSize(double points) = 0;
    virtual void cog(double points, Point corner, const Colour &colour) = 0;
    // The system's accent colour as it shows on a dark background
    virtual Colour accentOnDark() = 0;
};

JL_COMPONENT_END
