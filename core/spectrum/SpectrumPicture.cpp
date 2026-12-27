#include "spectrum/SpectrumPicture.h"
#include <algorithm>
#include <array>
#include <cmath>
#include "common/Numbers.h"

JL_COMPONENT_BEGIN(spectrum)

namespace {
using Segment = PathSegment::Kind;

constexpr Rgba kWhite{1, 1, 1, 1}, kBlack{0, 0, 0, 1}, kGrey{0.5, 0.5, 0.5, 1};

// Frequency lines take these shares of the grid's opacity: the decades stand
// out without glaring, the lines between them recede further.
constexpr double kDecadeGridAlpha = 0.7, kMinorGridAlpha = 0.45;
// The live curve is the strong line; peak hold a thin, faded one in the same
// colour.
constexpr double kLiveLineWidth = 1.75, kPeakLineWidth = 1.0, kPeakLineAlpha = 0.45;
constexpr double kSideLineWidth = 1.5;
// LED segments: the unlit ones, and one the level has just left on top of that.
constexpr double kLedUnlitAlpha = 0.08, kLedGlowStart = 0.34;

Paint paint(Rgba c) { return {Colour{c, ColourSpace::DisplayP3}, 1}; }
Rgba withAlpha(Rgba c, double alpha) { return {c.r, c.g, c.b, alpha}; }
double limited(float level) { return level < 0 ? 0 : (level > 1 ? 1 : level); }

Shape line(Point a, Point b) { return Shape::of(Path{{Segment::Move, a, {}, {}}, {Segment::Line, b, {}, {}}}); }
void addRect(Path& path, const Rect& r) {
    path.push_back({Segment::Move, {r.x, r.y}, {}, {}});
    path.push_back({Segment::Line, {r.right(), r.y}, {}, {}});
    path.push_back({Segment::Line, {r.right(), r.bottom()}, {}, {}});
    path.push_back({Segment::Line, {r.x, r.bottom()}, {}, {}});
    path.push_back({Segment::Close, {}, {}, {}});
}

// Along the level axis, from the floor to the top of `area`, in Display P3.
Gradient upwards(const Rect& area, bool upright, Rgba from, Rgba to) {
    Gradient g;
    g.from = {area.x, area.y};
    g.to = upright ? Point{area.right(), area.y} : Point{area.x, area.bottom()};
    g.stops = {{0, {from, ColourSpace::DisplayP3}}, {1, {to, ColourSpace::DisplayP3}}};
    g.extendStart = g.extendEnd = true;
    return g;
}

// The bar colour's complementary hue, so the side channel reads as a separate
// signal in every theme.
Rgba sideColour(Rgba base) {
    Hsb c = toHsb(base);
    c.h += 0.5;
    if (c.h >= 1.0) c.h -= 1.0;
    return fromHsb({c.h, std::max(c.s, 0.55), std::max(c.b, 0.75)});
}

bool hasColourBars(int curveStyle) { return curveStyle == CurveStyleColorBars || curveStyle == CurveStyleLineColorBars; }
}

std::string readoutHz(double hz) {
    if (hz >= 10000.0) return num::fixed(hz / 1000.0, 1) + " kHz";
    if (hz >= 1000.0) return num::fixed(hz / 1000.0, 2) + " kHz";
    return num::fixed(hz, 0) + " Hz";
}

std::string noteName(double hz) {
    if (hz <= 0) return {};
    static constexpr const char* kNames[] = {"C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B"};
    const double midi = 69.0 + 12.0 * std::log2(hz / 440.0);
    const std::int64_t nearest = std::llround(midi);
    const std::int64_t cents = std::llround((midi - static_cast<double>(nearest)) * 100.0);
    return kNames[((nearest % 12) + 12) % 12] + std::to_string(nearest / 12 - 1) + (cents < 0 ? " " : " +") + std::to_string(cents) + "\u00A2";
}

void SpectrumPicture::apply(ViewSettings settings) {
    _settings = std::move(settings);
    _barLabels.reset();
}

bool SpectrumPicture::setSampleRate(double rate) {
    if (rate == _sampleRate) return false;
    _sampleRate = rate;
    _barLabels.reset();
    return true;
}

void SpectrumPicture::setLevels(std::span<const float> bars, std::span<const float> shadow, std::span<const float> peaks, std::span<const float> side) {
    _bars.assign(bars.begin(), bars.end());
    _shadow.assign(shadow.begin(), shadow.end());
    _peaks.assign(peaks.begin(), peaks.end());
    _side.assign(side.begin(), side.end());
}

void SpectrumPicture::clearLevels() {
    for (std::vector<float>* levels : {&_bars, &_shadow, &_peaks, &_side}) std::ranges::fill(*levels, 0.0f);
    _glow.clear();
}

std::optional<int> SpectrumPicture::fittingBars(Size panel) const {
    if (!_settings.display.autoBars) return std::nullopt;
    return barsFor(panel);
}

SpectrumPicture::Colours SpectrumPicture::coloursFor(bool hostIsDark) const {
    Colours c;
    c.dark = pinnedDark(_settings.colorMode, !_followsHost).value_or(hostIsDark);
    c.base = Argb{c.dark ? _settings.barColorDark : _settings.barColorLight}.rgba();
    c.background = Argb{c.dark ? _settings.bgColorDark : _settings.bgColorLight}.rgba();
    // White on a dark background, black on a light one.
    c.ink = 0.2126 * c.background.r + 0.7152 * c.background.g + 0.0722 * c.background.b < 0.5 ? kWhite : kBlack;
    c.grid = withAlpha(Argb{c.dark ? _settings.gridColorDark : _settings.gridColorLight}.rgba(), std::clamp(_settings.gridOpacity / 100.0, 0.0, 1.0));
    // Labels must stay readable whatever the grid looks like, so they don't
    // take its colour or opacity (a theme's grid is often a dark grey meant to
    // recede): they are the background pushed most of the way to the ink.
    c.label = mix(c.background, c.ink, 0.62);
    c.decadeLabel = mix(c.background, c.ink, 0.92);
    c.shadow = mix(c.base, kGrey, 0.6);
    c.peak = c.dark ? mix(c.base, kWhite, 0.7) : mix(c.base, kBlack, 0.5);
    return c;
}

void SpectrumPicture::draw(Canvas& canvas, const Frame& frame) {
    _glowing = false;
    const Size panel = frame.panel;
    const Colours c = coloursFor(frame.hostIsDark);
    if (!_settings.glass && !_transparent) canvas.fill(Shape::of(Rect{0, 0, panel.w, panel.h}), paint(c.background));
    if (_bars.empty()) { drawPlaceholder(canvas, panel); return; }

    const bool upright = _settings.vertical, curve = _settings.display.drawMode == DrawModeCurve;
    const FrequencyAxis axis = frequencyAxis(_settings.display, _sampleRate);
    const AxisRoom room = axisRoom(_settings, panel, *_measurer);

    // Bars mark the frequency axis themselves, so each gets a label instead of
    // grid lines.
    const bool ofBars = room.frequency && !curve;
    double labelMargin = upright ? 42.0 : 22.0;
    BarLabelLanes lanes;
    if (ofBars) {
        if (room.length <= 1.0) return;
        if (!_barLabels || _barLabels->labels.size() != _bars.size()) _barLabels = barLabels(_settings.display, axis, _bars.size(), *_measurer);
        lanes = barLabelLanes(*_barLabels, room.length, upright ? panel.w : panel.h, upright);
        labelMargin = lanes.lanes * lanes.size + (upright ? 4.0 : 2.0);
    }
    if (!room.frequency) labelMargin = 0;

    Plot plot{.length = room.length, .height = (upright ? panel.w : panel.h) - labelMargin, .upright = upright};
    plot.origin = {0.0, upright ? panel.h - room.length : labelMargin};
    if (plot.length <= 1.0 || plot.height <= 1.0) return;

    if (ofBars) drawBarLabels(canvas, plot, lanes, c);
    else if (room.frequency) drawFrequencyAxis(canvas, plot, axis, c);
    if (room.db) drawDbGuides(canvas, plot, panel, c);

    if (curve) drawCurve(canvas, plot, c);
    else drawBars(canvas, plot, frame.scale, frame.now, c);

    if (!frame.mouse) return;
    if (const auto reading = readingAt(plot, *frame.mouse)) drawReadout(canvas, plot, axis, *reading, frame, room.frequency && curve, c);
}

void SpectrumPicture::drawPlaceholder(Canvas& canvas, Size panel) const {
    static constexpr std::string_view kName = "Spectrum Analyzer";
    const Font font{.size = 11};
    const TextMetrics m = _measurer->measure(kName, font);
    canvas.text(kName, {(panel.w - m.width) / 2, (panel.h - m.height) / 2}, font, {Role::TertiaryText, 1});
}

// --- Bars ---

void SpectrumPicture::drawBars(Canvas& canvas, const Plot& plot, double scale, double now, const Colours& c) {
    const std::size_t n = _bars.size();
    const std::vector<BarSpan> spans = barSpans(n, plot.length, _settings.gapPercent, scale);
    // With LED segments every level ends on one, and the bars are drawn as
    // ever, through stripes across them.
    const LedGrid leds = _settings.ledSegments ? ledGrid(plot.height, scale) : LedGrid{};
    const auto limited = [&leds](float v) { const double level = spectrum::limited(v); return leds ? leds.levelOf(level) : level; };
    const auto shows = [&](double level) { return level * plot.height >= 1.0; };

    // Each layer is drawn for all bars before the next (bars never overlap),
    // and what has one colour goes out as one path. With as many bars as fit
    // there can be about 1000 of them in a frame.
    if (leds) {
        Path stripes;
        for (int i = 0; i < leds.count; ++i) {
            const double from = i * leds.pitch, high = std::min(leds.lit, plot.height - from);
            addRect(stripes, plot.upright ? Rect{plot.origin.x + from, plot.origin.y, high, plot.length}
                                          : Rect{plot.origin.x, plot.origin.y + from, plot.length, high});
        }
        canvas.pushClip(Shape::of(std::move(stripes)));
        drawUnlitSegments(canvas, plot, spans, leds, now, c);
    } else if (_settings.shadowFill) {
        Path path;
        for (std::size_t i = 0; i < n; ++i) {
            const double level = limited(_shadow[i]);
            if (level > limited(_bars[i]) + 0.005) addRect(path, barRect(plot, spans[i], level));
        }
        canvas.fill(Shape::of(std::move(path)), paint(c.shadow));
    }

    if (_settings.barStyle == BarStyleGradient) {
        const Rgba low = mix(c.base, kBlack, 0.55), high = mix(c.base, kWhite, 0.25);
        for (std::size_t i = 0; i < n; ++i) {
            const double level = limited(_bars[i]);
            if (!shows(level)) continue;
            const Rect bar = barRect(plot, spans[i], level);
            canvas.pushClip(Shape::of(bar));
            canvas.gradient(upwards(bar, plot.upright, low, high));
            canvas.pop();
        }
    } else if (_settings.barStyle == BarStyleSpectrum) {
        for (std::size_t i = 0; i < n; ++i) {
            const double level = limited(_bars[i]);
            if (!shows(level)) continue;
            const double hue = std::max(0.0, 0.66 - 0.75 * static_cast<double>(i) / static_cast<double>(std::max<std::size_t>(1, n - 1)));
            canvas.fill(Shape::of(barRect(plot, spans[i], level)), paint(fromHsb({hue, 0.85, c.dark ? 1.0 : 0.9})));
        }
    } else {
        Path path;
        for (std::size_t i = 0; i < n; ++i) {
            const double level = limited(_bars[i]);
            if (shows(level)) addRect(path, barRect(plot, spans[i], level));
        }
        canvas.fill(Shape::of(std::move(path)), paint(c.base));
    }
    if (leds) canvas.pop();

    drawSideLine(canvas, plot, c);

    if (_settings.peakHold) {
        Path path;
        for (std::size_t i = 0; i < n; ++i) {
            const double level = limited(_peaks[i]);
            if (level > 0.001) addRect(path, peakRect(plot, spans[i], level));
        }
        canvas.fill(Shape::of(std::move(path)), paint(c.peak));
    }
}

// Faint up to the top, as on a hardware analyzer, and brighter for a while
// where the level just was.
void SpectrumPicture::drawUnlitSegments(Canvas& canvas, const Plot& plot, const std::vector<BarSpan>& spans, const LedGrid& leds, double now, const Colours& c) {
    Path all;
    for (const BarSpan& span : spans) addRect(all, barRect(plot, span, 1.0));
    canvas.fill(Shape::of(std::move(all)), paint(withAlpha(c.base, kLedUnlitAlpha)));

    if (_settings.ledGlowMs <= 0) return;
    std::vector<int> lit;
    lit.reserve(_bars.size());
    for (const float level : _bars) lit.push_back(leds.segments(limited(level)));
    std::array<Path, LedGlow::kSteps> steps;
    for (const LedGlow::Run& run : _glow.glow(lit, leds.count, now, _settings.ledGlowMs / 1000.0)) {
        const double from = run.from * leds.pitch / plot.height, to = std::min(1.0, run.to * leds.pitch / plot.height);
        const Point a = plot.at(0, from), b = plot.at(0, to);
        const BarSpan& span = spans[run.bar];
        addRect(steps[static_cast<std::size_t>(run.step)], plot.upright ? Rect{a.x, a.y + span.offset, b.x - a.x, span.thickness}
                                                                        : Rect{a.x + span.offset, a.y, span.thickness, b.y - a.y});
        _glowing = true;
    }
    for (std::size_t i = 0; i < steps.size(); ++i) {
        const double glow = kLedGlowStart * static_cast<double>(i + 1) / LedGlow::kSteps;
        if (!steps[i].empty()) canvas.fill(Shape::of(std::move(steps[i])), paint(withAlpha(c.base, kLedUnlitAlpha + (1 - kLedUnlitAlpha) * glow)));
    }
}

// --- Curve ---

void SpectrumPicture::drawCurve(Canvas& canvas, const Plot& plot, const Colours& c) const {
    const bool colourBars = hasColourBars(_settings.curveStyle), hasLine = _settings.curveStyle != CurveStyleColorBars;

    if (_settings.shadowFill && !colourBars) canvas.fill(Shape::of(curveArea(plot, _shadow)), paint(withAlpha(c.shadow, 0.35)));

    if (colourBars) {
        // With a line they only fill the area under it.
        if (hasLine) canvas.pushClip(Shape::of(curveArea(plot, _bars)));
        drawColourBars(canvas, plot, c);
        if (hasLine) canvas.pop();
    } else if (_settings.curveStyle == CurveStyleFilled) {
        Path area = curveArea(plot, _bars);
        // From the floor to the highest point of the curve. All its points
        // are ends of segments: it doesn't go past them.
        Point end = plot.origin;
        for (const PathSegment& s : area) {
            const Point p = s.kind == Segment::Cubic ? s.c : s.kind == Segment::Close ? plot.origin : s.a;
            end = {std::max(end.x, p.x), std::max(end.y, p.y)};
        }
        const Rect bounds{plot.origin.x, plot.origin.y, end.x - plot.origin.x, end.y - plot.origin.y};
        canvas.pushClip(Shape::of(std::move(area)));
        canvas.gradient(upwards(bounds, plot.upright, withAlpha(c.base, 0.10), withAlpha(c.base, 0.65)));
        canvas.pop();
    }
    drawSideLine(canvas, plot, c);
    if (!hasLine) return;

    // Peak hold first, so the live curve on top is the one the eye follows.
    if (_settings.peakHold) canvas.stroke(Shape::of(curveLine(plot, _peaks)), paint(withAlpha(c.base, kPeakLineAlpha)), {.width = kPeakLineWidth});
    canvas.stroke(Shape::of(curveLine(plot, _bars)), paint(c.base), {.width = kLiveLineWidth});
    drawLegend(canvas, plot, c);
}

void SpectrumPicture::drawSideLine(Canvas& canvas, const Plot& plot, const Colours& c) const {
    if (_side.size() != _bars.size()) return;
    canvas.stroke(Shape::of(curveLine(plot, _side)), paint(sideColour(c.base)), {.width = kSideLineWidth});
}

// One stripe per band over the whole height, in the theme's own colour: the
// louder the band, the more opaque its stripe, up to the brightness setting.
// The strength is the square of the level, as on MiniMeters: loud bands stand
// out, and those of the middle (most of a mix above the bass) still show; a
// steeper curve leaves only the bass. One gradient along the frequency axis
// with a stop at each band's centre blends neighbours smoothly.
void SpectrumPicture::drawColourBars(Canvas& canvas, const Plot& plot, const Colours& c) const {
    const double strongest = std::clamp(_settings.colorBarBrightness, 0, 100) / 100.0;
    Gradient g;
    g.from = plot.at(0, 0);
    g.to = plot.at(1, 0);
    g.stops.reserve(_bars.size());
    for (std::size_t i = 0; i < _bars.size(); ++i) {
        const double level = limited(_bars[i]);
        g.stops.push_back({(static_cast<double>(i) + 0.5) / static_cast<double>(_bars.size()),
                           {withAlpha(c.base, strongest * (level * level)), ColourSpace::DisplayP3}});
    }
    canvas.pushClip(Shape::of(plot.rect()));
    canvas.gradient(g);
    canvas.pop();
}

// "Live" and "Peak hold" with their line styles, in the plot's top-left
// corner, so nothing has to be guessed. Left out where it would crowd.
void SpectrumPicture::drawLegend(Canvas& canvas, const Plot& plot, const Colours& c) const {
    if (!_settings.showLegend || _settings.gridOpacity <= 0 || plot.length < 280.0 || plot.height < 120.0) return;
    constexpr double kSwatch = 16.0, kGap = 6.0, kSpacing = 18.0, kInset = 10.0;
    const double lineHeight = _measurer->measure("Live", kLabelFont).height;
    double x = plot.origin.x + kInset;
    const double y = plot.origin.y + (plot.upright ? plot.length : plot.height) - kInset - lineHeight;
    const auto entry = [&](std::string_view text, double width, Rgba colour) {
        canvas.stroke(line({x, y + lineHeight / 2.0}, {x + kSwatch, y + lineHeight / 2.0}), paint(colour), {.width = width});
        x += kSwatch + kGap;
        canvas.text(text, {x, y}, kLabelFont, paint(c.label));
        x += _measurer->measure(text, kLabelFont).width + kSpacing;
    };
    entry("Live", kLiveLineWidth, c.base);
    if (_settings.peakHold) entry("Peak hold", kPeakLineWidth, withAlpha(c.base, kPeakLineAlpha));
}

// --- Scales ---
// Opacity 0 hides the whole grid, labels included.

void SpectrumPicture::drawDbGuides(Canvas& canvas, const Plot& plot, Size panel, const Colours& c) const {
    // One that would overlap the label before it is left out (its line stays),
    // so low or narrow panels keep every other one.
    std::optional<double> lastEdge;
    const auto fits = [&](double start, double size) {
        constexpr double kGap = 2.0;
        if (lastEdge && start + size + kGap > *lastEdge) return false;
        lastEdge = start;
        return _settings.gridOpacity > 0;
    };
    // Centred on the line, but kept whole at the panel's edges: the label of a
    // line at the very top sits just below it.
    const auto centred = [](double at, double size, double length) { return std::max(0.0, std::min(at - size / 2, length - size)); };

    for (const DbGuide& guide : dbGuides(_settings.topDb, _settings.rangeDb)) {
        const double level = levelOf(guide, _settings.topDb, _settings.rangeDb);
        const TextMetrics m = _measurer->measure(guide.text, kLabelFont);
        Point a = plot.at(0, level), b = plot.at(1, level), label;
        double start;
        if (plot.upright) {
            a.x = b.x = std::round(a.x) + 0.5;
            start = centred(a.x, m.width, panel.w);
            label = {start, (plot.origin.y - m.height) / 2};
        } else {
            a.y = b.y = std::round(a.y) + 0.5;
            start = centred(a.y, m.height, panel.h);
            label = {plot.origin.x + plot.length + kDbLabelGap, start};
        }
        canvas.stroke(line(a, b), paint(c.grid), {.width = 1.0});
        if (fits(start, plot.upright ? m.width : m.height)) canvas.text(guide.text, label, kLabelFont, paint(c.label));
    }
}

void SpectrumPicture::drawFrequencyAxis(Canvas& canvas, const Plot& plot, const FrequencyAxis& axis, const Colours& c) const {
    const std::vector<double> ticks = frequencyTicks(axis, plot.length);
    for (const double hz : ticks) {
        const double at = std::round(plot.length * axis.fractionOf(hz)) + 0.5;
        const bool strong = axis.scale == FreqScaleLinear || isDecade(hz);
        const Point a = plot.upright ? Point{plot.origin.x, plot.origin.y + at} : Point{plot.origin.x + at, plot.origin.y};
        const Point b = plot.upright ? Point{plot.origin.x + plot.height, a.y} : Point{a.x, plot.origin.y + plot.height};
        canvas.stroke(line(a, b), paint(withAlpha(c.grid, c.grid.a * (strong ? kDecadeGridAlpha : kMinorGridAlpha))), {.width = 1.0});
    }
    if (_settings.gridOpacity <= 0) return;
    for (const AxisLabel& label : frequencyLabels(axis, ticks, plot.length, plot.upright, *_measurer)) {
        const Point at = plot.upright ? Point{plot.origin.x + plot.height + 5, plot.origin.y + label.start}
                                      : Point{plot.origin.x + label.start, (plot.origin.y - label.size.h) / 2 + 1};
        canvas.text(label.text, at, label.decade ? kDecadeLabelFont : kLabelFont, paint(label.decade ? c.decadeLabel : c.label));
    }
}

void SpectrumPicture::drawBarLabels(Canvas& canvas, const Plot& plot, const BarLabelLanes& lanes, const Colours& c) const {
    if (_settings.gridOpacity <= 0) return;
    for (const PlacedLabel& label : placeBarLabels(*_barLabels, lanes, plot.length, plot.upright)) {
        const Point at = plot.upright ? Point{plot.origin.x + plot.height + 4.0 + label.lane * lanes.size, plot.origin.y + label.start}
                                      : Point{plot.origin.x + label.start, plot.origin.y - 1.0 - (label.lane + 1) * lanes.size};
        canvas.text(_barLabels->labels[label.bar].text, at, kBarLabelFont, paint(c.label));
    }
}

// --- Readout ---

// The live curve under the mouse, or the bar there: its level at its centre
// frequency. Nothing over the labels.
std::optional<SpectrumPicture::Reading> SpectrumPicture::readingAt(const Plot& plot, Point mouse) const {
    double along = mouse.x - plot.origin.x, across = mouse.y - plot.origin.y;
    if (plot.upright) std::swap(along, across);
    if (along < 0 || along > plot.length || across < 0 || across > plot.height) return std::nullopt;
    const double at = along / plot.length, n = static_cast<double>(_bars.size());
    const auto last = static_cast<std::int64_t>(_bars.size()) - 1;
    const auto levelAt = [&](std::int64_t i) { return static_cast<double>(_bars[static_cast<std::size_t>(i)]); };
    if (_settings.display.drawMode == DrawModeBars) {
        const std::int64_t i = std::clamp<std::int64_t>(num::toInt64(at * n), 0, last);
        return Reading{(static_cast<double>(i) + 0.5) / n, std::clamp(levelAt(i), 0.0, 1.0)};
    }
    // Straight between the points of the curve.
    const double x = at * n - 0.5;
    const std::int64_t left = std::clamp<std::int64_t>(num::toInt64(std::floor(x)), 0, last), right = std::min(left + 1, last);
    const double share = std::clamp(x - static_cast<double>(left), 0.0, 1.0);
    return Reading{at, std::clamp(levelAt(left) * (1.0 - share) + levelAt(right) * share, 0.0, 1.0)};
}

// A dashed crosshair through the live curve, a dot on it, a box with
// frequency, note and level, and the frequency on the axis.
void SpectrumPicture::drawReadout(Canvas& canvas, const Plot& plot, const FrequencyAxis& axis, const Reading& r, const Frame& frame,
                                  bool onAxis, const Colours& c) const {
    const double hz = axis.hzAt(r.at);
    const int floorDb = _settings.topDb - _settings.rangeDb;

    Point a = plot.at(r.at, 0.0), b = plot.at(r.at, 1.0), d = plot.at(0.0, r.level), e = plot.at(1.0, r.level);
    if (plot.upright) { a.y = b.y = std::round(a.y) + 0.5; d.x = e.x = std::round(d.x) + 0.5; }
    else              { a.x = b.x = std::round(a.x) + 0.5; d.y = e.y = std::round(d.y) + 0.5; }
    canvas.stroke(Shape::of(Path{{Segment::Move, a, {}, {}}, {Segment::Line, b, {}, {}}, {Segment::Move, d, {}, {}}, {Segment::Line, e, {}, {}}}),
                  paint(withAlpha(c.ink, 0.35)), {.width = 1.0, .dash = {3.0, 3.0}});

    const Point p = plot.at(r.at, r.level);
    const Shape dot = Shape::ellipse({p.x - 4.0, p.y - 4.0, 8.0, 8.0});
    canvas.fill(dot, paint(c.background));
    canvas.stroke(dot, paint(c.base), {.width = kLiveLineWidth});

    // "702 Hz   F5 +9¢   -21.6 dB", the note in the theme's colour.
    const Font font{.role = FontRole::Monospaced, .size = 11, .weight = 500};
    const std::string parts[] = {readoutHz(hz) + "   ", noteName(hz) + "   ",
                                 r.level <= 0.0 ? "< " + std::to_string(floorDb) + " dB" : num::fixed(floorDb + r.level * _settings.rangeDb, 1) + " dB"};
    const std::string text = parts[0] + parts[1] + parts[2];
    const TextMetrics m = _measurer->measure(text, font);
    constexpr double kPadX = 10.0, kPadY = 6.0, kAway = 12.0;
    const Rect area = plot.rect();
    Rect box{p.x + kAway, p.y + kAway, std::ceil(m.width) + 2 * kPadX, std::ceil(m.height) + 2 * kPadY};
    if (box.right() > area.right()) box.x = p.x - kAway - box.w;
    if (box.bottom() > area.bottom()) box.y = p.y - kAway - box.h;
    box.x = std::clamp(box.x, area.x, std::max(area.x, area.right() - box.w));
    box.y = std::clamp(box.y, area.y, std::max(area.y, area.bottom() - box.h));
    canvas.fill(Shape::rounded(box, 6), paint(withAlpha(c.background, 0.92)));
    canvas.stroke(Shape::rounded(box, 6), paint(withAlpha(c.ink, 0.18)), {.width = 1.0});
    std::size_t from = 0;
    for (const std::string& part : parts) {
        const double x = box.x + kPadX + _measurer->span(text, font, from, from + part.size()).x;
        canvas.text(part, {x, box.y + kPadY}, font, paint(&part == &parts[1] ? c.base : c.ink));
        from += part.size();
    }

    if (!onAxis) return;
    // Over the labels there.
    const Font tagFont{.role = FontRole::Monospaced, .size = 11, .weight = 600};
    const std::string tag = hz >= 1000.0 ? num::fixed(hz / 1000.0, 2) + "k" : num::fixed(hz, 0);
    const TextMetrics t = _measurer->measure(tag, tagFont);
    Rect pill{0, 0, std::ceil(t.width) + 10.0, std::ceil(t.height) + 2.0};
    if (plot.upright) {
        // Kept inside the panel: the label column can be narrower than the tag.
        pill.x = std::min(plot.origin.x + plot.height + 3.0, frame.panel.w - pill.w);
        pill.y = std::round(a.y - pill.h / 2.0);
    } else {
        pill.x = std::max(plot.origin.x, std::min(std::round(a.x - pill.w / 2.0), plot.origin.x + plot.length - pill.w));
        pill.y = (plot.origin.y - pill.h) / 2.0 + 1.0;
    }
    canvas.fill(Shape::rounded(pill, 4), paint(withAlpha(c.ink, 0.9)));
    canvas.text(tag, {pill.x + 5.0, pill.y + 1.0}, tagFont, paint(c.background));
}

JL_COMPONENT_END
