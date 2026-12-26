#include "wave_seekbar/OverlayModel.h"

#include "common/Numbers.h"
#include "wave_seekbar/LayeredShape.h"
#include "wave_seekbar/MixerController.h"
#include "wave_seekbar/OverlayText.h"
#include "wave_seekbar/RenderPlan.h"
#include "wave_seekbar/SeekbarSettings.h"

#include <algorithm>
#include <cmath>
#include <iterator>
#include <limits>

JL_COMPONENT_BEGIN(wave_seekbar)
namespace overlay {

namespace {

// Overlays keep their own dark palette in every theme
constexpr std::uint32_t kBackground = 0x13110C;
constexpr double kBackgroundAlpha = 0.95;
constexpr std::uint32_t kBorder = 0x3A3326;
constexpr std::uint32_t kValue = 0xF2E9D6;
constexpr std::uint32_t kLabel = 0x9A907D;
constexpr std::uint32_t kAlert = 0xF0603F;     // TP above 0, clips
constexpr std::uint32_t kWarning = 0xE5A50A;   // phrase markers drifting off the grid
constexpr std::uint32_t kBandColours[3] = { 0xC7772A, 0xD9C26A, 0xA8D4F2 };   // Lo, Mid, Hi
constexpr std::uint32_t kLoopColour = 0x35C27A;
constexpr std::uint32_t kScaleBorder = 0x2C271D;
constexpr std::uint32_t kScaleLabel = 0x8A8170;

// Hover readout, points from the box's top
constexpr double kReadoutPadX = 10.0;
constexpr double kReadoutHeaderY = 7.0;
constexpr double kReadoutRowsY = 27.0;
constexpr double kReadoutRowStep = 14.0;
constexpr double kReadoutBarY = 86.0;
constexpr double kReadoutBarHeight = 4.0;
constexpr double kReadoutBandsY = 94.0;
constexpr double kReadoutHeight = 111.0;
constexpr double kReadoutCompactHeight = 86.0;  // without the Lo / Mid / Hi section
constexpr double kReadoutRadius = 4.0;
constexpr double kBadgeRadius = 3.0;

constexpr double kRulerMajorTick = 8.0;
constexpr double kRulerMinorTick = 4.0;
constexpr double kRulerLabelGap = 3.0;
constexpr double kRulerLabelTop = 6.0;
constexpr double kGutterLabelX = 6.0;
constexpr double kGutterChannelX = 4.0;     // L / R, from the gutter's right edge

constexpr double kChipOffset = 4.0;         // from the cursor line and the top edge
constexpr double kChipPadX = 4.0;
constexpr double kChipPadY = 1.5;
constexpr double kChipRadius = 2.0;

constexpr double kMarkerWidth = 2.0;        // clip markers and the phrase markers' ticks
constexpr double kMarkerHeight = 5.0;
constexpr double kSnapLineAlpha = 0.7;
constexpr float kSimpleCentreLineMix = 0.85f;   // accent towards the background

Paint ink(std::uint32_t rgb, double alpha = 1.0) {
    return { Colour{ { ((rgb >> 16) & 0xFF) / 255.0, ((rgb >> 8) & 0xFF) / 255.0, (rgb & 0xFF) / 255.0, alpha }, ColourSpace::DisplayP3 } };
}
Paint ink(const theme::RGB &c, double alpha = 1.0) { return { p3(c, alpha) }; }

void addLine(Path &path, Point from, Point to) { addLines(path, { from, to }); }

void strokeLine(const Frame &f, Point from, Point to, const Paint &paint, const Stroke &how) {
    Path path;
    addLine(path, from, to);
    f.canvas.stroke(Shape::of(std::move(path)), paint, how);
}

// On the middle of the pixel at v
double onPixel(double v, double scale) { return (std::floor(v * scale) + 0.5) / scale; }

void fillBox(const Frame &f, const Rect &box, double radius) {
    const Shape shape = Shape::rounded(box.inset(0.5, 0.5), radius);
    f.canvas.fill(shape, ink(kBackground, kBackgroundAlpha));
    f.canvas.stroke(shape, ink(kBorder), { 1.0 });
}

std::string joined(const TextLine &line) {
    std::string out;
    for (const TextRun &run : line) out += run.text;
    return out;
}

void drawLine(const Frame &f, const TextLine &line, Point corner, SeekbarPainter &painter) {
    std::vector<ColouredText> parts;
    for (const TextRun &run : line) parts.push_back({ run.text, std::get<Colour>(ink(run.rgb).source) });
    painter.text(parts, corner, f.sizes.regular());
}

}  // namespace

// MARK: - Around the waveform

void drawGuides(const Frame &f, int style, int laneCount, bool full) {
    const Family family = familyOf(style);
    if (family == Family::Classic) return;
    const Rect &rect = f.wave;
    const Lanes lanes = lanesFor(rect.h, 1.0, laneCount, family);
    const auto add = [&](Path &path, double y) {
        y = onPixel(y, f.scale);
        addLine(path, { rect.x, y }, { rect.right(), y });
    };
    if (family == Family::Layered && full) {
        Path grid;
        for (int l = 0; l < lanes.count; ++l) {
            const double centre = rect.y + lanes.centre[l];
            for (const float db : layered::kGridDb) {
                const double h = layered::fraction(db) * lanes.amplitude;
                add(grid, centre + h);
                add(grid, centre - h);
            }
        }
        f.canvas.stroke(Shape::of(std::move(grid)), ink(f.tokens.grid), { 1.0 });
    }
    Path centres;
    for (int l = 0; l < lanes.count; ++l) add(centres, rect.y + lanes.centre[l]);
    f.canvas.stroke(Shape::of(std::move(centres)),
                    ink(family == Family::Layered ? f.tokens.centre
                                                  : theme::mix(f.tokens.accent, f.tokens.background, kSimpleCentreLineMix)),
                    { 1.0 });
}

void drawPlaceholder(const Frame &f, TextMeasurer &text, bool analyzing) {
    const std::string_view says = analyzing ? "Analyzing..." : "No waveform";
    const Font font{ FontRole::Body, 11 };
    const TextMetrics size = text.measure(says, font);
    const Point middle = f.wave.centre();
    f.canvas.text(says, { middle.x - size.width / 2, middle.y - size.height / 2 }, font, { Role::SecondaryText });
}

void drawRuler(const Frame &f, double height) {
    const Rect &wave = f.wave;
    const double top = f.bounds.y + height;
    const double borderY = (std::floor(top * f.scale) - 0.5) / f.scale;
    strokeLine(f, { f.bounds.x, borderY }, { f.bounds.right(), borderY }, ink(kScaleBorder), { 1.0 });
    if (f.duration <= 0.0) return;

    // The part of the track in view; ticks stay on whole multiples of the
    // interval when zoomed in
    const double first = f.zoom.start * f.duration, shown = f.zoom.span() * f.duration;
    const auto xAt = [&](double seconds) { return wave.x + wave.w * ((seconds - first) / shown); };
    const double major = rulerInterval(shown, wave.w, f.zoom.zoomed());
    const double minor = major / 4.0;
    // Within the track: a centred view shows space beyond its ends
    const double last = std::min(first + shown, f.duration);
    const auto from = [&](double step) { return std::max<std::int64_t>(0, num::toInt64(std::ceil(first / step - 1e-9))); };
    Path ticks;
    for (std::int64_t i = from(minor); static_cast<double>(i) * minor <= last; ++i) {
        const double x = onPixel(xAt(static_cast<double>(i) * minor), f.scale);
        addLine(ticks, { x, top }, { x, top - (i % 4 == 0 ? kRulerMajorTick : kRulerMinorTick) });
    }
    f.canvas.stroke(Shape::of(std::move(ticks)), ink(kScaleLabel, 0.6), { 1.0 });

    for (std::int64_t i = from(major); static_cast<double>(i) * major <= last; ++i) {
        const std::string label = formatClock(static_cast<double>(i) * major);
        const Size size = f.sizes.of(label);
        const double x = xAt(static_cast<double>(i) * major) + f.text(kRulerLabelGap);
        if (x + size.w > wave.right()) break;
        f.canvas.text(label, { std::round(x), top - f.text(kRulerLabelTop) - size.h }, f.sizes.regular(), ink(kScaleLabel));
    }
}

void drawLevelScale(const Frame &f, int style, int laneCount, bool split) {
    const Rect &wave = f.wave;
    const Font font = f.sizes.regular();
    struct Mark { double y; std::string text; };
    std::vector<Mark> marks;
    const std::string silence = "−∞";

    const Lanes lanes = lanesFor(wave.h, 1.0, laneCount, familyOf(style));
    const bool linear = usesLanes(style);
    for (int l = 0; l < lanes.count; ++l) {
        const double c = wave.y + lanes.centre[l], a = lanes.amplitude;
        marks.push_back({ c + a, "0" });
        if (linear) {
            marks.push_back({ c + a / 2, "−6" });
            marks.push_back({ c, silence });
            marks.push_back({ c - a / 2, "−6" });
            continue;
        }
        for (const float db : layered::kGridDb) marks.push_back({ c + layered::fraction(db) * a, formatNumber(db, 0) });
        marks.push_back({ c, silence });
        for (auto it = std::rbegin(layered::kGridDb); it != std::rend(layered::kGridDb); ++it) {
            marks.push_back({ c - layered::fraction(*it) * a, formatNumber(*it, 0) });
        }
    }
    marks.push_back({ wave.y + lanes.centre[lanes.count - 1] - lanes.amplitude, "0" });

    // Top to bottom, centred on their level; the margins above and below
    // the waveform give the outermost ones room. Any that would overlap the
    // one above is skipped.
    const Rect &area = f.cursor;
    double lastBottom = std::numeric_limits<double>::max();
    double topLabelY = area.bottom();
    bool any = false;
    for (const Mark &m : marks) {
        const double h = f.sizes.of(m.text).h;
        if (h > area.h) return;   // no room for any label
        const double y = std::clamp(m.y - h / 2, area.y, area.bottom() - h);
        if (!any) topLabelY = y;
        if (y + h > lastBottom) continue;
        f.canvas.text(m.text, { wave.right() + f.text(kGutterLabelX), y }, font, ink(kScaleLabel));
        lastBottom = y;
        any = true;
    }

    // Unit (Layered) on the top row; channel names at the lane centres, or
    // half way up and down in Split
    const double right = f.bounds.right() - f.text(kGutterChannelX);
    if (!linear) f.canvas.text("dBFS", { right - f.sizes.of("dBFS").w, topLabelY }, font, ink(kScaleLabel));
    if (lanes.count != 2 && !split) return;
    for (int l = 0; l < 2; ++l) {
        const char *name = l == 0 ? "L" : "R";
        const double y = split ? lanes.centre[0] + (l == 0 ? 0.5 : -0.5) * lanes.amplitude : lanes.centre[l];
        const Size size = f.sizes.of(name);
        f.canvas.text(name, { right - size.w, wave.y + y - size.h / 2 }, font, ink(kScaleLabel));
    }
}

void drawClipMarkers(const Frame &f, const WaveformData &data, double opacity, SeekbarPainter &painter) {
    const double totalFrames = data.duration * data.sampleRate;
    if (data.clipRunFrames.empty() || totalFrames <= 0) return;
    const Rect &rect = f.cursor;
    std::vector<Rect> ticks;
    std::int64_t lastPixel = -1;
    for (const std::uint64_t frame : data.clipRunFrames) {
        const double across = f.zoom.acrossOf(static_cast<double>(frame) / totalFrames);
        if (across < 0.0 || across > 1.0) continue;
        const double x = rect.x + rect.w * across;
        const std::int64_t pixel = std::llround(x * f.scale);
        if (pixel == lastPixel) continue;
        lastPixel = pixel;
        ticks.push_back({ std::round((x - kMarkerWidth / 2) * f.scale) / f.scale, rect.bottom() - kMarkerHeight, kMarkerWidth, kMarkerHeight });
    }
    if (!ticks.empty()) painter.fillEach(ticks, std::get<Colour>(ink(kAlert, opacity).source));
}

// The loop's range in its colour, edges and a light fill
void drawLoop(const Frame &f, const BeatLoop &loop) {
    const Rect &rect = f.cursor;
    const double a = f.across(loop.start), b = f.across(loop.end);
    if (b <= 0.0 || a >= 1.0) return;
    const auto xAt = [&](double across) { return std::round((rect.x + rect.w * across) * f.scale) / f.scale; };
    const double left = xAt(std::max(0.0, a));
    const double right = std::max(left + 1.0 / f.scale, xAt(std::min(1.0, b)));
    f.canvas.fill(Shape::of({ left, rect.y, right - left, rect.h }), ink(kLoopColour, 0.18));
    if (a >= 0.0) f.canvas.fill(Shape::of({ left, rect.y, 1.0, rect.h }), ink(kLoopColour, 0.9));
    if (b <= 1.0) f.canvas.fill(Shape::of({ right - 1.0, rect.y, 1.0, rect.h }), ink(kLoopColour, 0.9));
}

// MARK: - Cursor

std::optional<double> cursorX(const ZoomRange &zoom, double scale, const Rect &cursor, double position) {
    const double across = zoom.acrossOf(std::clamp(position, 0.0, 1.0));
    if (across < 0.0 || across > 1.0) return std::nullopt;
    return std::min(onPixel(cursor.x + cursor.w * across, scale), cursor.right() - 0.5 / scale);
}

void drawCursorLine(const Frame &f, double x) {
    strokeLine(f, { x, f.cursor.y }, { x, f.cursor.bottom() }, ink(f.tokens.cursor), { 1.0 });
}

std::optional<Rect> chipRect(TextSizes &sizes, const Rect &rect, const std::string &text, double x) {
    const Size size = sizes.of(text, sizes.bold());
    const double w = std::ceil(size.w + 2 * kChipPadX * sizes.scale());
    const double h = std::ceil(size.h + 2 * kChipPadY * sizes.scale());
    if (h + 2 * kChipOffset > rect.h) return std::nullopt;

    double left = x + kChipOffset;
    if (left + w > rect.right()) left = x - kChipOffset - w;
    return Rect{ std::round(left), rect.bottom() - kChipOffset - h, w, h };
}

void drawChip(const Frame &f, const std::string &text, double x) {
    const std::optional<Rect> chip = chipRect(f.sizes, f.cursor, text, x);
    if (!chip) return;
    f.canvas.fill(Shape::rounded(*chip, kChipRadius), ink(f.tokens.cursor));
    f.canvas.text(text, { chip->x + f.text(kChipPadX), chip->y + f.text(kChipPadY) }, f.sizes.bold(), ink(f.tokens.cursorText));
}

void drawSnapLine(const Frame &f, double beat) {
    if (std::isnan(beat)) return;
    const double across = f.across(beat);
    if (across < 0.0 || across > 1.0) return;   // beyond the part shown
    const double x = std::min(std::round((f.wave.x + f.wave.w * across) * f.scale) / f.scale, f.wave.right() - 1.0);
    f.canvas.fill(Shape::of({ x, f.cursor.y, 1.0, f.cursor.h }), ink(f.tokens.cursor, kSnapLineAlpha));
    drawChip(f, formatClockCentis(beat), x + 0.5);
}

// MARK: - Phrase markers

void PhraseLayer::configure(bool shown, int beats, bool breakColours, bool followGrid) {
    _shown = shown;
    _beats = beats;
    _breakColours = breakColours;
    _followGrid = followGrid;
    _beatsDrawn = 0;    // makes the markers anew
}

void PhraseLayer::setGrid(const PhraseGrid *grid) {
    _grid = grid;
    _markers.clear();
    _markersFor = nullptr;
    _hits.clear();
}

bool PhraseLayer::neutral() const { return !_breakColours || _grid->summary.tempo_strength < jl_beatgrid_uncertain_strength; }

void PhraseLayer::draw(const Frame &f, Log &log) {
    const Rect &rect = f.cursor;
    _hits.clear();
    if (!_shown || !_grid || !(f.duration > 0.0)) {
        // Why none are drawn, once per reason
        const int reason = !_shown ? 1 : !_grid ? 2 : 3;
        if (reason != _noneLogged) {
            _noneLogged = reason;
            log.line(std::string("Phrase markers: none drawn (")
                     + (reason == 1 ? "switched off" : reason == 2 ? "no beat grid in the view" : "no track length") + ")");
        }
        return;
    }
    _noneLogged = 0;
    const int beats = thinnedPhraseBeats(_beats, densestBpm(*_grid, _followGrid), f.duration, rect.w, f.zoom.zoom);
    if (beats != _beatsDrawn || _markersFor != _grid) {
        _markers = phraseMarkers(*_grid, beats, _followGrid);
        _beatsDrawn = beats;
        _markersFor = _grid;
        const auto inView = std::count_if(_markers.begin(), _markers.end(), [&](const PhraseMarker &m) {
            const double a = f.across(m.seconds);
            return a >= 0.0 && a <= 1.0;
        });
        log.line("Phrase markers: " + std::to_string(_markers.size()) + " every " + std::to_string(beats) + " beats, "
                 + std::to_string(inView) + " in view, " + std::to_string(std::llround(rect.w)) + " pt wide, "
                 + consoleNumber(_markers.empty() ? 0.0 : _markers.front().seconds, 7) + " s first, "
                 + std::to_string(_grid->bars.size()) + " bars");
    }
    const bool plain = neutral();
    const auto xAt = [&](double seconds) { return onPixel(rect.x + rect.w * f.across(seconds), f.scale); };

    std::int64_t lastPixel = std::numeric_limits<std::int64_t>::min();
    for (std::size_t i = 0; i < _markers.size(); ++i) {
        const PhraseMarker &m = _markers[i];
        const double across = f.across(m.seconds);
        if (across < 0.0 || across > 1.0) continue;
        const double x = xAt(m.seconds);
        const std::int64_t pixel = std::llround(x * f.scale);
        if (pixel == lastPixel) continue;   // one per pixel column
        lastPixel = pixel;
        _hits.push_back({ x, i });

        const jl_phrase_state state = plain ? jl_phrase_locked : m.state;
        const Paint paint = state == jl_phrase_drifting ? ink(kWarning, 0.55)
                          : state == jl_phrase_broken   ? ink(kAlert, 0.65)
                                                        : ink(f.tokens.centre, state == jl_phrase_no_pulse ? 0.35 : 0.6);
        Stroke hairline{ 1.0 / f.scale };
        if (state == jl_phrase_no_pulse) hairline.dash = { 2.0, 3.0 };
        strokeLine(f, { x, rect.y }, { x, rect.bottom() }, paint, hairline);

        // Ticks on the bottom edge (clip markers own the top)
        if (state == jl_phrase_drifting || state == jl_phrase_broken) {
            const double left = std::round((x - kMarkerWidth / 2) * f.scale) / f.scale;
            f.canvas.fill(Shape::of({ left, rect.y, kMarkerWidth, kMarkerHeight }), ink(state == jl_phrase_broken ? kAlert : kWarning));
        }
        // Where the new grid begins, on the top edge
        if (state == jl_phrase_reanchor && !std::isnan(m.reanchorSeconds)) {
            const double at = f.across(m.reanchorSeconds);
            if (at < 0.0 || at > 1.0) continue;
            const double tip = xAt(m.reanchorSeconds), top = rect.bottom();
            Path triangle;
            addLines(triangle, { { tip - 3.5, top }, { tip + 3.5, top }, { tip, top - 5.0 } }, true);
            f.canvas.fill(Shape::of(std::move(triangle)), ink(kWarning));
        }
    }
}

TextLine PhraseLayer::lineAt(double x) const {
    const std::pair<double, std::size_t> *closest = nullptr;
    for (const auto &hit : _hits) {
        if (std::fabs(hit.first - x) <= 4.0 && (!closest || std::fabs(hit.first - x) < std::fabs(closest->first - x))) closest = &hit;
    }
    if (!closest) return {};
    const PhraseMarker &m = _markers[closest->second];
    const bool plain = neutral();
    if (m.state == jl_phrase_no_pulse && !plain) return { { "No pulse", kLabel } };
    if (m.phrase < 0) {     // where a section's grid begins
        return { { "New grid · ", kLabel }, { formatNumber(m.bpm, 2), plain ? kValue : kWarning }, { " BPM", kLabel } };
    }
    const std::string where = "Phrase " + std::to_string(m.phrase + 1) + " · bar " + std::to_string(m.startBar + 1) + " · ";
    const std::string what = m.state == jl_phrase_reanchor ? "new grid" : formatNumber(m.offsetMs, 0, true) + " ms";
    const std::uint32_t colour = plain ? kValue
                               : m.state == jl_phrase_broken ? kAlert
                               : m.state == jl_phrase_drifting || m.state == jl_phrase_reanchor ? kWarning : kValue;
    return { { where, kLabel }, { what, colour } };
}

TextLine PhraseLayer::summary() const {
    if (!_shown || !_grid || _markers.empty()) return {};
    TextLine line{ { "  Grid ", kLabel }, { formatNumber(_grid->summary.bpm, 2), kValue }, { " BPM · ", kLabel } };
    if (_followGrid && _grid->hasSections()) {
        line.push_back({ std::to_string(_grid->sections.size()), kValue });
        line.push_back({ " grids · ", kLabel });
    }
    line.push_back({ std::to_string(std::llround(lockedPhraseShare(_markers) * 100.0)) + "%", kValue });
    line.push_back({ " locked", kLabel });
    return line;
}

// MARK: - Badges

// `I −12.4 LUFS  LRA 15.9 LU  TP +0.4 dBTP  PLR 12.8  17 clips`
void drawSummary(const Frame &f, const LoudnessSummary &s, const TextLine &grid, double right, SeekbarPainter &painter) {
    TextLine line{
        { "I ", kLabel }, { formatNumber(s.integrated, 1), kValue },
        { " LUFS  LRA ", kLabel }, { formatNumber(s.range, 1), kValue },
        { " LU  TP ", kLabel }, { formatNumber(s.truePeak, 1, true), s.truePeak > 0.0f ? kAlert : kValue },
        { " dBTP  PLR ", kLabel }, { formatNumber(s.plr(), 1), kValue },
    };
    if (s.clipRuns > 0) line.push_back({ "  " + std::to_string(s.clipRuns) + (s.clipRuns == 1 ? " clip" : " clips"), kAlert });
    line.insert(line.end(), grid.begin(), grid.end());

    const Size size = f.sizes.of(joined(line));
    const double padX = f.text(layout::kBadgePadX), padY = f.text(layout::kBadgePadY);
    const Rect box{ std::round(right - layout::kBadgeInset - size.w - 2 * padX), f.wave.y + layout::kBadgeInset,
                    std::ceil(size.w + 2 * padX), std::ceil(size.h + 2 * padY) };
    if (box.x < f.wave.x) return;   // narrower than the badge
    fillBox(f, box, kBadgeRadius);
    drawLine(f, line, { box.x + padX, box.y + padY }, painter);
}

void drawZoomButton(const Frame &f, const Rect &box, bool hot) {
    fillBox(f, box, kBadgeRadius);
    f.canvas.text(kZoomButtonTitle, { box.x + f.text(layout::kBadgePadX), box.y + f.text(layout::kBadgePadY) }, f.sizes.regular(),
                  ink(hot ? kValue : kLabel));
}

// MARK: - Readout

void drawReadout(const Frame &f, const Readout &readout, SeekbarPainter &painter) {
    const Rect &wave = f.wave, &view = f.bounds;
    const double mouseX = readout.mouseX;
    const double lineX = onPixel(mouseX, f.scale);
    strokeLine(f, { lineX, f.cursor.y }, { lineX, f.cursor.bottom() }, ink(f.tokens.cursor, 0.8), { 1.0, Stroke::Cap::Butt, { 3.0, 3.0 } });

    const analysis::Columns &r = *readout.columns;
    if (readout.column < 0 || readout.column >= static_cast<std::int64_t>(r.count)) return;
    const auto c = static_cast<std::size_t>(readout.column);
    const double seconds = f.zoom.positionAt((mouseX - wave.x) / std::max(1.0, wave.w)) * f.duration;

    const double width = f.text(kReadoutWidth);
    const double left = readout.position == settings::ReadoutFollowsMouse
        ? std::round(wave.x + readoutX(mouseX - wave.x, wave.w, width))
        : std::round(std::max(wave.x, wave.right() - layout::kBadgeInset - width));

    // Room above `floor`: the view (it may reach over the ruler), or above the
    // badges at the bottom right. Drops the band section when the whole box
    // doesn't fit.
    bool onFloor = readout.position == settings::ReadoutBottomRight;
    double floor = view.y;
    if (onFloor) {
        floor = wave.y + layout::kBadgeInset;
        if (readout.overBadges) floor += std::ceil(f.sizes.of("I").h + 2 * f.text(layout::kBadgePadY)) + layout::kBadgeInset;
        // Too short to fit above the badges: top right instead
        if (view.bottom() - floor < f.text(kReadoutCompactHeight)) {
            onFloor = false;
            floor = view.y;
        }
    }
    const double room = view.bottom() - floor;
    // At a phrase marker: its line under the time, the rows below it
    const bool phrase = !readout.phrase.empty();
    const double extra = phrase ? f.text(kReadoutRowStep) : 0.0;
    const bool bands = f.text(kReadoutHeight) + extra <= room;
    // Without the bands, as many value rows as fit (Corr goes first); in a
    // view too short even for the time, no box
    int rowCount = 4;
    const auto compactHeight = [&](int rows) {
        return f.text(rows > 0 ? kReadoutCompactHeight - (4 - rows) * kReadoutRowStep : kReadoutRowsY) + extra;
    };
    while (!bands && rowCount > 0 && compactHeight(rowCount) > room) --rowCount;
    const double height = bands ? f.text(kReadoutHeight) + extra : compactHeight(rowCount);
    if (height > room) return;
    // 10 pt from the top, less in views too short for that; at the bottom
    // right it sits on its floor instead
    const double topInset = std::clamp((room - height) / 2, 0.0, kReadoutTop);
    const double top = onFloor ? floor + height : view.bottom() - topInset;
    fillBox(f, { left, top - height, width, height }, kReadoutRadius);

    // Text rows hang from `y` points under the box's top
    const auto draw = [&](Align align, const std::string &text, double y, std::uint32_t rgb, const Font &font) {
        const Size size = f.sizes.of(text, font);
        const double x = align == Align::Left    ? left + f.text(kReadoutPadX)
                       : align == Align::Right   ? left + width - f.text(kReadoutPadX) - size.w
                                                 : std::round(left + (width - size.w) / 2);
        f.canvas.text(text, { x, top - y - size.h }, font, ink(rgb));
    };
    const Font font = f.sizes.regular();
    draw(Align::Left, formatClock(seconds, true), f.text(kReadoutHeaderY), kValue, f.sizes.semibold());
    // Thinned markers say how far apart they are instead of the seek hint
    draw(Align::Right, phrase && readout.phraseBeats > 0 ? "every " + std::to_string(readout.phraseBeats) + " beats" : "click to seek",
         f.text(kReadoutHeaderY), kLabel, font);
    if (phrase) {
        drawLine(f, readout.phrase, { left + f.text(kReadoutPadX), top - f.text(kReadoutRowsY) - f.sizes.of(joined(readout.phrase)).h }, painter);
    }

    const std::pair<const char *, std::string> rows[] = {
        { "LUFS-S", formatNumber(r.lufs[c], 1) },
        { "Peak", formatNumber(r.peakDb[c], 1) + " dBFS" },
        { "Crest", formatNumber(r.crestDb[c], 1) + " dB" },
        { "Corr", formatNumber(r.correlation[c], 2, true) },
    };
    for (int i = 0; i < rowCount; ++i) {
        const double y = f.text(kReadoutRowsY) + i * f.text(kReadoutRowStep) + extra;
        draw(Align::Left, rows[i].first, y, kLabel, font);
        draw(Align::Right, rows[i].second, y, kValue, font);
    }
    if (!bands) return;

    // Lo / Mid / Hi: stacked bar, then the shares
    const Rect bar{ left + f.text(kReadoutPadX), top - f.text(kReadoutBarY) - extra - f.text(kReadoutBarHeight),
                    width - 2 * f.text(kReadoutPadX), f.text(kReadoutBarHeight) };
    f.canvas.fill(Shape::of(bar), ink(kBorder));
    const bool known = !std::isnan(r.bandShare[0][c]);
    double x = bar.x;
    for (int b = 0; known && b < 3; ++b) {
        const double w = bar.w * r.bandShare[b][c];
        f.canvas.fill(Shape::of({ x, bar.y, w, bar.h }), ink(kBandColours[b]));
        x += w;
    }
    const auto share = [&](const char *name, int b) {
        return std::string(name) + " " + (known ? std::to_string(std::lround(r.bandShare[b][c] * 100.0)) : formatNumber(NAN, 0));
    };
    const double y = f.text(kReadoutBandsY) + extra;
    draw(Align::Left, share("Lo", 0), y, kLabel, font);
    draw(Align::Centre, share("Mid", 1), y, kLabel, font);
    draw(Align::Right, share("Hi", 2) + " %", y, kLabel, font);
}

// MARK: - Bottom bar

void drawBar(const Frame &f, const Bar &bar, const BarState &state, SeekbarPainter &painter) {
    if (bar.segments.empty()) return;
    fillBox(f, bar.box, kBadgeRadius);
    for (const BarSegment &s : bar.segments) {
        if (s.groupStart) {
            const double x = std::round((s.rect.x - f.text(layout::kBarGroupGap) / 2) * f.scale) / f.scale;
            f.canvas.fill(Shape::of({ x, s.rect.y + 4.0, 1.0 / f.scale, s.rect.h - 8.0 }), ink(kBorder));
        }
        const bool hot = (state.mouse && s.rect.contains(*state.mouse)) || (s.control == BarControl::Cog && state.menuOpen);
        // The toggles while on: Loop in the loop's colour, Snap in the accent
        const bool looping = s.control == BarControl::Loop && state.looping;
        const bool snapping = s.control == BarControl::Snap && state.snapping;
        const Paint paint = snapping ? Paint{ painter.accentOnDark() } : ink(looping ? kLoopColour : hot ? kValue : kLabel);
        const Point middle = s.rect.centre();
        if (s.title.empty()) {
            const double points = f.text(layout::kBarIconSize);
            const Size size = painter.cogSize(points).value_or(Size{});
            painter.cog(points, { std::round(middle.x - size.w / 2), std::round(middle.y - size.h / 2) }, std::get<Colour>(paint.source));
            continue;
        }
        const Font font = looping || snapping ? f.sizes.semibold() : f.sizes.regular();
        f.canvas.text(s.title, { std::round(middle.x - f.sizes.of(s.title, font).w / 2), s.rect.y + f.text(layout::kBadgePadY) }, font, paint);
    }
}

std::vector<MenuItem> controlsMenu(int controlsMode, bool haveBeatGrids, int followMode, bool zoomEnabled) {
    using namespace settings;
    std::vector<MenuItem> items;
    // A command that is off, not a heading: that looks different in newer systems
    const auto title = [&](const char *text) { items.push_back({ .title = text, .enabled = false }); };
    const auto controls = [&](const char *text, int mode, bool enabled) {
        items.push_back({ .id = mode, .title = text, .enabled = enabled, .checked = controlsMode == mode });
    };
    const auto follow = [&](const char *text, int mode) {
        items.push_back({ .id = kFollowItems + mode, .title = text, .enabled = zoomEnabled, .checked = followMode == mode });
    };
    title("Controls");
    controls("No Controls", ControlsNone, true);
    controls(haveBeatGrids ? "Mixer: Beat Jumps and Loops" : "Mixer: Needs BPM Analyzer", ControlsMixer, haveBeatGrids);
    controls("Analytics: Loudness and Readout", ControlsAnalytics, true);
    items.push_back({ .kind = MenuItem::Kind::Separator });
    title("Zoomed In");
    follow("Don't Follow the Cursor", FollowNone);
    follow("Follow the Cursor", FollowCursor);
    follow("Keep the Cursor Centred", FollowCentre);
    return items;
}

std::vector<MenuItem> sizeMenu(int beats) {
    std::vector<MenuItem> items;
    for (const int choice : kBeatSizeChoices) {
        items.push_back({ .id = choice, .title = std::to_string(choice) + (choice == 1 ? " beat" : " beats"), .checked = choice == beats });
    }
    return items;
}

std::string spokenPosition(double position, double duration) {
    if (duration <= 0) return "No track loaded";
    return num::fixed(position * duration, 0) + " of " + num::fixed(duration, 0) + " seconds";
}

}  // namespace overlay
JL_COMPONENT_END
