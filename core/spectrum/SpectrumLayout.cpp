#include "spectrum/SpectrumLayout.h"
#include <algorithm>
#include <cmath>
#include "common/Numbers.h"

JL_COMPONENT_BEGIN(spectrum)

namespace {
constexpr double kDbThickness = 42.0;             // for "-80" beside the plot
constexpr double kDbThicknessBelow = 22.0;        // under an upright one

// 1..10 of 1e3, 2e3...
double mantissaOf(double hz) { return hz / std::pow(10.0, std::floor(std::log10(hz) + 1e-9)); }
bool isNearly(double a, double b) { return std::fabs(a - b) < 1e-6; }

// Which labels go first; 4 is a grid line only.
int rankOf(const FrequencyAxis& axis, double hz) {
    if (axis.scale == FreqScaleLinear) return 1;
    const double m = mantissaOf(hz);
    if (isNearly(m, 1.0)) return 1;
    if (isNearly(m, 2.0) || isNearly(m, 5.0)) return 2;
    for (const double k : {3.0, 4.0, 6.0, 8.0})
        if (isNearly(m, k)) return 3;
    return 4;
}

// Kept inside; what doesn't fit starts at the start.
double keptInside(double start, double size, double length) { return std::max(0.0, std::min(start, length - size)); }
}

double FrequencyAxis::fractionOf(double hz) const {
    const double lo = freqScalePos(scale, minHz), hi = freqScalePos(scale, maxHz);
    return (freqScalePos(scale, hz) - lo) / (hi - lo);
}
double FrequencyAxis::hzAt(double fraction) const {
    const double lo = freqScalePos(scale, minHz), hi = freqScalePos(scale, maxHz);
    return freqScaleHz(scale, lo + (hi - lo) * fraction);
}

FrequencyAxis frequencyAxis(const DisplaySettings& display, double sampleRate) {
    FrequencyAxis axis{display.freqScale, display.axisMinHz, display.axisMaxHz};
    if (display.nyquistCap) {
        const double nyquist = (sampleRate > 0 ? sampleRate : 44100.0) * 0.5;
        axis.minHz = std::min(axis.minHz, nyquist - 1);
        axis.maxHz = std::min(axis.maxHz, nyquist);
    }
    return axis;
}

std::vector<double> frequencyTicks(const FrequencyAxis& axis, double length) {
    std::vector<double> ticks;
    if (length <= 1.0) return ticks;
    if (axis.scale == FreqScaleLinear) {
        const double target = (axis.maxHz - axis.minHz) * 50.0 / length;
        const double p = std::pow(10.0, std::floor(std::log10(target)));
        double step = 10.0 * p;
        for (const double m : {1.0, 2.0, 5.0}) {
            if (m * p >= target) { step = m * p; break; }
        }
        for (double hz = std::ceil(axis.minHz / step) * step; hz <= axis.maxHz + 0.5; hz += step) ticks.push_back(hz);
        return ticks;
    }
    for (int e = 1; e <= 5; ++e) {
        const double decade = std::pow(10.0, e);
        // Per decade: the soft-log scale squeezes the low ones.
        const double oneToTwo = length * (axis.fractionOf(2.0 * decade) - axis.fractionOf(decade));
        std::vector<double> mantissas = {1, 2, 3, 4, 5, 6, 7, 8, 9};
        if (oneToTwo >= 48.0) mantissas.push_back(1.5);
        if (oneToTwo >= 120.0) mantissas.insert(mantissas.end(), {1.25, 1.75});
        std::ranges::sort(mantissas);
        for (const double m : mantissas) {
            const double hz = m * decade;
            if (hz < axis.minHz) continue;
            if (hz > axis.maxHz) break;
            ticks.push_back(hz);
        }
    }
    return ticks;
}

bool isDecade(double hz) { return isNearly(mantissaOf(hz), 1.0); }

std::string tickText(double hz) { return hz >= 1000.0 ? num::significant(hz / 1000.0, 6) + "k" : num::significant(hz, 6); }

std::vector<AxisLabel> frequencyLabels(const FrequencyAxis& axis, const std::vector<double>& ticks, double length, bool upright,
                                       TextMeasurer& measurer) {
    const double pad = upright ? 6.0 : 14.0;
    const auto extentOf = [upright](const AxisLabel& l) { return upright ? l.size.h : l.size.w; };
    std::vector<AxisLabel> placed;
    for (int rank = 1; rank <= 3; ++rank) {
        for (const double hz : ticks) {
            if (rankOf(axis, hz) != rank) continue;
            AxisLabel label{.text = tickText(hz), .decade = axis.scale != FreqScaleLinear && isDecade(hz)};
            const TextMetrics m = measurer.measure(label.text, label.decade ? kDecadeLabelFont : kLabelFont);
            label.size = {m.width, m.height};
            const double extent = extentOf(label);
            label.start = keptInside(length * axis.fractionOf(hz) - extent / 2, extent, length);
            const bool clear = std::ranges::none_of(placed, [&](const AxisLabel& other) {
                return label.start < other.start + extentOf(other) + pad && other.start < label.start + extent + pad;
            });
            if (clear) placed.push_back(std::move(label));
        }
    }
    return placed;
}

std::vector<DbGuide> dbGuides(int topDb, int rangeDb) {
    std::vector<DbGuide> guides;
    if (rangeDb <= 0) return guides;
    const int step = rangeDb > 90 ? 20 : 10;
    const int start = static_cast<int>(std::floor(static_cast<double>(topDb) / step)) * step;   // at or below the top
    for (int db = start; db > topDb - rangeDb; db -= step) guides.push_back({db, std::to_string(db) + (db == start ? " dB" : "")});
    return guides;
}
// Single precision: a line can sit a point elsewhere without it.
double levelOf(const DbGuide& guide, int topDb, int rangeDb) {
    const float range = static_cast<float>(rangeDb), floorDb = static_cast<float>(topDb) - range;
    return (static_cast<float>(guide.db) - floorDb) / range;
}

double dbColumnWidth(int topDb, int rangeDb, TextMeasurer& measurer) {
    double widest = 0;
    for (const DbGuide& guide : dbGuides(topDb, rangeDb)) widest = std::max(widest, measurer.measure(guide.text, kLabelFont).width);
    return std::max(kDbThickness, std::ceil(kDbLabelGap + widest + 2.0));
}

AxisRoom axisRoom(const ViewSettings& settings, Size panel, TextMeasurer& measurer) {
    AxisRoom room;
    room.db = settings.showDbGuides && (settings.vertical ? panel.h > 50.0 : panel.w > 80.0);
    room.frequency = settings.showFreqAxis && (settings.vertical ? panel.w > 80.0 : panel.h > 50.0);
    if (settings.vertical) room.length = panel.h - (room.db ? kDbThicknessBelow : 0.0);
    else room.length = panel.w - (room.db ? dbColumnWidth(settings.topDb, settings.rangeDb, measurer) : 0.0);
    return room;
}

int autoBarCount(const ViewSettings& settings, Size panel, TextMeasurer& measurer) {
    const double pitch = settings.display.drawMode == DrawModeCurve ? kCurvePointPitch : kAutoBarPitch;
    const std::int64_t fitting = num::toInt64(std::floor(axisRoom(settings, panel, measurer).length / pitch));
    return static_cast<int>(std::clamp<std::int64_t>(fitting, 16, kMaxBarCount));
}

std::vector<BarSpan> barSpans(std::size_t count, double length, int gapPercent, double scale) {
    if (!(scale > 0)) scale = 1.0;
    const double slot = length / static_cast<double>(count), pixel = hairline(scale);
    double gap = snap(std::max(0.0, std::min(slot * (gapPercent / 100.0), slot - 1.0)), scale);
    if (gapPercent > 0 && gap < pixel) gap = pixel;
    const double lead = std::floor(gap * scale / 2.0) / scale;

    std::vector<BarSpan> spans(count);
    for (std::size_t i = 0; i < count; ++i) {
        const double a = snap(static_cast<double>(i) * slot, scale), b = snap(static_cast<double>(i + 1) * slot, scale);
        spans[i] = {a + lead, (b - a) - gap};
        if (spans[i].thickness < pixel) spans[i] = {a, std::max(pixel, b - a)};   // too narrow for a gap
    }
    return spans;
}
Rect barRect(const Plot& plot, const BarSpan& span, double level) {
    if (plot.upright) return {plot.origin.x, plot.origin.y + span.offset, level * plot.height, span.thickness};
    return {plot.origin.x + span.offset, plot.origin.y, span.thickness, level * plot.height};
}
Rect peakRect(const Plot& plot, const BarSpan& span, double level) {
    constexpr double kThickness = 2.0;
    if (plot.upright) return {plot.origin.x + level * plot.height, plot.origin.y + span.offset, kThickness, span.thickness};
    return {plot.origin.x + span.offset, plot.origin.y + level * plot.height, span.thickness, kThickness};
}

BarLabels barLabels(const DisplaySettings& display, const FrequencyAxis& axis, std::size_t count, TextMeasurer& measurer) {
    BarLabels out;
    out.labels.reserve(count);
    const bool ofBands = display.bands.size() == count;
    for (std::size_t i = 0; i < count; ++i) {
        std::string text = ofBands ? display.bands[i].label
                                   : filterbank::compactHz(axis.hzAt((static_cast<double>(i) + 0.5) / static_cast<double>(count)));
        const TextMetrics m = measurer.measure(text, kBarLabelFont);
        out.widest = std::max(out.widest, m.width);
        out.highest = std::max(out.highest, m.height);
        out.labels.push_back({std::move(text), {m.width, m.height}});
    }
    out.widest = std::ceil(out.widest);
    out.highest = std::ceil(out.highest);
    return out;
}

BarLabelLanes barLabelLanes(const BarLabels& labels, double length, double across, bool upright) {
    const double slot = length / static_cast<double>(labels.labels.size());
    const double need = (upright ? labels.highest : labels.widest + 3.0) + 1.0;
    BarLabelLanes out;
    out.size = upright ? labels.widest + 4.0 : labels.highest;
    if (slot < need && across >= (upright ? 160.0 : 90.0)) out.lanes = 2;
    out.stride = static_cast<std::size_t>(std::max<std::int64_t>(1, num::toInt64(std::ceil(need / (out.lanes * slot)))));
    return out;
}

std::vector<PlacedLabel> placeBarLabels(const BarLabels& labels, const BarLabelLanes& lanes, double length, bool upright) {
    std::vector<PlacedLabel> placed;
    const double slot = length / static_cast<double>(labels.labels.size());
    double laneEnd[2] = {-1000.0, -1000.0};
    std::size_t turn = 0;
    for (std::size_t i = 0; i < labels.labels.size(); i += lanes.stride, ++turn) {
        const Size size = labels.labels[i].size;
        const double extent = upright ? size.h : size.w;
        const int lane = lanes.lanes > 1 ? static_cast<int>(turn % 2) : 0;
        const double start = keptInside((static_cast<double>(i) + 0.5) * slot - extent / 2, extent, length);
        if (start < laneEnd[lane] + 1.0) continue;               // it would touch the one before
        laneEnd[lane] = start + extent;
        placed.push_back({i, start, lane});
    }
    return placed;
}

JL_COMPONENT_END
