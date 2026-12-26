//
//  FacePicture.cpp
//  core/levelmeter
//

#include "levelmeter/FacePicture.h"
#include "common/Numbers.h"
#include "levelmeter/MeterScale.h"
#include <algorithm>
#include <cmath>
#include <numbers>
#include <span>
#include <string>
#include <vector>

JL_COMPONENT_BEGIN(levelmeter)

namespace {

constexpr double kAspect = 1.55;   // of a classic face

struct FaceColors {
    uint32_t faceCentre, faceEdge;   // backlight gradient
    uint32_t ink;                    // scale, numbers
    uint32_t red;                    // +0..+3 zone
    uint32_t needle[2];              // per channel (second used on a shared face)
    uint32_t bezel;
    uint32_t pivot;
    double glass;                    // glare strength
};

FaceColors faceColors(const DisplaySettings &s) {
    const Palette &p = s.palette;
    switch (s.face) {
        case FaceStyle::Dark:
            return { 0xFF26282B, 0xFF121315, 0xFFE8E4DA, 0xFFFF5A3C, { 0xFFFFB347, 0xFF7FC8FF },
                     0xFF050505, 0xFF3A3C40, 0.07 };
        case FaceStyle::Theme: {
            // Face slightly off the panel background so it reads as a meter.
            const uint32_t bg = p.background | 0xFF000000u;
            const auto blend = [](uint32_t a, uint32_t b, double t) {
                const auto ch = [&](int sh) {
                    return (uint32_t)std::lround(((a >> sh) & 0xFF) * (1 - t) + ((b >> sh) & 0xFF) * t) << sh;
                };
                return 0xFF000000u | ch(16) | ch(8) | ch(0);
            };
            const uint32_t centre = blend(bg, p.text, p.dark ? 0.10 : 0.04);
            return { centre, bg, p.text, p.over, { p.safe, p.loudness },
                     blend(bg, 0xFF000000u, 0.5), blend(bg, p.text, 0.25), p.dark ? 0.05 : 0.10 };
        }
        case FaceStyle::Vintage:
        default:
            return { 0xFFFFF3CF, 0xFFE2C27A, 0xFF231F1A, 0xFFC4291C, { 0xFF161412, 0xFFB3241A },
                     0xFF1C1A17, 0xFF2A2724, 0.16 };
    }
}

Point polar(Point pivot, double radius, double degrees) {
    const double a = degrees * std::numbers::pi / 180.0;
    // Angle from vertical, y grows downward.
    return { pivot.x + radius * std::sin(a), pivot.y - radius * std::cos(a) };
}

void strokeArc(const Pen &pen, Point pivot, double radius, double fromDeg, double toDeg, double width, const Paint &p) {
    const int steps = std::max(8, (int)std::fabs(toDeg - fromDeg));
    std::vector<Point> points;
    for (int i = 0; i <= steps; ++i) points.push_back(polar(pivot, radius, fromDeg + (toDeg - fromDeg) * i / steps));
    Path path;
    addLines(path, points);
    pen.canvas.stroke(Shape::of(std::move(path)), p, { .width = width });
}

// A straight line along the angle, from one radius to another.
void strokeRay(const Pen &pen, Point pivot, double from, double to, double deg, const Paint &p, const Stroke &how,
               const Shadow *shadow = nullptr) {
    Path path;
    addLines(path, { polar(pivot, from, deg), polar(pivot, to, deg) });
    pen.canvas.stroke(Shape::of(std::move(path)), p, how, shadow);
}

// Around a point: `w` and `h` are half the box's sides.
Rect around(Point p, double w, double h) { return { p.x - w, p.y - h, 2 * w, 2 * h }; }

// Where everything on one face goes. All three passes work from the same
// numbers, so the layers they draw line up exactly.
struct FaceGeometry {
    bool tooSmall = true;          // nothing is drawn in such a cell
    Rect face, inner;              // bezel outline, window inside it
    double corner = 0, H = 0, Wd = 0, line = 0;
    double R = 0, half = 0, zeroDeg = 0;   // scale radius, half sweep, 0 VU angle
    Point pivot;
    Point ledCentre;
    double ledR = 0;
};

FaceGeometry faceGeometry(const Rect &cell) {
    FaceGeometry g;
    double w = cell.w, h = w / kAspect;
    if (h > cell.h) { h = cell.h; w = h * kAspect; }
    if (w < 40 || h < 26) return g;
    g.tooSmall = false;
    const Point centre = cell.centre();
    g.face = { std::round(centre.x - w / 2), std::round(centre.y - h / 2), std::round(w), std::round(h) };
    g.corner = std::max(3.0, w * 0.035);
    const double bezelW = std::max(1.5, w * 0.012);
    g.inner = g.face.inset(bezelW, bezelW);
    g.H = g.inner.h;
    g.Wd = g.inner.w;
    // Radius chosen so the outer numbers at both ends stay on the face.
    g.R = std::min(0.80 * g.H, 0.52 * g.Wd);
    g.pivot = { g.inner.centre().x, g.inner.y + 0.30 * g.H + g.R };
    g.half = vu_face::kSweepDegrees / 2.0;
    g.zeroDeg = vu_face::angle(0.0);
    g.line = std::max(1.0, g.H * 0.008);
    g.ledR = std::max(2.5, g.H * 0.035);
    g.ledCentre = { g.inner.right() - g.Wd * 0.08, g.inner.y + g.H * 0.13 };
    return g;
}

// To the window inside the bezel, until pop().
void clipToWindow(const Pen &pen, const FaceGeometry &g) { pen.canvas.pushClip(Shape::rounded(g.inner, g.corner * 0.8)); }

// One face and the channels it shows.
struct Face {
    std::span<const int> channels;
    std::string_view caption;
};

void drawCaption(const Pen &pen, const FaceGeometry &g, const FaceColors &fc, const Face &face) {
    const Font font{ .size = std::max(7.0, g.H * 0.075), .weight = 600 };
    const Rect box{ g.inner.x + g.Wd * 0.05, g.inner.y + g.H * 0.80, g.Wd * 0.25, g.H * 0.12 };
    if (face.channels.size() == 1) {
        pen.text(face.caption, box, font, ink(fc.ink, 0.7), Align::Left);
        return;
    }
    // On a shared face each channel letter takes its needle's colour.
    constexpr std::string_view kBoth = "L  R";
    const double y = box.y + (box.h - pen.measurer.measure(kBoth, font).height) / 2;
    pen.canvas.text(kBoth.substr(0, 1), { box.x, y }, font, ink(fc.needle[0]));
    pen.canvas.text(kBoth.substr(3), { box.x + pen.measurer.span(kBoth, font, 3, 4).x, y }, font, ink(fc.needle[1]));
}

// Everything under the needles that only changes with the settings or the
// size: bezel, backlight, scales, legend and captions.
void drawFaceStatic(const Pen &pen, const FaceGeometry &g, const FaceColors &fc, const DisplaySettings &s, const Face &face) {
    const Rect &inner = g.inner;
    const double H = g.H, Wd = g.Wd, line = g.line, R = g.R, half = g.half, zeroDeg = g.zeroDeg;
    const Point pivot = g.pivot;

    // Bezel and face
    pen.canvas.fill(Shape::rounded(g.face, g.corner), ink(fc.bezel));
    clipToWindow(pen, g);

    // Backlight: brightest low in the middle, falling off to the edges.
    pen.canvas.gradient({ .radial = true, .from = { inner.centre().x, inner.y + inner.h * 0.78 }, .radius = inner.w * 0.72,
                          .stops = { { 0.0, inkColour(fc.faceCentre) }, { 1.0, inkColour(fc.faceEdge) } }, .extendEnd = true });

    // Scale arc, red zone above 0 VU
    strokeArc(pen, pivot, R, -half, zeroDeg, line, ink(fc.ink));
    strokeArc(pen, pivot, R + H * 0.022, zeroDeg, half, H * 0.04, ink(fc.red));
    strokeArc(pen, pivot, R, zeroDeg, half, line, ink(fc.red));

    // Tick marks and numbers
    const Font numFont{ .size = std::max(7.0, H * 0.085), .weight = 500 };
    for (double vu : vu_face::majorMarks()) {
        const double deg = vu_face::angle(vu);
        const Paint p = ink(vu > 0 ? fc.red : fc.ink);
        strokeRay(pen, pivot, R, R + H * 0.075, deg, p, { .width = line * 1.4 });
        pen.text(std::to_string((int)std::fabs(vu)), around(polar(pivot, R + H * 0.15, deg), H * 0.12, H * 0.06), numFont, p);
    }
    for (double vu : vu_face::minorMarks()) {
        strokeRay(pen, pivot, R, R + H * 0.045, vu_face::angle(vu), ink(vu > 0 ? fc.red : fc.ink), { .width = line });
    }
    // Signs just inside the ends of the scale
    const Font signFont{ .size = std::max(7.0, H * 0.09), .weight = 500 };
    pen.text("\u2212", around(polar(pivot, R - H * 0.14, -half + 3.0), H * 0.08, H * 0.07), signFont, ink(fc.ink));
    pen.text("+", around(polar(pivot, R - H * 0.12, half - 3.0), H * 0.08, H * 0.07), signFont, ink(fc.red));

    // Percentage scale inside the arc (100% = 0 VU)
    const Font pctFont{ .size = std::max(6.0, H * 0.052) };
    const Paint pctInk = ink(fc.ink, 0.75);
    const double pctR = R - H * 0.03;
    strokeArc(pen, pivot, pctR, vu_face::angle(-60.0), zeroDeg, line * 0.7, ink(fc.ink, 0.6));
    for (int pct = 0; pct <= 100; pct += 20) {
        const double deg = -half + vu_face::percentFraction(pct) * vu_face::kSweepDegrees;
        strokeRay(pen, pivot, pctR, pctR - H * 0.035, deg, pctInk, { .width = line * 0.8 });
        if (pct > 0) pen.text(std::to_string(pct), around(polar(pivot, pctR - H * 0.085, deg), H * 0.09, H * 0.04), pctFont, pctInk);
    }

    // Legend
    pen.text(s.needle == NeedleBallistics::VU ? "VU" : "PPM", { inner.x, inner.y + H * 0.56, Wd, H * 0.2 },
             { .size = std::max(9.0, H * 0.17) }, ink(fc.ink, 0.9));
    drawCaption(pen, g, fc, face);
    pen.text("0 = " + num::fixed(s.referenceDbfs, 0) + " dBFS", { inner.x + Wd * 0.62, inner.y + H * 0.82, Wd * 0.34, H * 0.1 },
             { .size = std::max(6.0, H * 0.05) }, ink(fc.ink, 0.55), Align::Right);
    pen.canvas.pop();
}

// What moves: the peak LED and the needles. The LED is drawn whole here,
// label included: a lit dot's glow over a static label would cover it, and a
// lit dot over an unlit one would leave a dark fringe.
void drawFaceLive(const Pen &pen, const FaceGeometry &g, const FaceColors &fc, const DisplaySettings &s, const Snapshot &snap,
                  std::span<const int> channels) {
    const double H = g.H;
    clipToWindow(pen, g);

    // Peak LED (any of this face's channels over the threshold)
    if (s.peakLed) {
        const bool lit = std::ranges::any_of(channels, [&](int c) { return snap.ch[c].peakDb > s.peakLedDbfs; });
        const double r = g.ledR;
        const Rect dot = around(g.ledCentre, r, r);
        const Shadow glow{ .blur = r * 3.0, .colour = inkColour(0xFFFF3B20) };
        pen.fillRounded(dot, r, ink(lit ? 0xFFFF4A2E : 0xFF5A1C14), lit ? &glow : nullptr);
        pen.text("PEAK", { g.ledCentre.x - H * 0.1, g.ledCentre.y + r + 1, H * 0.2, H * 0.06 },
                 { .size = std::max(5.0, H * 0.042), .weight = 600 }, ink(fc.ink, 0.6));
    }

    // Needles, drawn last needle first so channel 0 sits on top
    const Stroke needle{ .width = std::max(1.0, H * 0.011), .cap = Stroke::Cap::Round };
    const Shadow under{ H * 0.012, H * 0.018, H * 0.012, inkColour(0xFF000000, 0.35) };
    for (std::size_t i = channels.size(); i-- > 0;) {
        const double deg = vu_face::angle(snap.ch[channels[i]].needleDb);
        strokeRay(pen, g.pivot, g.R * 0.32, g.R + H * 0.10, deg, ink(fc.needle[i]), needle, &under);
    }
    pen.canvas.pop();
}

// What sits over the needles: pivot housing, glass glare, window shadow.
void drawFaceOverlay(const Pen &pen, const FaceGeometry &g, const FaceColors &fc) {
    const Rect &inner = g.inner;
    const double H = g.H;
    clipToWindow(pen, g);

    // Pivot housing across the bottom edge
    const double pr = H * 0.20;
    pen.canvas.fill(Shape::ellipse(around({ inner.centre().x, inner.bottom() + pr * 0.35 }, pr * 1.25, pr)), ink(fc.pivot));

    // Glass glare over the upper half
    pen.canvas.gradient({ .from = { inner.x, inner.y }, .to = { inner.x, inner.y + H * 0.5 },
                          .stops = { { 0.0, inkColour(0xFFFFFFFF, fc.glass) }, { 1.0, inkColour(0xFFFFFFFF, 0.0) } } });

    // Inner shadow along the top edge of the window
    const Shadow edge{ 0, H * 0.02, H * 0.04, inkColour(0xFF000000, 0.45) };
    pen.canvas.stroke(Shape::rounded(inner.inset(-H * 0.02, -H * 0.02), g.corner), ink(0xFF000000), { .width = H * 0.04 }, &edge);
    pen.canvas.pop();
}

void drawFace(const Pen &pen, const Rect &cell, const DisplaySettings &s, const Snapshot &snap, const Face &face, Pass pass) {
    const FaceGeometry g = faceGeometry(cell);
    if (g.tooSmall) return;
    const FaceColors fc = faceColors(s);
    if (pass == Pass::All || pass == Pass::Static) drawFaceStatic(pen, g, fc, s, face);
    if (pass == Pass::All || pass == Pass::Live) drawFaceLive(pen, g, fc, s, snap, face.channels);
    if (pass == Pass::All || pass == Pass::Overlay) drawFaceOverlay(pen, g, fc);
}

} // namespace

void drawFaces(const Pen &pen, const Rect &panel, const DisplaySettings &s, const Snapshot &snap, Pass pass) {
    static constexpr int kChannels[2] = { 0, 1 };
    const std::span<const int> both(kChannels), left = both.first(1), right = both.last(1);
    const Rect area = panel.inset(4, 4);
    if (snap.channels == 1) return drawFace(pen, area, s, snap, { left, "MONO" }, pass);
    if (s.needleLayout == NeedleLayout::Single) return drawFace(pen, area, s, snap, { both, "LR" }, pass);

    // Two faces: side by side or stacked, whichever gives the bigger face.
    const auto faceArea = [](double cw, double ch) {
        double w = cw, h = w / kAspect;
        if (h > ch) { h = ch; w = h * kAspect; }
        return w * h;
    };
    const double gap = 6.0;
    const double cw = (area.w - gap) / 2, ch = (area.h - gap) / 2;
    Rect a, b;
    if (faceArea(cw, area.h) >= faceArea(area.w, ch)) {
        a = { area.x, area.y, cw, area.h };
        b = { area.x + cw + gap, area.y, cw, area.h };
    } else {
        a = { area.x, area.y, area.w, ch };
        b = { area.x, area.y + ch + gap, area.w, ch };
    }
    drawFace(pen, a, s, snap, { left, "L" }, pass);
    drawFace(pen, b, s, snap, { right, "R" }, pass);
}

JL_COMPONENT_END
