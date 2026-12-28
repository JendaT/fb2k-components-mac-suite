#include "vectorscope/ScopePicture.h"
#include "common/Numbers.h"
#include <algorithm>
#include <cmath>

JL_COMPONENT_BEGIN(vectorscope)
using namespace scope_layout;
namespace {

constexpr double kMinQuarterRingRadius = 80;                       // smaller scopes have no guide at a quarter
constexpr double kRangeAlpha = 0.35;
constexpr double kTrackAlpha = 0.30;
constexpr double kTickAlpha = 0.9;
constexpr const char* kBandNames[kMaxBars] = {"Lo", "Mid", "Hi"};
const Font kLabelFont{.size = 9, .weight = 400, .fixedDigits = true};

Paint paint(std::uint32_t argb) { return {themeColour({argb})}; }
// In place of the colour's own alpha, not on top of it.
Paint withAlpha(std::uint32_t argb, double alpha) {
    Colour c = themeColour({argb});
    c.value.a = alpha;
    return {c};
}

}

class ScopePicture::Drawing {
public:
    Drawing(Canvas& canvas, ScopePicture& picture, const ScopeEngine& engine, bool hostDark)
        : canvas_(canvas), picture_(picture), engine_(engine), settings_(engine.settings()), layout_(engine.layout()), colours_(settings_.drawn(hostDark)) {
        const double opacity = settings_.gridOpacity / 100.0;
        line_ = withAlpha(colours_.grid, opacity);
        // Letters are a little stronger than the lines, but go with them at 0.
        label_ = withAlpha(colours_.grid, opacity > 0 ? std::min(1.0, opacity * 1.4) : opacity);
    }

    void background() { canvas_.fill(Shape::of(Rect{0, 0, engine_.size().w, engine_.size().h}), paint(colours_.background)); }
    void grid();
    void axisLabels();
    void meter();
    void bars();

private:
    void bar(int i);
    double lineOf(int i) const;                                    // the middle of a bar's name and readout
    void readoutOf(int i);
    void scale();
    void at(std::string_view s, double x, double y) { canvas_.text(s, {x, y}, kLabelFont, label_); }
    void centred(std::string_view s, double x, double y) {
        const TextMetrics& m = measured(s);
        at(s, x - m.width / 2, y - m.height / 2);
    }
    const TextMetrics& measured(std::string_view s) {
        auto& sizes = picture_.sizes_;
        const auto it = sizes.find(s);
        return it != sizes.end() ? it->second : sizes.emplace(s, picture_.text_->measure(s, kLabelFont)).first->second;
    }

    Canvas& canvas_;
    ScopePicture& picture_;
    const ScopeEngine& engine_;
    const ScopeSettings& settings_;
    const Result& layout_;
    const ColourSet& colours_;
    Paint line_, label_;
};

// Goniometer: the diamond is full scale at gain 1, the vertical axis mid (L+R), the horizontal side (L-R), the diagonals
// left-only and right-only. Lissajous is the same picture turned 45 degrees: a square with left along x, right along y,
// and mid and side on the diagonals.
void ScopePicture::Drawing::grid() {
    const Point c = layout_.plot.centre();
    const double r = layout_.plot.w / 2.0;
    const bool square = settings_.lissajous;

    // The full-scale outline shrunk to `scale`.
    const auto addOutline = [&](Path& path, double scale) {
        const double s = std::round(r * scale);
        if (square) {
            // Half a pixel in, so the one-pixel stroke stays sharp.
            const Rect box{c.x - s + 0.5, c.y - s + 0.5, 2.0 * s - 1.0, 2.0 * s - 1.0};
            addLines(path, {{box.x, box.y}, {box.right(), box.y}, {box.right(), box.bottom()}, {box.x, box.bottom()}}, true);
        } else {
            addLines(path, {{c.x, c.y + s}, {c.x + s, c.y}, {c.x, c.y - s}, {c.x - s, c.y}}, true);
        }
    };

    // One stroke for all of it: the colour is translucent, and crossings would show.
    Path full;
    addOutline(full, 1.0);
    addLines(full, {{c.x + 0.5, c.y - r}, {c.x + 0.5, c.y + r}});
    addLines(full, {{c.x - r, c.y + 0.5}, {c.x + r, c.y + 0.5}});
    const double d = square ? r : r / 2;                           // the diagonals end at the outline
    addLines(full, {{c.x - d, c.y + d}, {c.x + d, c.y - d}});
    addLines(full, {{c.x + d, c.y + d}, {c.x - d, c.y - d}});
    canvas_.stroke(Shape::of(std::move(full)), line_, {.width = 1});

    // Half scale (-6 dB) and, where there is room, quarter scale (-12 dB)
    Path guides;
    addOutline(guides, 0.5);
    if (r >= kMinQuarterRingRadius) addOutline(guides, 0.25);
    canvas_.stroke(Shape::of(std::move(guides)), line_, {.width = 1, .dash = {2, 3}});
}

void ScopePicture::Drawing::axisLabels() {
    const auto [cx, cy] = layout_.plot.centre();
    const double r = layout_.plot.w / 2.0;
    const double off = kLabelInset / 2.0;
    if (settings_.lissajous) {
        // Just outside the square, at the positive end of each axis: L on the right, R on top, M and S off the upper corners.
        centred("L", cx + r + off, cy);
        centred("R", cx, cy + r + off);
        centred("M", cx + r + off, cy + r + off);
        centred("S", cx - r - off, cy + r + off);
    } else {
        // Just outside the diamond: M above the top corner, S beside the side corners, L and R off the middle of the upper edges.
        centred("M", cx, cy + r + off);
        centred("S", cx - r - off, cy);
        centred("S", cx + r + off, cy);
        centred("L", cx - r / 2 - off, cy + r / 2 + off);
        centred("R", cx + r / 2 + off, cy + r / 2 + off);
    }
}

void ScopePicture::Drawing::meter() {
    if (layout_.bars == 0) return;
    for (int i = 0; i < layout_.bars; ++i) {
        const Rect& t = layout_.track[i];
        canvas_.fill(Shape::of(t), withAlpha(colours_.grid, kTrackAlpha));
        if (!settings_.showLabels || !settings_.bandMeters) continue;
        at(kBandNames[i], layout_.vertical ? layout_.legend[i].x : t.x - kRowLabelWidth, lineOf(i) - measured(kBandNames[i]).height / 2);
    }
    if (settings_.showLabels) scale();
}

void ScopePicture::Drawing::bars() {
    for (int i = 0; i < layout_.bars; ++i) {
        bar(i);
        if (settings_.showLabels) readoutOf(i);
    }
}

void ScopePicture::Drawing::bar(int i) {
    const bool vertical = layout_.vertical;
    const Rect& t = layout_.track[i];
    // Along the bar -1 is at `lo` and +1 at `hi`; `across` is its other axis.
    const double lo = vertical ? t.y : t.x;
    const double hi = lo + (vertical ? t.h : t.w);
    const double mid = std::round((lo + hi) / 2.0);
    const double half = (hi - lo) / 2.0;
    const double across = vertical ? t.x : t.y;
    const double thickness = vertical ? t.w : t.h;
    // Slice of the bar starting at `from`, widened by `grow` on both sides.
    const auto slice = [&](double from, double length, double grow, const Paint& p) {
        canvas_.fill(Shape::of(vertical ? Rect{across - grow, from, thickness + 2.0 * grow, length}
                                        : Rect{from, across - grow, length, thickness + 2.0 * grow}), p);
    };

    const ScopeEngine::Bar b = engine_.bar(i);
    if (!b.silent) {
        // Bars of bands take the colours of a trace drawn by band, so the meter doubles as its legend.
        const std::uint32_t positive = settings_.bandTrace && settings_.bandMeters ? colours_.bands[static_cast<std::size_t>(i)] : colours_.trace;
        const double p = mid + b.value * half;
        if (settings_.rangeHold > 0.0) {
            // Where the reading has just been, dim behind the bar
            const double from = mid + b.low * half;
            const double to = mid + b.high * half;
            if (from < mid) slice(from, std::min(to, mid) - from, 0.0, {Role::Red, kRangeAlpha});
            if (to > mid) slice(std::max(from, mid), to - std::max(from, mid), 0.0, withAlpha(positive, kRangeAlpha));
        }
        const Paint ink = b.value >= 0 ? paint(positive) : Paint{Role::Red};
        slice(std::min(mid, p), std::fabs(p - mid), 0.0, ink);
        // Cursor stays visible when the reading sits at the centre.
        slice(std::max(lo, std::min(hi - 2.0, p - 1.0)), 2.0, 1.0, ink);
    }
    slice(mid - 0.5, 1.0, 1.0, withAlpha(colours_.grid, kTickAlpha));
}

double ScopePicture::Drawing::lineOf(int i) const { return (layout_.vertical ? layout_.legend[i] : layout_.track[i]).centre().y; }

void ScopePicture::Drawing::readoutOf(int i) {
    const std::string value = readout(engine_.bar(i));
    const Rect& t = layout_.track[i];
    const Rect& line = layout_.legend[i];
    const double y = lineOf(i);
    if (layout_.vertical && !settings_.bandMeters) {
        centred(value, line.x + line.w / 2.0, y);
        return;
    }
    const TextMetrics& m = measured(value);
    at(value, (layout_.vertical ? line.x + line.w : t.x + t.w + kReadoutWidth) - m.width, y - m.height / 2);
}

void ScopePicture::Drawing::scale() {
    const TextMetrics &low = measured("-1"), &zero = measured("0"), &high = measured("+1");
    const Rect& t = layout_.track[layout_.bars - 1];
    if (layout_.vertical) {
        // Right-aligned in a column on the outer edge of the strip
        const double right = layout_.position == MeterLeft ? layout_.meter.x + kMeterPad + kScaleWidth - 4.0
                                                           : layout_.meter.right() - kMeterPad;
        at("+1", right - high.width, t.y + t.h - high.height);
        at("0", right - zero.width, std::round(t.y + t.h / 2.0) - zero.height / 2);
        at("-1", right - low.width, t.y);
    } else {
        const double y = t.y - kBarGap / 2.0 - kScaleHeight + 1.0;
        at("-1", t.x, y);
        at("0", std::round(t.x + t.w / 2.0) - zero.width / 2, y);
        at("+1", t.x + t.w - high.width, y);
    }
}

std::string readout(const ScopeEngine::Bar& bar) {
    if (bar.silent) return "--";
    const std::string text = num::fixed(bar.value, 2);
    return text.starts_with('-') ? text : "+" + text;
}

void ScopePicture::draw(Canvas& canvas, const ScopeEngine& engine, bool hostDark, const Rect& dirty) {
    const ScopeSettings& settings = engine.settings();
    const Result& layout = engine.layout();
    Drawing drawing(canvas, *this, engine, hostDark);
    if (!settings.glass) drawing.background();
    if (!layout.plot.empty() && intersects(dirty, layout.plot.inset(-kLabelInset, -kLabelInset))) {
        if (settings.showGrid) drawing.grid();
        if (layout.axisLabels) drawing.axisLabels();
    }
    if (!layout.meter.empty() && intersects(dirty, layout.meter)) drawing.meter();
}

void ScopePicture::drawBars(Canvas& canvas, const ScopeEngine& engine, bool hostDark) { Drawing(canvas, *this, engine, hostDark).bars(); }

JL_COMPONENT_END
