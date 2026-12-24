#include "common/Colour.h"
#include <algorithm>
#include <cmath>
JL_BEGIN
namespace {
double unit(double v) { return v > 0 ? std::min(v, 1.0) : 0.0; }

// sRGB and Display P3 share this curve. Below 0 it is mirrored, as in the extended colour spaces.
double toLinear(double c) {
    const double v = std::fabs(c);
    return std::copysign(v <= 0.04045 ? v / 12.92 : std::pow((v + 0.055) / 1.055, 2.4), c);
}
double fromLinear(double c) {
    const double v = std::fabs(c);
    return std::copysign(v <= 0.0031308 ? v * 12.92 : 1.055 * std::pow(v, 1 / 2.4) - 0.055, c);
}

// Between linear light of the two spaces; both have the white point D65.
constexpr double kP3ToSrgb[3][3] = {{1.2249401762806, -0.2249401762806, 0},
                                    {-0.0420569547097, 1.0420569547097, 0},
                                    {-0.0196375545903, -0.0786360455506, 1.0982736001410}};
constexpr double kSrgbToP3[3][3] = {{0.8224619687144, 0.1775380312856, 0},
                                    {0.0331941988510, 0.9668058011490, 0},
                                    {0.0170826307211, 0.0723974406640, 0.9105199286149}};

Rgba through(const double (&m)[3][3], Rgba c) {
    const double r = toLinear(c.r), g = toLinear(c.g), b = toLinear(c.b);
    const auto row = [&](int i) { return fromLinear(m[i][0] * r + m[i][1] * g + m[i][2] * b); };
    return {row(0), row(1), row(2), c.a};
}

std::uint32_t byteOf(double v) { return static_cast<std::uint32_t>(std::lround(unit(v) * 255)); }
}

Rgba toSrgb(const Colour& c) { return c.space == ColourSpace::Srgb ? c.value : through(kP3ToSrgb, c.value); }
Rgba toDisplayP3(const Colour& c) { return c.space == ColourSpace::DisplayP3 ? c.value : through(kSrgbToP3, c.value); }

Rgba clamped(Rgba c) { return {unit(c.r), unit(c.g), unit(c.b), unit(c.a)}; }

Rgba Argb::rgba() const {
    const auto channel = [this](int shift) { return ((value >> shift) & 0xFF) / 255.0; };
    return {channel(16), channel(8), channel(0), channel(24)};
}
Argb Argb::from(Rgba c) { return {byteOf(c.a) << 24 | byteOf(c.r) << 16 | byteOf(c.g) << 8 | byteOf(c.b)}; }
Colour themeColour(Argb c) { return {c.rgba(), ColourSpace::DisplayP3}; }

Hsb toHsb(Rgba c) {
    const double r = c.r, g = c.g, b = c.b;
    const double top = std::max({r, g, b}), range = top - std::min({r, g, b});
    if (!(range > 0) || !(top > 0)) return {0, 0, top};
    double h = top == r ? (g - b) / range : top == g ? 2 + (b - r) / range : 4 + (r - g) / range;
    if (h < 0) h += 6;
    return {h / 6, range / top, top};
}

Rgba fromHsb(Hsb c, double alpha) {
    const double s = unit(c.s), b = unit(c.b), h = unit(c.h) * 6;
    // How far each channel stands below the brightness, by its distance on the hue circle.
    const auto channel = [&](double offset) {
        const double k = std::fmod(offset + h, 6);
        return b - b * s * unit(std::min(k, 4 - k));
    };
    return {channel(5), channel(3), channel(1), alpha};
}

Rgba mix(Rgba a, Rgba b, double t) {
    return {a.r + (b.r - a.r) * t, a.g + (b.g - a.g) * t, a.b + (b.b - a.b) * t, a.a + (b.a - a.a) * t};
}

double luminance(Rgba c) {
    return 0.2126 * toLinear(unit(c.r)) + 0.7152 * toLinear(unit(c.g)) + 0.0722 * toLinear(unit(c.b));
}

double contrast(Rgba a, Rgba b) {
    const double x = luminance(a), y = luminance(b);
    return (std::max(x, y) + 0.05) / (std::min(x, y) + 0.05);
}

Rgba readableOn(Rgba background, Rgba wanted, double minContrast) {
    if (contrast(background, wanted) >= minContrast) return wanted;
    const Rgba start = clamped(wanted), white{1, 1, 1, start.a}, black{0, 0, 0, start.a};
    // The side that wanted is on already keeps more of it.
    const bool lighter = luminance(start) >= luminance(background);
    for (const bool up : {lighter, !lighter}) {
        const Rgba end = up ? white : black;
        if (contrast(background, end) < minContrast) continue;
        // On the way to white or black luminance only rises or only falls, so past the background contrast only grows.
        const auto reaches = [&](Rgba c) {
            return (luminance(c) > luminance(background)) == up && contrast(background, c) >= minContrast;
        };
        double lo = 0, hi = 1;
        for (int i = 0; i < 16; ++i) {
            const double t = (lo + hi) / 2;
            (reaches(mix(start, end, t)) ? hi : lo) = t;
        }
        return hi == 1 ? end : mix(start, end, hi);
    }
    return contrast(background, white) >= contrast(background, black) ? white : black;
}
JL_END
