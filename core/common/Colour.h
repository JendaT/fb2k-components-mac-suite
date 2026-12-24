#pragma once
#include "common/Base.h"
JL_BEGIN
struct Rgba { float r = 0, g = 0, b = 0, a = 1; bool operator==(const Rgba&) const = default; };   // not premultiplied
enum class ColourSpace { Srgb, DisplayP3 };
struct Colour { Rgba value; ColourSpace space = ColourSpace::Srgb; bool operator==(const Colour&) const = default; };
Rgba toSrgb(const Colour& c);                                      // unclamped
Rgba clamped(Rgba c);
struct Argb { std::uint32_t value = 0; Rgba rgba() const; static Argb from(Rgba c); };   // stored settings
struct Hsb { float h = 0, s = 0, b = 0; };
Hsb toHsb(Rgba c); Rgba fromHsb(Hsb c, float alpha = 1);
Rgba mix(Rgba a, Rgba b, float t);
double luminance(Rgba c); double contrast(Rgba a, Rgba b);
Rgba readableOn(Rgba background, Rgba wanted, double minContrast);

// What the system or the host theme decides. Core names a role, the platform gives the colour.
enum class Role { Background, AlternateBackground, Text, SecondaryText, TertiaryText, Highlight, HighlightText, InactiveHighlight, Separator, Accent, Glass, HeaderBackground };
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
