#pragma once
#include "common/Base.h"
JL_BEGIN
// double, because CGFloat is: with float, some of Level Meter's pictures come out a step of 1/255 off in places.
struct Rgba { double r = 0, g = 0, b = 0, a = 1; bool operator==(const Rgba&) const = default; };   // not premultiplied
enum class ColourSpace { Srgb, DisplayP3 };
struct Colour { Rgba value; ColourSpace space = ColourSpace::Srgb; bool operator==(const Colour&) const = default; };
Rgba toSrgb(const Colour& c); Rgba toDisplayP3(const Colour& c);   // unclamped: a P3 colour can lie outside 0..1 in sRGB
Rgba clamped(Rgba c);                                              // NaN is 0
struct Argb { std::uint32_t value = 0; Rgba rgba() const; static Argb from(Rgba c); };   // stored settings; from() clamps and rounds
// For colours stored through shared/ThemeColor.h, which are Display P3. Scrobble's ARGB is sRGB: {c.rgba(), ColourSpace::Srgb}.
// Intake's tints and SimPlaylist's decoration colours are sRGB too, but 0xRRGGBBAA.
Colour themeColour(Argb c);
// 0..1 for a colour within 0..1; outside it s and b can pass 1, and fromHsb clamps.
// Pass a P3 colour's own numbers, not toSrgb of them: getHue: does the same.
struct Hsb { double h = 0, s = 0, b = 0; };
Hsb toHsb(Rgba c); Rgba fromHsb(Hsb c, double alpha = 1);
Rgba mix(Rgba a, Rgba b, double t);                                // of the stored numbers, alpha too
double luminance(Rgba c); double contrast(Rgba a, Rgba b);         // WCAG 2.x, alpha ignored
Rgba readableOn(Rgba background, Rgba wanted, double minContrast); // wanted, moved to white or black just as far as it takes; the better of the two if neither reaches it

// What the system or the host theme decides. Core names a role, the platform gives the colour.
enum class Role { Background, AlternateBackground, Text, SecondaryText, TertiaryText, Highlight, HighlightText, InactiveHighlight, Separator, Accent, Glass, HeaderBackground, Red, Orange };   // Red, Orange: the system's own, for errors and marks
struct Paint { std::variant<Role, Colour> source = Role::Text; double alpha = 1; };   // alpha multiplies the colour's own, unrounded
enum class FontRole { Body, BodyMedium, Small, Header, Title, Monospaced };
struct Font {
    FontRole role = FontRole::Body;
    double size = 0;                                               // 0: the role's own
    int weight = 0;                                                // 0: the role's own; else 400 regular, 500 medium, 600 semibold, 700 bold
    bool italic = false, fixedDigits = false;                      // fixedDigits: monospacedDigitSystemFontOfSize:weight:
    double shrunkFrom = 0;                                         // set if text was fitted: the face is made at this size, then resized, as today
    bool operator==(const Font&) const = default;
};
JL_END
