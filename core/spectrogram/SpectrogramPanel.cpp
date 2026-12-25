#include "spectrogram/SpectrogramPanel.h"
#include "spectrogram/SpectrogramThemes.h"
#include <algorithm>
#include <cmath>

JL_COMPONENT_BEGIN(spectrogram)

using namespace config;

// Label colors, as in the Spectrum Analyzer: the background pushed most
// of the way to white (or black on a light background), decades further.
static constexpr double kLabelInk = 0.62;
static constexpr double kDecadeInk = 0.92;

// A new plot size along the frequency axis is adopted once it has held this long.
static constexpr double kResizeSettle = 0.25;

// In Display P3, as the panel's colours are: a mix in another space could clip saturated theme colours.
static Paint mixed(const Colour& a, const Colour& b, double t) { return {Colour{mix(a.value, b.value, t), ColourSpace::DisplayP3}}; }

static Paint withAlpha(Colour c, double alpha) {
    c.value.a = alpha;
    return {c};
}

// A path of its own rather than Shape::rounded: where the outline starts and which way it runs shows in the pixels of
// a line this thin.
static Path roundedBox(const Rect& r, double radius) {
    using Kind = PathSegment::Kind;
    const double bend = radius * (1.0 - 0.55228);
    const double left = r.x, bottom = r.y, right = r.right(), top = r.bottom();   // y up
    return {
        {Kind::Move, {left + radius, top}, {}, {}},
        {Kind::Cubic, {left + bend, top}, {left, top - bend}, {left, top - radius}},
        {Kind::Line, {left, bottom + radius}, {}, {}},
        {Kind::Cubic, {left, bottom + bend}, {left + bend, bottom}, {left + radius, bottom}},
        {Kind::Line, {right - radius, bottom}, {}, {}},
        {Kind::Cubic, {right - bend, bottom}, {right, bottom + bend}, {right, bottom + radius}},
        {Kind::Line, {right, top - radius}, {}, {}},
        {Kind::Cubic, {right, top - bend}, {right - bend, top}, {right - radius, top}},
        {Kind::Close, {}, {}, {}},
    };
}

void SpectrogramPanel::reload(SettingsStore& store) {
    const Display settings = readDisplay(store, fullScreen);
    if (_settings.misplacedIn(settings)) _strip.clear();
    _settings = settings;
    _strip.setDirection(settings.horizontal, settings.reverse);
    buildLut(store, settings.colormap, _lut);
    _lutSpace = colormap::isDisplayP3Map(settings.colormap) ? ColourSpace::DisplayP3 : ColourSpace::Srgb;
}

void SpectrogramPanel::layout(Size bounds, double columnsPerPoint, double now) {
    _bounds = bounds;
    _layout = layoutPanel(_settings, bounds, *_text);
    const int wanted = static_cast<int>(std::lround(frequencyLength() * columnsPerPoint));
    if (wanted != _wantedRows) {
        _wantedRows = wanted;
        _wantedSince = now;
    }
    dropPassed(columnsPerPoint);
}

int SpectrogramPanel::rows(double now) {
    if (_rows != _wantedRows && (_rows == 0 || now - _wantedSince >= kResizeSettle)) _rows = _wantedRows;
    return _rows;
}

std::array<std::uint32_t, colormap::kLutSize> SpectrogramPanel::lutIn(ColourSpace space) const {
    std::array<std::uint32_t, colormap::kLutSize> out;
    for (std::size_t i = 0; i < out.size(); ++i) {
        if (space == _lutSpace) { out[i] = _lut[i]; continue; }
        const Colour c = lutColour(_lut[i]);
        out[i] = Argb::from(space == ColourSpace::Srgb ? toSrgb(c) : toDisplayP3(c)).value;
    }
    return out;
}

std::optional<bool> SpectrogramPanel::pinnedToDark() const {
    if (ignoresColourMode) return std::nullopt;
    if (_settings.colorMode == ColorModeLight) return false;
    if (_settings.colorMode == ColorModeDark) return true;
    return std::nullopt;
}

bool SpectrogramPanel::isDark(bool hostIsDark) const { return pinnedToDark().value_or(hostIsDark); }

std::optional<Colour> SpectrogramPanel::background(bool hostIsDark) const {
    if (transparent) return std::nullopt;
    return colours(isDark(hostIsDark)).background;
}

SpectrogramPanel::Colours SpectrogramPanel::colours(bool dark) const {
    Colours c;
    c.background = themeColour({dark ? _settings.bgColorDark : _settings.bgColorLight});
    c.grid = themeColour({dark ? _settings.gridColorDark : _settings.gridColorLight});
    c.grid.value.a = std::clamp(_settings.gridOpacity, 0, 100) / 100.0;
    // White on a dark background, black on a light one
    const Rgba& b = c.background.value;
    const double ink = 0.2126 * b.r + 0.7152 * b.g + 0.0722 * b.b < 0.5 ? 1.0 : 0.0;
    c.ink = {{ink, ink, ink, 1.0}, ColourSpace::DisplayP3};
    return c;
}

Colour SpectrogramPanel::colourForLevel(double level) const {
    constexpr int kLast = colormap::kLutSize - 1;
    return lutColour(_lut[std::clamp(static_cast<int>(std::lround(level * kLast)), 0, kLast)]);
}

void SpectrogramPanel::draw(Canvas& canvas, bool hostIsDark) const {
    if (_layout.plot.w < 1.0 || _layout.plot.h < 1.0) return;
    const Colours c = colours(isDark(hostIsDark));
    if (_layout.axis || _settings.gridOpacity > 0) drawAxis(canvas, c);
    if (_layout.legend) drawLegend(canvas, c);
    if (_held) drawReadout(canvas, c, *_held);
}

// A line across the plot, `along` points from the start of the frequency axis,
// on whole pixels and inside the plot.
Path SpectrogramPanel::markAt(double along) const {
    const Rect& p = _layout.plot;
    Path line;
    if (_settings.horizontal) {
        const double x = std::min(std::floor(p.x + along), p.right() - 1.0) + 0.5;
        addLines(line, {{x, p.y}, {x, p.bottom()}});
    } else {
        const double y = std::min(std::floor(p.y + along), p.bottom() - 1.0) + 0.5;
        addLines(line, {{p.x, y}, {p.right(), y}});
    }
    return line;
}

void SpectrogramPanel::drawAxis(Canvas& canvas, const Colours& c) const {
    const Font font = labelFont(_settings.freqFontSize, 400), decadeFont = labelFont(_settings.freqFontSize, 600);
    const Paint paint = mixed(c.background, c.ink, kLabelInk), decadePaint = mixed(c.background, c.ink, kDecadeInk);
    const Size label = _layout.axisLabel;
    const Rect& p = _layout.plot;

    // Labels side by side need their width as the gap; stacked, their height.
    const double gap = _settings.horizontal ? label.w + 8.0 : label.h + 2.0;
    for (double hz : labelFrequencies(_settings, frequencyLength(), gap)) {
        const double along = SpectrogramEngine::fractionForHz(_settings.scale, _settings.minHz, _settings.maxHz, hz) * frequencyLength();
        if (_settings.gridOpacity > 0) canvas.stroke(Shape::of(markAt(along)), {c.grid}, {});
        if (!_layout.axis) continue;

        const std::string text = compactHz(hz);
        const bool decade = isDecade(hz);
        const Font& f = decade ? decadeFont : font;
        // The order of the arguments decides what a place that is no number becomes: the axis' start.
        Point at;
        if (_settings.horizontal) {
            // Centred under its frequency, kept whole within the plot's width.
            const double width = _text->measure(text, f).width;
            at = {std::max(p.x, std::min(p.x + along - width / 2.0, p.right() - width)), p.y - _layout.axisHeight + kAxisRowPad};
        } else {
            at = {p.right() + kAxisGap, std::max(0.0, std::min(p.y + along - label.h / 2.0, _bounds.h - label.h))};
        }
        canvas.text(text, at, f, decade ? decadePaint : paint);
    }
}

// Color bar beside the frequency labels with the dB level each color stands for.
void SpectrogramPanel::drawLegend(Canvas& canvas, const Colours& c) const {
    const Font font = labelFont(_settings.dbFontSize, 400);
    const Paint paint = mixed(c.background, c.ink, kLabelInk);
    const double labelHeight = _layout.dbLabelHeight;
    const double inset = std::ceil(labelHeight / 2.0) + 1.0;   // keeps the end labels inside
    const double left = _layout.plot.right() + (!_settings.horizontal && _layout.axis ? _layout.axisWidth : 0.0) + kLegendGap;
    const Rect bar{left, _layout.plot.y + inset, kBarWidth, _layout.plot.h - 2.0 * inset};
    if (bar.h < 20.0) return;

    constexpr int kStops = 33;
    Gradient gradient{.from = {bar.x, bar.y}, .to = {bar.x, bar.bottom()}};
    for (int i = 0; i < kStops; ++i) {
        const double at = static_cast<double>(i) / (kStops - 1);
        gradient.stops.emplace_back(at, colourForLevel(at));
    }
    canvas.pushClip(Shape::of(bar));
    canvas.gradient(gradient);
    canvas.pop();

    const int floorDb = _settings.topDb - _settings.rangeDb;
    for (const DbLabel& label : _layout.dbLabels) {
        const double y = bar.y + bar.h * static_cast<double>(label.db - floorDb) / _settings.rangeDb;
        canvas.text(label.text, {bar.right() + kBarLabelGap, y - labelHeight / 2.0}, font, paint);
    }
}

// Marker line across the plot at the cursor's frequency, plus a label box
// beside the cursor (flipped to stay inside the view).
void SpectrogramPanel::drawReadout(Canvas& canvas, const Colours& c, Point held) const {
    const Rect& p = _layout.plot;
    double t = (_settings.horizontal ? held.x - p.x : held.y - p.y) / frequencyLength();
    if (t < 0) t = 0; else if (t > 1) t = 1;

    // Marker in the colormap's accent, over a soft line of the panel
    // background so it stays visible on parts of the picture of that color.
    const Colour accent = lutColour(colormap::accentColor(_lut));
    const Shape line = Shape::of(markAt(t * frequencyLength()));
    canvas.stroke(line, withAlpha(c.background, 0.55), {.width = 3.0});
    canvas.stroke(line, {accent}, {});

    // Box as in the Spectrum Analyzer: "702 Hz   F5", the note in the accent.
    const double hz = SpectrogramEngine::hzForFraction(_settings.scale, _settings.minHz, _settings.maxHz, t);
    const Font font = labelFont(_settings.freqFontSize, 500);
    const std::string number = readoutHz(hz) + "   ", note = noteName(hz);
    const TextMetrics size = _text->measure(number + note, font);
    constexpr double kPadX = 8.0, kPadY = 4.0, kOff = 10.0, kRadius = 5.0;
    const double w = std::ceil(size.width) + 2 * kPadX, h = std::ceil(size.height) + 2 * kPadY;

    double x = held.x + kOff, y = held.y + kOff;
    if (x + w > _bounds.w) x = held.x - kOff - w;
    if (y + h > _bounds.h) y = held.y - kOff - h;
    x = std::max(0.0, std::min(x, _bounds.w - w));
    y = std::max(0.0, std::min(y, _bounds.h - h));

    const Shape box = Shape::of(roundedBox({x, y, w, h}, kRadius));
    canvas.fill(box, withAlpha(c.background, 0.92));
    canvas.stroke(box, withAlpha(accent, 0.5), {});
    canvas.text(number, {x + kPadX, y + kPadY}, font, {c.ink});
    canvas.text(note, {x + kPadX + _text->measure(number, font).width, y + kPadY}, font, {accent});
}

SpectrogramPanel::Pressed SpectrogramPanel::press(const PointerInput& p) {
    if (p.secondary) return Pressed::Menu;
    if (p.clicks == 2) {
        _held.reset();
        return Pressed::FullScreen;
    }
    _held = p.at;
    return Pressed::Readout;
}

bool SpectrogramPanel::drag(Point at) {
    if (_held) _held = at;
    return _held.has_value();
}

bool SpectrogramPanel::release() {
    const bool was = _held.has_value();
    _held.reset();
    return was;
}

JL_COMPONENT_END
