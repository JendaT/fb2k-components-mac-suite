//
//  TextCanvas.h
//
//  A canvas that writes down what is drawn, one line each, and text of a size
//  that no font decides.
//

#pragma once

#include "common/Drawing.h"
#include "common/Numbers.h"
#include "common/Text.h"
#include "common/tests/Check.h"

namespace drawn {

inline std::string number(double v) {
    std::string s = jl::num::fixed(v, 3);
    while (s.back() == '0') s.pop_back();
    if (s.back() == '.') s.pop_back();
    return s == "-0" ? "0" : s;
}
inline std::string numbers(std::initializer_list<double> all) {
    std::string out;
    for (const double v : all) out += " " + number(v);
    return out;
}
inline std::string of(const jl::Colour& c) {
    CHECK(c.space == jl::ColourSpace::DisplayP3);
    return numbers({c.value.r, c.value.g, c.value.b, c.value.a});
}
inline std::string of(const jl::Paint& p) {
    CHECK_EQ(p.alpha, 1.0);
    if (const auto* c = std::get_if<jl::Colour>(&p.source)) return of(*c);
    CHECK(std::get<jl::Role>(p.source) == jl::Role::TertiaryText);
    return " tertiary";
}
inline std::string of(const jl::Shape& s) {
    const std::string rect = numbers({s.rect.x, s.rect.y, s.rect.w, s.rect.h});
    switch (s.kind) {
        case jl::Shape::Kind::Rect: return " rect" + rect;
        case jl::Shape::Kind::Rounded: return " rounded" + rect + " " + number(s.radius);
        case jl::Shape::Kind::Ellipse: return " ellipse" + rect;
        case jl::Shape::Kind::Path: break;
    }
    std::string out = " path";
    for (const jl::PathSegment& p : s.path) switch (p.kind) {
        case jl::PathSegment::Kind::Move: out += " M" + numbers({p.a.x, p.a.y}); break;
        case jl::PathSegment::Kind::Line: out += " L" + numbers({p.a.x, p.a.y}); break;
        case jl::PathSegment::Kind::Cubic: out += " C" + numbers({p.a.x, p.a.y, p.b.x, p.b.y, p.c.x, p.c.y}); break;
        case jl::PathSegment::Kind::Close: out += " Z"; break;
    }
    return out;
}

class TextCanvas final : public jl::Canvas {
public:
    explicit TextCanvas(std::string& out) : _out(out) {}
    ~TextCanvas() { CHECK_EQ(_pushed, 0); }

    void fill(const jl::Shape& s, const jl::Paint& p, const jl::Shadow* shadow) override {
        CHECK(!shadow);
        if (!isEmpty(s)) note("fill" + of(p) + of(s));
    }
    void stroke(const jl::Shape& s, const jl::Paint& p, const jl::Stroke& how, const jl::Shadow* shadow) override {
        CHECK(!shadow);
        CHECK(how.cap == jl::Stroke::Cap::Butt);
        if (isEmpty(s)) return;
        std::string dash = how.dash.empty() ? "" : " dash";
        for (const double v : how.dash) dash += " " + number(v);
        note("stroke" + of(p) + " width " + number(how.width) + dash + of(s));
    }
    void gradient(const jl::Gradient& g) override {
        CHECK(!g.radial);
        CHECK_EQ(g.extendStart, g.extendEnd);
        std::string stops;
        for (const auto& [at, c] : g.stops) stops += " at " + number(at) + of(c);
        note("gradient" + numbers({g.from.x, g.from.y, g.to.x, g.to.y}) + (g.extendEnd ? " extended" : "") + stops);
    }
    void text(std::string_view s, jl::Point corner, const jl::Font& font, const jl::Paint& p) override {
        CHECK(font.role == jl::FontRole::Monospaced || font.role == jl::FontRole::Body);
        CHECK(font.size > 0);
        if (s.empty()) return;
        note("text" + numbers({corner.x, corner.y}) + (font.role == jl::FontRole::Monospaced ? " mono " : " plain ") + number(font.size) + " "
             + std::to_string(font.weight ? font.weight : 400) + of(p) + " \"" + std::string(s) + "\"");
    }
    void pushClip(const jl::Shape& s) override { ++_pushed; note("clip" + of(s)); }
    void pushOffset(jl::Point) override { CHECK(false); ++_pushed; }
    void pop() override { --_pushed; note("pop"); }

private:
    static bool isEmpty(const jl::Shape& s) { return s.kind == jl::Shape::Kind::Path ? s.path.empty() : s.rect.empty(); }
    void note(const std::string& line) { _out += line + "\n"; }
    std::string& _out;
    int _pushed = 0;
};

// Every character as wide as those of the monospaced font.
class SizedText final : public jl::TextMeasurer {
public:
    jl::TextMetrics measure(std::string_view text, const jl::Font& font) override {
        return {.width = wide(text, font), .height = font.size * 1.19};
    }
    jl::TextSpan span(std::string_view text, const jl::Font& font, std::size_t from, std::size_t to) override {
        return {wide(text.substr(0, from), font), wide(text.substr(from, to - from), font)};
    }
    std::string truncated(std::string_view text, const jl::Font&, double) override { return std::string(text); }
    double wrappedHeight(std::string_view, const jl::Font& font, double, int) override { return font.size * 1.19; }
private:
    static double wide(std::string_view text, const jl::Font& font) { return static_cast<double>(jl::text::utf16Length(text)) * font.size * 0.61; }
};

}
