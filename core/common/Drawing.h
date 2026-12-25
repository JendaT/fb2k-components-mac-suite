#pragma once
#include "common/Colour.h"
#include "common/Geometry.h"
JL_BEGIN
struct TextMetrics { double width = 0, height = 0, ascent = 0, descent = 0, lineHeight = 0, capHeight = 0; };   // width and height: what sizeWithAttributes: gives
struct TextSpan { double x = 0, width = 0; };
struct TextMeasurer {
    virtual ~TextMeasurer() = default;
    virtual TextMetrics measure(std::string_view text, const Font& font) = 0;
    virtual TextSpan span(std::string_view text, const Font& font, std::size_t from, std::size_t to) = 0;   // byte offsets
    virtual std::string truncated(std::string_view text, const Font& font, double maxWidth) = 0;            // one line: what comes after a line break is left out without a sign. Tail cut, ellipsis included
    virtual double wrappedHeight(std::string_view text, const Font& font, double width, int maxLines) = 0;  // 0 lines: no limit
};
enum class Align { Left, Centre, Right };
struct Stroke { enum class Cap { Butt, Round }; double width = 1; Cap cap = Cap::Butt; std::vector<double> dash = {}; };
struct Gradient {
    bool radial = false; Point from, to; double radius = 0;        // radial: from the centre `from` out to `radius`
    std::vector<std::pair<double, Colour>> stops;                  // mixed in the first one's colour space
    bool extendStart = false, extendEnd = false;                   // go on with the first or last colour
};
struct Shadow { double dx = 0, dy = 0, blur = 0; Colour colour; };  // the numbers CGContextSetShadowWithColor gets today: it ignores the transform, so they aren't points
// An empty shape or text draws nothing, an empty clip lets nothing through.
// Only Level Meter and Vectorscope draw through this. Lists, grids and headers hand the platform a plan instead.
struct Canvas {
    virtual ~Canvas() = default;
    virtual void fill(const Shape& s, const Paint& p, const Shadow* shadow = nullptr) = 0;
    virtual void stroke(const Shape& s, const Paint& p, const Stroke& how, const Shadow* shadow = nullptr) = 0;   // a path with several parts is one stroke: crossings aren't blended twice
    virtual void gradient(const Gradient& g) = 0;                  // fills the current clip
    virtual void text(std::string_view s, Point corner, const Font& font, const Paint& p) = 0;   // the corner of the measured box with the smallest x and y, as drawAtPoint:
    virtual void pushClip(const Shape& s) = 0; virtual void pushOffset(Point by) = 0; virtual void pop() = 0;
};
struct Image { int width = 0, height = 0; bool premultiplied = true; SharedBytes rgba; };   // 8-bit sRGB, rows top down, no padding
struct ImageCodec {
    virtual ~ImageCodec() = default;
    virtual Result<Size> readSize(ByteView file) = 0;
    virtual Result<Image> decode(ByteView file, int maxSide) = 0;  // orientation applied, scaled while decoding
    virtual Result<Bytes> encodeJpeg(const Image& image, double quality) = 0;
    virtual Result<Bytes> encodePng(const Image& image) = 0;       // Biography's image cache, covers with transparency
};
JL_END
