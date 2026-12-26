//
//  BarPicture.cpp
//  core/levelmeter
//

#include "levelmeter/BarPicture.h"
#include "common/Numbers.h"
#include "levelmeter/MeterScale.h"
#include <algorithm>
#include <cmath>
#include <optional>
#include <string>

JL_COMPONENT_BEGIN(levelmeter)

using namespace meter_layout;

namespace {

constexpr const char *kNothing = "\u2013";   // where there is no number

Font digits(double size, int weight = 0) { return { .size = size, .weight = weight, .fixedDigits = true }; }

std::string formatDb(double db) {
    if (!std::isfinite(db) || db <= -99.0) return kNothing;
    if (std::fabs(db) < 0.05) return "0.0";
    return num::fixed(db, 1);
}

// Bars

struct Zones {
    double warnPos, overPos;   // 0..1 along the bar
    uint32_t safe, warn, over;
};

// The part of `bar` from position a to b (0 = floor end, 1 = top end).
Rect slice(const Rect &bar, bool vertical, double a, double b) {
    a = std::max(0.0, std::min(1.0, a));
    b = std::max(0.0, std::min(1.0, b));
    if (b <= a) return {};
    if (vertical) return { bar.x, bar.bottom() - b * bar.h, bar.w, (b - a) * bar.h };
    return { bar.x + a * bar.w, bar.y, (b - a) * bar.w, bar.h };
}

// Fill positions a..b of the bar in zone colours.
void fillZones(const Pen &pen, const Rect &bar, bool vertical, double a, double b, const Zones &z, double alpha) {
    const double edges[4] = { 0.0, z.warnPos, z.overPos, 1.0 };
    const uint32_t colors[3] = { z.safe, z.warn, z.over };
    for (int i = 0; i < 3; ++i) {
        const double lo = std::max(a, edges[i]), hi = std::min(b, edges[i + 1]);
        if (hi > lo) pen.fill(slice(bar, vertical, lo, hi), ink(colors[i], alpha));
    }
}

uint32_t zoneColor(double pos, const Zones &z) {
    return pos >= z.overPos ? z.over : (pos >= z.warnPos ? z.warn : z.safe);
}

// Thin line across the bar at `pos`.
void drawMarker(const Pen &pen, const Rect &bar, bool vertical, double pos, double thickness, const Paint &p) {
    pos = std::max(0.0, std::min(1.0, pos));
    if (vertical) {
        const double y = bar.bottom() - pos * bar.h;
        pen.fill({ bar.x, std::min(bar.bottom() - thickness, std::max(bar.y, y - thickness / 2.0)), bar.w, thickness }, p);
    } else {
        const double x = bar.x + pos * bar.w;
        pen.fill({ std::min(bar.right() - thickness, std::max(bar.x, x - thickness / 2.0)), bar.y, thickness, bar.h }, p);
    }
}

// LED look: background-coloured gaps across the bar every few points.
void drawSegmentGaps(const Pen &pen, const Rect &bar, bool vertical, const Paint &background) {
    const double period = 4.0, gap = 1.0;
    if (vertical) {
        for (double y = bar.bottom() - period; y > bar.y; y -= period) pen.fill({ bar.x, y, bar.w, gap }, background);
    } else {
        for (double x = bar.x + period; x < bar.right(); x += period) pen.fill({ x - gap, bar.y, gap, bar.h }, background);
    }
}

struct BarValues {
    double solid;      // dB: the main fill
    double light;      // dB: lighter extension above it (peak over RMS); <= solid for none
    double hold;       // dB: marker; floor for none
};

void drawBar(const Pen &pen, const Rect &bar, bool vertical, const BarScale &scale, const BarValues &v, const Zones &z,
             const DisplaySettings &s) {
    const Palette &p = s.palette;
    pen.canvas.pushClip(Shape::rounded(bar, 1.5));
    pen.fill(bar, ink(p.text, p.dark ? 0.07 : 0.09));

    const double solid = scale.position(v.solid);
    const double light = scale.position(v.light);
    if (light > solid) {
        // Peak above the RMS: a faint full-width tint plus a slim column in
        // full colour down the middle, so both readings stay distinct.
        const Rect column = vertical ? bar.inset(std::floor(bar.w * 0.32), 0) : bar.inset(0, std::floor(bar.h * 0.32));
        fillZones(pen, bar, vertical, solid, light, z, 0.14);
        fillZones(pen, column, vertical, solid, light, z, 1.0);
    }
    if (solid > 0) {
        fillZones(pen, bar, vertical, 0.0, solid, z, 1.0);
        // Brighter leading edge so the level reads crisply.
        drawMarker(pen, bar, vertical, solid, 1.0, ink(zoneColor(solid, z)));
    }
    if (s.segments) drawSegmentGaps(pen, bar, vertical, ink(p.background | 0xFF000000u));
    const double hold = scale.position(v.hold);
    if (hold > 0 && hold >= std::max(solid, light) - 1e-6) drawMarker(pen, bar, vertical, hold, 2.0, ink(zoneColor(hold, z)));
    pen.canvas.pop();
}

// Scales

void drawScaleTicks(const Pen &pen, const Rect &area, bool vertical, const BarScale &scale, const DisplaySettings &s,
                    bool bothSides) {
    const double ts = s.textScale;
    const Font font = digits(8.5 * ts);
    const Paint label = ink(s.palette.text, 0.62);
    const double length = vertical ? area.h : area.w;
    const double labelPx = (vertical ? 12.0 : 26.0) * ts;
    // From the first number on, the ticks have its colour.
    Paint line = ink(s.palette.text, 0.35);
    // End labels are pulled inside the scale; skip any that would then
    // overlap the label drawn before them.
    std::optional<Rect> lastLabel;
    const auto draw = [&](const BarScale::Tick &t, const Rect &box, Align align) {
        const Rect room = vertical ? box.inset(0, 1) : box.inset(3, 0);
        if (lastLabel && intersects(room, *lastLabel)) return;
        lastLabel = room;
        pen.text((t.label > 0 ? "+" : "") + std::to_string(t.label), box, font, label, align);
        line = label;
    };
    for (const BarScale::Tick &t : scale.ticks(length, labelPx)) {
        const double tick = t.major ? 3.0 : 2.0;
        if (vertical) {
            const double y = std::round(area.bottom() - t.pos * length);
            pen.fill({ area.x, y - 0.5, tick, 1.0 }, line);
            if (bothSides) pen.fill({ area.right() - tick, y - 0.5, tick, 1.0 }, line);
            if (!t.major) continue;
            const double boxH = 12.0 * ts;
            // Keep the end labels inside the scale.
            const double top = std::max(area.y - boxH / 2, std::min(area.bottom() - boxH * 0.67, y - boxH / 2));
            draw(t, { area.x + (bothSides ? 3 : 4), top, area.w - (bothSides ? 6 : 4), boxH }, bothSides ? Align::Centre : Align::Left);
        } else {
            const double x = std::round(area.x + t.pos * length);
            pen.fill({ x - 0.5, area.y, 1.0, tick }, line);
            pen.fill({ x - 0.5, area.bottom() - tick, 1.0, tick }, line);
            if (!t.major) continue;
            const double left = std::max(area.x - 4, std::min(area.right() - 24 * ts, x - 14 * ts));
            draw(t, { left, area.y, 28 * ts, area.h }, Align::Centre);
        }
    }
}

// Figures

// Correlation (-1..+1) or balance (L..R) strip.
void drawStereoRow(const Pen &pen, const Rect &row, double value, bool silent, bool balance, const DisplaySettings &s) {
    const Palette &p = s.palette;
    const Font font = digits(8.5 * s.textScale);
    const Paint dim = ink(p.text, 0.62);
    const double labelW = 22.0 * s.textScale;
    pen.text(balance ? "L" : "-1", { row.x, row.y, labelW, row.h }, font, dim);
    pen.text(balance ? "R" : "+1", { row.right() - labelW, row.y, labelW, row.h }, font, dim);

    const double barH = 5.0;
    const Rect track{ row.x + labelW, std::round(row.centre().y - barH / 2.0), row.w - 2 * labelW, barH };
    pen.fillRounded(track, 1.5, ink(p.text, p.dark ? 0.08 : 0.10));
    const double mid = std::round(track.centre().x);
    const double half = track.w / 2.0;
    if (!silent) {
        // Balance: full deflection at 12 dB difference.
        const double v = balance ? std::max(-1.0, std::min(1.0, value / 12.0)) : value;
        const double x = mid + v * half;
        uint32_t c;
        if (balance) c = std::fabs(value) > 3.0 ? p.warn : p.safe;
        else c = value < 0 ? p.over : (value < 0.3 ? p.warn : p.safe);
        pen.fill({ std::min(mid, x), track.y, std::fabs(x - mid), barH }, ink(c, 0.9));
        pen.fill({ std::max(track.x, std::min(track.right() - 2, x - 1)), track.y - 2, 2, barH + 4 }, ink(c));
    }
    pen.fill({ mid - 0.5, track.y - 1, 1, barH + 2 }, ink(p.text, 0.5));
}

void drawStatCell(const Pen &pen, const Rect &cell, std::string_view label, std::string_view value, std::string_view unit,
                  const Paint &valueColor, const DisplaySettings &s) {
    const double t = s.textScale;
    const double labelW = 24.0 * t, unitW = 30.0 * t;
    const Paint dim = ink(s.palette.text, 0.55);
    pen.text(label, { cell.x, cell.y, labelW, cell.h }, { .size = 8.5 * t, .weight = 600 }, dim, Align::Left);
    pen.text(value, { cell.x + labelW, cell.y, cell.w - labelW - unitW, cell.h }, digits(11.0 * t, 600), valueColor, Align::Right);
    pen.text(unit, { cell.right() - unitW + 3, cell.y, unitW - 3, cell.h }, { .size = 8.0 * t }, dim, Align::Left);
}

void drawStats(const Pen &pen, const Result &L, const DisplaySettings &s, const Snapshot &snap) {
    const Palette &p = s.palette;
    const Rect &st = L.stats;
    const Paint fg = ink(p.text, 0.95);
    const bool measured = std::isfinite(snap.integrated);
    const std::string integrated = formatDb(snap.integrated), truePeak = formatDb(snap.truePeakMaxDb);
    const char *tpLabel = s.truePeak ? "TP" : "PK";
    const char *tpUnit = s.truePeak ? "dBTP" : "dBFS";
    const Paint tpColor = snap.truePeakMaxDb > -1.0 ? ink(p.over) : fg;
    const double rowH = L.m.statsRow;
    if (!L.statsTwoColumns) {
        drawStatCell(pen, { st.x, st.y, st.w, rowH }, "I", integrated, "LUFS", fg, s);
        drawStatCell(pen, { st.x, st.y + rowH + 1, st.w, rowH }, tpLabel, truePeak, tpUnit, tpColor, s);
        return;
    }
    const double colW = std::floor((st.w - 8.0) / 2.0);
    const double right = st.x + colW + 8.0, below = st.y + (rowH + 1);
    const std::string range = measured ? num::fixed(snap.range, 1) : kNothing;
    const std::string plr = measured && snap.truePeakMaxDb > -99 ? num::fixed(snap.truePeakMaxDb - snap.integrated, 1) : kNothing;
    drawStatCell(pen, { st.x, st.y, colW, rowH }, "I", integrated, "LUFS", fg, s);
    drawStatCell(pen, { right, st.y, colW, rowH }, "LRA", range, "LU", fg, s);
    drawStatCell(pen, { st.x, below, colW, rowH }, tpLabel, truePeak, tpUnit, tpColor, s);
    drawStatCell(pen, { right, below, colW, rowH }, "PLR", plr, "LU", fg, s);
}

// The two layers

void drawStill(const Pen &pen, const Result &L, const DisplaySettings &s, const BarScale &levelScale, const BarScale &loudScale) {
    const Palette &p = s.palette;
    const double t = s.textScale;
    if (!L.scale.empty()) drawScaleTicks(pen, L.scale, L.vertical, levelScale, s, true);
    if (!L.loudnessScale.empty()) drawScaleTicks(pen, L.loudnessScale, L.vertical, loudScale, s, false);

    // Labels under (or beside) the bars, and the scale unit
    static constexpr const char *kNames[BarCount] = { "L", "R", "M", "S" };
    for (int i = 0; i < BarCount; ++i) {
        if (!L.label[i].empty() && !L.bar[i].empty()) pen.text(kNames[i], L.label[i], { .size = 9 * t, .weight = 600 }, ink(p.text, 0.6));
    }
    if (!L.vertical || L.scale.empty()) return;
    const std::string unit = s.scale == ScaleType::Dbfs ? "dB" : "K-" + std::to_string((int)-s.kReference());
    pen.text(unit, { L.scale.x, L.label[BarL].y, L.scale.w, L.m.labelSize }, digits(8 * t), ink(p.text, 0.45));
    if (!L.loudnessScale.empty()) {
        pen.text("LUFS", { L.loudnessScale.x, L.label[BarS].y, L.loudnessScale.w, L.m.labelSize }, digits(8 * t), ink(p.text, 0.45));
    }
}

void drawBarsOnly(const Pen &pen, const Result &L, const DisplaySettings &s, const Snapshot &snap, const BarScale &levelScale,
                  const BarScale &loudScale) {
    const Palette &p = s.palette;
    const Zones levelZones{ levelScale.position(s.warnStart()), levelScale.position(s.overStart()), p.safe, p.warn, p.over };
    // Loudness bars: their own colour up to the target, warning colour above.
    const double targetPos = loudScale.position(s.loudnessTarget);
    const Zones loudZones{ targetPos, 2.0, p.loudness, p.warn, p.over };

    for (int c = 0; c < 2; ++c) {
        if (L.bar[c].empty()) continue;
        const ChannelReading &r = snap.ch[c];
        BarValues v;
        switch (s.barMode) {
            case BarMode::Peak: v = { r.peakDb, kFloorDb, r.holdDb }; break;
            case BarMode::Rms:  v = { r.rmsDb, kFloorDb, kFloorDb }; break;
            default:            v = { r.rmsDb, r.peakDb, r.holdDb }; break;
        }
        drawBar(pen, L.bar[c], L.vertical, levelScale, v, levelZones, s);
    }
    for (int i = BarM; i <= BarS; ++i) {
        const Rect &bar = L.bar[i];
        if (bar.empty()) continue;
        const double v = i == BarM ? snap.momentary : snap.shortTerm;
        drawBar(pen, bar, L.vertical, loudScale, { std::isfinite(v) ? v : kFloorDb, kFloorDb, kFloorDb }, loudZones, s);
        // Target marker
        drawMarker(pen, L.vertical ? bar.inset(-2, 0) : bar.inset(0, -2), L.vertical, targetPos, 1.0, ink(p.text, 0.8));
    }
}

void drawNumbers(const Pen &pen, const Result &L, const DisplaySettings &s, const Snapshot &snap) {
    const Palette &p = s.palette;
    // Clip lights
    for (int c = 0; c < 2; ++c) {
        if (L.clip[c].empty() || L.bar[c].empty()) continue;
        pen.fillRounded(L.clip[c], 1.5, snap.ch[c].clip ? ink(p.over) : ink(p.text, p.dark ? 0.12 : 0.14));
    }

    // Readouts: session peak for L / R, current loudness for M / S
    const Font font = digits(10 * s.textScale, 600);
    for (int i = 0; i < BarCount; ++i) {
        const Rect &box = L.readout[i];
        if (box.empty() || L.bar[i].empty()) continue;
        if (i <= BarR) {
            const ChannelReading &r = snap.ch[i];
            if (r.clip) pen.fillRounded(box.inset(1, 0), 2.5, ink(p.over));
            pen.text(formatDb(r.maxDb), box, font, r.clip ? ink(0xFFFFFFFF) : ink(p.text, 0.92));
        } else {
            const double v = i == BarM ? snap.momentary : snap.shortTerm;
            const bool above = std::isfinite(v) && v > s.loudnessTarget;
            pen.text(formatDb(v), box, font, above ? ink(p.warn) : ink(p.text, 0.92));
        }
    }

    if (!L.stats.empty()) drawStats(pen, L, s, snap);
    if (!L.correlation.empty()) {
        drawStereoRow(pen, L.correlation, snap.correlation, snap.stereoSilent && snap.channels != 1, false, s);
    }
    if (!L.balance.empty()) drawStereoRow(pen, L.balance, snap.balanceDb, snap.stereoSilent, true, s);
}

} // namespace

Result barLayout(Size panel, const DisplaySettings &s) {
    Input in;
    in.width = panel.w;
    in.height = panel.h;
    in.orientation = s.orientation;
    in.readouts = s.showReadouts;
    in.loudness = s.showLoudness;
    in.correlation = s.showCorrelation;
    in.balance = s.showBalance;
    in.text = s.textScale;
    return layout(in);
}

void drawBars(const Pen &pen, const Result &layout, const DisplaySettings &s, const Snapshot &snap, Pass pass) {
    const bool live = pass == Pass::All || pass == Pass::Live;
    const BarScale levelScale(s.floorDb, s.spacing, s.kReference());
    const BarScale loudScale(s.floorDb, s.spacing, 0.0);
    if (live) drawBarsOnly(pen, layout, s, snap, levelScale, loudScale);
    if (pass == Pass::All || pass == Pass::Static) drawStill(pen, layout, s, levelScale, loudScale);
    if (live) drawNumbers(pen, layout, s, snap);
}

JL_COMPONENT_END
