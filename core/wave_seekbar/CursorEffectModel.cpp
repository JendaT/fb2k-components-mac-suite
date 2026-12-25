#include "wave_seekbar/CursorEffectModel.h"

#include "wave_seekbar/LayeredShape.h"
#include "wave_seekbar/SeekbarSettings.h"
#include "wave_seekbar/WaveformColorMap.h"
#include "wave_seekbar/WaveformData.h"

#include <algorithm>
#include <cmath>
#include <numbers>

JL_COMPONENT_BEGIN(wave_seekbar)

namespace {

constexpr double kEffectReach = 50.0;           // the effects reach 40 pt from the cursor

// Fire keeps its own colours in every theme
constexpr Colour kFireGlow{ { 1.0, 0.42, 0.08 }, ColourSpace::DisplayP3 };
constexpr Colour kFireCore{ { 1.0, 0.80, 0.40 }, ColourSpace::DisplayP3 };
constexpr jl::Rgba kEmberRed{ 1.0, 0.30, 0.04 };
constexpr jl::Rgba kEmberYellow{ 1.0, 0.84, 0.42 };

constexpr double kFireStepsPerSecond = 120.0;   // a row a step: flames rise ~100 pt/s
constexpr int kFireMaxStepsPerFrame = 6;        // after a stall the fire catches up only this much

constexpr int kTilePixels = 128;                // the crack tile, drawn kTilePoints a side
constexpr double kTilePoints = 64.0;
constexpr int kTileCells = 5;
constexpr std::size_t kRampPixels = 64;
constexpr int kWashSteps = 8;

Colour faded(const Colour &c, double alpha) { return { { c.value.r, c.value.g, c.value.b, alpha }, c.space }; }

Rect circle(double x, double y, double r) { return { x - r, y - r, 2.0 * r, 2.0 * r }; }

std::vector<std::uint8_t> ramp(float (*fade)(float)) {
    std::vector<std::uint8_t> bytes(kRampPixels);
    for (std::size_t i = 0; i < kRampPixels; ++i) {
        const float u = 1.0f - static_cast<float>(i) / static_cast<float>(kRampPixels - 1);
        bytes[i] = static_cast<std::uint8_t>(std::lround(std::clamp(fade(u), 0.0f, 1.0f) * 255.0f));
    }
    return bytes;
}

CrackImages crackImages(const fx::CrackTile &tile, const fx::EarthShades &shades) {
    CrackImages out;
    out.size = tile.size;
    const std::size_t n = tile.crack.size();
    out.pieces.resize(n * 4);
    out.embers.resize(n * 4);
    out.piecesRamp = ramp(fx::scorchFade);
    out.embersRamp = ramp(fx::emberFade);
    const auto put = [](std::vector<std::uint8_t> &to, std::size_t i, const jl::Rgba &c, double alpha) {
        alpha = std::clamp(alpha, 0.0, 1.0);
        const auto byte = [&](double v) { return static_cast<std::uint8_t>(std::lround(std::clamp(v, 0.0, 1.0) * alpha * 255.0)); };
        to[i * 4 + 0] = byte(c.r);
        to[i * 4 + 1] = byte(c.g);
        to[i * 4 + 2] = byte(c.b);
        to[i * 4 + 3] = static_cast<std::uint8_t>(std::lround(alpha * 255.0));
    };
    const auto rgba = [](const theme::RGB &c) { return jl::Rgba{ c.r, c.g, c.b }; };
    const jl::Rgba plate = rgba(shades.plate), crackColour = rgba(shades.crack), ember = rgba(shades.ember), core = rgba(shades.core);
    const auto mixed = [](const jl::Rgba &a, const jl::Rgba &b, double t) {
        return jl::Rgba{ a.r + (b.r - a.r) * t, a.g + (b.g - a.g) * t, a.b + (b.b - a.b) * t };
    };
    for (std::size_t i = 0; i < n; ++i) {
        const double crack = tile.crack[i] / 255.0, shadeOf = tile.plate[i] / 255.0, glow = tile.glow[i] / 255.0;
        // Baked pieces of the wave, some darker than others, split by nearly
        // black cracks
        const double shade = 0.6 + 0.8 * shadeOf;
        const jl::Rgba piece{ plate.r * shade, plate.g * shade, plate.b * shade };
        const double base = 0.3 + 0.45 * (1.0 - shadeOf);
        put(out.pieces, i, mixed(piece, crackColour, crack), base + (0.97 - base) * crack);
        // The hot core in the cracks, the glow round them
        put(out.embers, i, mixed(ember, core, crack), std::max(crack, 0.7 * glow));
    }
    return out;
}

bool same(const fx::EarthShades &a, const fx::EarthShades &b) {
    return a.plate == b.plate && a.crack == b.crack && a.clod == b.clod && a.ember == b.ember && a.core == b.core;
}

}  // namespace

bool CursorEffectModel::drawsCursor(int effect) {
    return effect == settings::CursorEffectFirewall || effect == settings::CursorEffectEarthcrusher;
}

// The animation rate: with sync on, the beat grid's tempo when there is one
// (the section playing), else the BPM tag's; otherwise the effect's own default
double CursorEffectModel::frequency(const Frame &f, double defaultHz) const {
    if (f.sync && f.beatsPerMinute > 0.0) return f.beatsPerMinute / 60.0;
    return animationFrequency(f.sync, f.tagBpm, defaultHz);
}

// Of Firewall and Earthcrusher: 0..1, on the beat with sync on
float CursorEffectModel::pulse(const Frame &f) const {
    return static_cast<float>(oscillator(f.time, frequency(f, 1.5)));
}

// Built from the track's fine blocks on first use
const fx::LevelEnvelope &CursorEffectModel::levels(const Frame &f) {
    const WaveformData *data = f.data;
    if (data == _levelsFor) return _levels;
    _levels.clear();
    _levelsFor = data;
    if (data && data->isValid() && data->sampleRate > 0 && data->blockFrames > 0) {
        const bool stereo = data->channelCount == 2 && data->blockRms[1].size() == data->blockRms[0].size();
        _levels.build(data->blockRms[0].data(), stereo ? data->blockRms[1].data() : nullptr, data->blockRms[0].size(),
                      static_cast<double>(data->blockFrames) / data->sampleRate);
    }
    return _levels;
}

// The track's smoothed level now, 0..1; middling without a waveform
float CursorEffectModel::level(const Frame &f) {
    const fx::LevelEnvelope &l = levels(f);
    if (l.empty() || f.duration <= 0.0) return 0.5f;
    return std::min(1.0f, l.smooth(f.position * f.duration));
}

// The cursor's x at a playback time
double CursorEffectModel::xAt(const Frame &f, double seconds) const {
    return f.duration > 0.0 ? f.width * f.zoom.acrossOf(seconds / f.duration) : NAN;
}

// How far the waveform reaches above and below a lane's centre at x, roughly
// as each style draws it, for sparks thrown off its edge
void CursorEffectModel::edgesAt(const Frame &f, double x, int lane, double amplitude, double &top, double &bottom) const {
    top = bottom = 0.0;
    const analysis::Columns &r = f.picture->columns();
    const std::int64_t column = f.picture->columnAt(x, f.scale);
    if (r.channels == 0 || column < 0 || column >= static_cast<std::int64_t>(r.count)) return;
    const auto c = static_cast<std::size_t>(column);
    const bool two = r.channels == 2;
    const auto up = [&](int ch) { return std::max(0.0f, r.high[ch][c]); };
    const auto down = [&](int ch) { return std::max(0.0f, -r.low[ch][c]); };
    float t, b;
    if (f.split) {
        t = std::max(up(0), down(0));
        b = two ? std::max(up(1), down(1)) : t;
    } else if (f.lanes == 1) {
        t = two ? std::max(up(0), up(1)) : up(0);
        b = two ? std::max(down(0), down(1)) : down(0);
    } else {
        const int ch = two ? lane : 0;
        t = up(ch);
        b = down(ch);
    }
    switch (familyOf(f.style)) {
        case Family::Layered: {
            // Mirrored on a dBFS axis; in Split L up, R down
            const auto frac = [](float peak) { return layered::fraction(peak > 0.0f ? 20.0f * std::log10(peak) : -INFINITY); };
            if (f.split) {
                t = frac(t);
                b = frac(b);
            } else {
                t = b = frac(std::max(t, b));
            }
            break;
        }
        case Family::Classic:
            if (!f.split) t = b = std::max(t, b);
            break;
        case Family::Simple:
            break;
    }
    top = std::min(1.0f, t) * amplitude;
    bottom = std::min(1.0f, b) * amplitude;
}

void CursorEffectModel::draw(const Frame &f) {
    using namespace settings;
    // Zoomed in, the cursor can be off either side: nothing played in view,
    // or all of it, with the effects at the cursor kept out of sight
    if (f.across <= 0.0) return;
    const double played = f.across > 1.0 ? f.width + kEffectReach : f.width * f.across;
    // On a dark background the effects' light brightens what is under it
    // rather than painting over it
    const bool dark = theme::isDark(f.tokens.background);

    _steps.clear();
    const auto fill = [&](double width, double alpha) { _steps.push_back({ DimStep::Kind::Fill, false, alpha, { 0, 0, width, f.height } }); };
    switch (f.effect) {
        case CursorEffectGradient: {
            const double fade = cursorFadeWidth(f.width);
            if (played > fade) fill(played - fade, f.dimming);
            _steps.push_back({ DimStep::Kind::Fade, false, f.dimming, { played - fade, 0, fade, f.height } });
            break;
        }
        case CursorEffectScanline:
            fill(played, f.dimming);
            scanlines(f, played);
            break;
        case CursorEffectPulse: {
            // The entire played part breathes, between 0.3 and 1.0 of the dimming
            const double breath = 0.5 + 0.5 * std::sin(f.time * (frequency(f, 1.5) * 2.0 * std::numbers::pi));
            fill(played, f.dimming * (0.3 + breath * 0.7));
            break;
        }
        case CursorEffectShimmer:
            fill(played, f.dimming * 0.7);
            shimmer(f, played);
            break;
        default:
            fill(played, f.dimming);
            break;
    }
    _painter.dim(_steps, f.background, f.wave);

    switch (f.effect) {
        case CursorEffectGlow:
            // A bloom centred on the cursor line, fading with distance,
            // pulsing. On a light background the accent's haze is kept faint,
            // as it darkens.
            bloom(f, played, p3(f.tokens.accent), p3(dark ? f.tokens.hot : f.tokens.cursor),
                  static_cast<float>(oscillator(f.time, frequency(f, 1.0))), dark ? 1.0f : 0.5f, dark, 1.0f);
            break;
        case CursorEffectParticles: {
            // Sparks thrown off the waveform at the cursor, more and farther
            // the louder the track is there, so they burst on its beats by
            // themselves. A function of the playback time: nothing kept
            // between frames.
            const fx::LevelEnvelope &l = levels(f);
            if (l.empty() || f.duration <= 0.0) return;
            fx::sparksAt(f.position * f.duration, fx::particleSparks(), [&](double t) { return l.burst(t); }, _sparks);
            sparks(f, p3(dark ? f.tokens.hot : f.tokens.deep), p3(f.tokens.accent), dark);
            break;
        }
        case CursorEffectFirewall: {
            // The played part burns: a row of fires behind the cursor, each as
            // tall as the track is loud there and taller towards the cursor,
            // with the warm light and embers at the cursor. The cursor's own
            // fire, the tallest, stands on it (drawCursor), from the same
            // field. Higher where the track is loud, flaring with the pulse.
            const float beat = pulse(f);
            stepFire(f.height, 0.35f + 0.8f * level(f) + 0.25f * beat, f.now);
            fireRow(f, played);
            bloom(f, played, kFireGlow, kFireCore, beat, 0.8f, dark, 0.0f);
            if (f.duration <= 0.0) return;
            const fx::LevelEnvelope &l = levels(f);
            fx::sparksAt(f.position * f.duration, fx::emberSparks(), [&](double t) { return 0.4f + l.burst(t); }, _sparks);
            embers(f, dark);
            break;
        }
        case CursorEffectEarthcrusher:
            if (f.picture->built()) earthcrusher(f, played);     // else no waveform to crack
            break;
        default:
            break;
    }
}

// Four lines with speeds and phases of their own, travelling back and forth
// within 30 pt of the cursor and fainter away from it
void CursorEffectModel::scanlines(const Frame &f, double played) {
    constexpr double kRange = 30.0;
    const double base = frequency(f, 1.0);
    const double speeds[] = { base * 2.5, -base * 1.8, base * 3.2, -base * 2.1 };
    constexpr double kPhases[] = { 0.0, 1.57, 3.14, 4.71 };
    constexpr double kAlphas[] = { 0.3, 0.25, 0.35, 0.2 };
    for (int i = 0; i < 4; ++i) {
        const double offset = std::sin(f.time * speeds[i] + kPhases[i]) * kRange;
        const double x = played + offset;
        if (x < 0 || x > f.width) continue;
        const double fade = 1.0 - (std::fabs(offset) / kRange) * 0.5;
        _steps.push_back({ DimStep::Kind::Line, true, kAlphas[i] * fade, { x, 0, 1.5, f.height } });
    }
}

// Bands of oscillating brightness behind the cursor
void CursorEffectModel::shimmer(const Frame &f, double played) {
    constexpr double kWidth = 30.0;
    constexpr int kBands = 5;
    const double base = frequency(f, 2.5);
    for (int i = 0; i < kBands; ++i) {
        const double phase = f.time * base * 2.0 * std::numbers::pi + i * 0.8;
        const double alpha = (0.5 + 0.5 * std::sin(phase)) * 0.3;
        const double x = played - kWidth + (i * kWidth / kBands);
        if (x < 0) continue;
        _steps.push_back({ DimStep::Kind::Fill, true, alpha, { x, 0, kWidth / kBands, f.height } });
    }
}

// A bloom centred on the cursor line at x over the full height: `halo` fading
// with distance, a thin `core` at the line. `beat` 0..1 widens and brightens
// it; `strength` scales it all, `coreShare` the core alone.
void CursorEffectModel::bloom(const Frame &f, double x, const Colour &halo, const Colour &core, float beat, float strength,
                              bool screen, float coreShare) {
    beat = std::clamp(beat, 0.0f, 1.0f);
    strength = std::clamp(strength, 0.0f, 1.0f);
    if (strength <= 0.0f || f.height <= 0.0) return;

    // The halo: radius 5-9 pt, reaching five radii, both sides of the line;
    // the core: a hot line about a point either side
    constexpr float kReachRadii = 5.0f, kCoreReachRadii = 4.0f;
    const double reach = (5.0 + 4.0 * beat) * kReachRadii;
    const double peak = (0.30 + 0.35 * beat) * strength;
    const double corePeak = (0.45 + 0.35 * beat) * strength * std::clamp(coreShare, 0.0f, 1.0f);

    std::vector<Gradient> layers;
    // One gradient across both sides, the stops mirrored about the line: two
    // meeting at it would paint its pixel column twice
    const auto add = [&](const Colour &colour, double most, double layerReach, float radii) {
        if (most <= 0.0) return;
        const auto stops = fx::glowStops(radii);
        constexpr int kLast = fx::kGlowStops - 1;
        Gradient g;
        g.from = { x - layerReach, 0 };
        g.to = { x + layerReach, 0 };
        for (int i = -kLast; i <= kLast; ++i) {
            const fx::GlowStop &s = stops[static_cast<std::size_t>(std::abs(i))];       // 0 at the line
            g.stops.emplace_back(0.5 + 0.5 * (i < 0 ? -1.0 : 1.0) * s.location, faded(colour, most * s.alpha));
        }
        layers.push_back(std::move(g));
    };
    add(halo, peak, reach, kReachRadii);
    add(core, corePeak, 1.0 * kCoreReachRadii, kCoreReachRadii);
    _painter.glow({ x - reach, 0, 2.0 * reach, f.height }, layers, screen);
}

void CursorEffectModel::sendDots(const Rect *clip, bool screen) { _painter.dots(_dots, clip, screen); }

// The sparks off the waveform's edges: fresh hot ones in `hot`, the rest in
// `cool`. One batch per colour and alpha step: a fill per spark would cost a
// few hundred fills a frame.
void CursorEffectModel::sparks(const Frame &f, const Colour &hot, const Colour &cool, bool screen) {
    if (_sparks.empty()) return;
    const Lanes lanes = lanesFor(f.waveHeight, 1.0, f.lanes, familyOf(f.style));
    // Three batches an alpha step, drawn in this order
    enum { kHalo, kHot, kCool, kTones };
    _dots.resize(static_cast<std::size_t>(kTones * kAlphaSteps));
    for (int step = 0; step < kAlphaSteps; ++step) {
        const double alpha = (step + 0.5) / kAlphaSteps;
        const auto at = static_cast<std::size_t>(step * kTones);
        _dots[at + kHalo].colour = faded(cool, alpha * 0.14);
        _dots[at + kHot].colour = faded(hot, alpha);
        _dots[at + kCool].colour = faded(cool, alpha);
        for (int tone = 0; tone < kTones; ++tone) _dots[at + static_cast<std::size_t>(tone)].dots.clear();
    }
    for (const fx::Spark &s : _sparks) {
        const int slot = std::min(lanes.count * 2 - 1, static_cast<int>(s.pick * static_cast<float>(lanes.count * 2)));
        const int lane = slot / 2;
        const bool up = (slot & 1) == 0;
        const double x0 = xAt(f, s.born);
        if (!std::isfinite(x0)) continue;
        double top = 0, bottom = 0;
        edgesAt(f, x0, lane, lanes.amplitude, top, bottom);
        const double out = (up ? top : bottom) * s.edge + s.rise * lanes.amplitude;
        const double x = x0 + s.dx;
        const double y = f.waveY + lanes.centre[lane] + (up ? out : -out);
        const int step = std::clamp(static_cast<int>(s.alpha * kAlphaSteps), 0, kAlphaSteps - 1);
        const auto at = static_cast<std::size_t>(step * kTones);
        const double r = s.size * 0.5;
        _dots[at + (s.heat > 0.5f && s.age < 0.4f ? kHot : kCool)].dots.push_back(circle(x, y, r));
        // On a dark background the young ones get a halo, so they glow. Only
        // those: hundreds of overlapping halos cost several milliseconds.
        if (screen && s.age < 0.35f) _dots[at + kHalo].dots.push_back(circle(x, y, r * 2.6));
    }
    sendDots(nullptr, screen);
}

// Embers rising off the wall
void CursorEffectModel::embers(const Frame &f, bool screen) {
    if (_sparks.empty()) return;
    _dots.resize(static_cast<std::size_t>(2 * kAlphaSteps));
    for (int step = 0; step < kAlphaSteps; ++step) {
        for (int tone = 0; tone < 2; ++tone) {
            DotBatch &batch = _dots[static_cast<std::size_t>(step * 2 + tone)];
            batch.colour = faded(Colour{ tone == 0 ? kEmberYellow : kEmberRed, ColourSpace::Srgb }, (step + 0.5) / kAlphaSteps);
            batch.dots.clear();
        }
    }
    for (const fx::Spark &s : _sparks) {
        const double x = xAt(f, s.born) + s.dx;
        if (!std::isfinite(x)) continue;
        // Started somewhere up the wall's lower part, climbed by `rise` heights
        const double y = f.height * (0.75 * s.pick + s.rise);
        const int step = std::clamp(static_cast<int>(s.alpha * kAlphaSteps), 0, kAlphaSteps - 1);
        _dots[static_cast<std::size_t>(step * 2 + (s.age < 0.45f ? 0 : 1))].dots.push_back(circle(x, y, s.size * 0.5));
    }
    const Rect clip{ 0, 0, f.width, f.height };
    sendDots(&clip, screen);
}

// Steps the fire for a view that high by the clock, fed by `fuel`
// (FireField::step), so extra redraws don't speed it up. Once a frame.
void CursorEffectModel::stepFire(double height, float fuel, double now) {
    if (height <= 0.0 || !std::isfinite(now)) return;
    // Cells of about a point (coarser on a tall view, so the field stays a
    // few thousand cells). The field is wider than the flames, which lean
    // back: the cursor sits right of its middle.
    const double cell = std::clamp(height / 110.0, 0.75, 2.0);
    const double wall = std::clamp(height * 0.65, 30.0, 72.0);
    const int cols = std::max(8, static_cast<int>(std::lround(wall / cell)));
    const int rows = std::max(8, static_cast<int>(std::ceil(height / cell)));
    const int source = static_cast<int>(std::lround(cols * 0.6));
    if (_fire.width() != cols || _fire.height() != rows || _fire.source() != source) {
        _fire.resize(cols, rows, source);
        _fireHistory.reset(cols, rows);
        // Lit, not growing from nothing, with a history for the row
        for (int i = 0; i < rows + fx::FireHistory::kFrames; ++i) {
            _fire.step(fuel);
            _fireHistory.push(_fire);
        }
        _fireClock = now;
    }
    _fireCell = cell;
    int steps = 0;
    if (_fireClock < 0.0 || now < _fireClock || now - _fireClock > 0.5) {
        _fireClock = now;
        steps = 1;
    } else {
        steps = static_cast<int>((now - _fireClock) * kFireStepsPerSecond);
        _fireClock += steps / kFireStepsPerSecond;
    }
    for (int i = 0; i < std::min(steps, kFireMaxStepsPerFrame); ++i) {
        _fire.step(fuel);
        _fireHistory.push(_fire);
    }
}

// The row of fires along the played part up to the cursor, anchored at the
// track's start
void CursorEffectModel::fireRow(const Frame &f, double cursorX) {
    if (_fireHistory.count() == 0 || !(_fireCell > 0.0) || !(f.scale > 0.0)) return;
    const int width = _fire.width(), source = _fire.source();
    // Fires half as far apart as their flames are wide (the bed burns over
    // about 40 % of the field): overlapping, from different moments, they
    // make one wall with no gaps
    const double spacing = width * _fireCell * 0.2;
    const double trackStart = f.width * f.zoom.acrossOf(0.0);
    const double left = std::max(0.0, trackStart);
    const double right = std::min(f.width, cursorX + (width - source) * _fireCell);
    if (!(right > left)) return;
    const fx::LevelEnvelope &l = levels(f);
    const bool known = !l.empty() && f.duration > 0.0 && f.width > 0.0;
    fx::layoutFires(trackStart, left, cursorX, spacing, [&](double x) {
        return known ? std::min(1.0f, l.smooth(f.zoom.positionAt(x / f.width) * f.duration)) : 0.5f;
    }, _firePlaces);
    if (_firePlaces.empty()) return;

    // One heat grid for the row in field cells, from a fire's reach left of
    // `left` (so the first fire shows whole) to `right`
    const double originX = left - std::max(source, width - source) * _fireCell;
    const int outW = static_cast<int>(std::ceil((right - originX) / _fireCell));
    const int outH = _fire.height();
    _fireColumns.clear();
    for (const fx::FirePlace &p : _firePlaces) {
        _fireColumns.push_back({ static_cast<int>(std::lround((p.x - originX) / _fireCell)), p.scale, p.width, p.heat, p.age, p.mirror });
    }
    fx::composeFires(_fireHistory, source, _fireColumns, outW, outH, _rowHeat);

    // Only the rows that burn, top row first (image order), softened
    // sideways so the fires' beds run together
    int rows = 0;
    for (int y = outH - 1; y >= 0 && rows == 0; --y) {
        const std::uint8_t *row = &_rowHeat[static_cast<std::size_t>(y) * static_cast<std::size_t>(outW)];
        if (std::any_of(row, row + outW, [](std::uint8_t v) { return v > 24; })) rows = std::min(outH, y + 2);
    }
    if (rows == 0) return;
    _rowSoft.resize(static_cast<std::size_t>(outW) * static_cast<std::size_t>(rows));
    for (int y = 0; y < rows; ++y) {
        const std::uint8_t *in = &_rowHeat[static_cast<std::size_t>(y) * static_cast<std::size_t>(outW)];
        std::uint8_t *out = &_rowSoft[static_cast<std::size_t>(rows - 1 - y) * static_cast<std::size_t>(outW)];
        for (int x = 0; x < outW; ++x) {
            const int before = in[std::max(0, x - 1)], after = in[std::min(outW - 1, x + 1)];
            out[x] = static_cast<std::uint8_t>((before + 2 * in[x] + after + 2) / 4);
        }
    }

    // Its left edge on a whole pixel
    HeatRow row;
    row.heat = _rowSoft.data();
    row.columns = outW;
    row.rows = rows;
    row.pixelColumns = static_cast<std::size_t>(std::max<std::int64_t>(1, std::llround(outW * _fireCell * f.scale)));
    row.pixelRows = static_cast<std::size_t>(std::max<std::int64_t>(1, std::llround(rows * _fireCell * f.scale)));
    row.rect = { std::floor(originX * f.scale) / f.scale, 0, static_cast<double>(row.pixelColumns) / f.scale,
                 static_cast<double>(row.pixelRows) / f.scale };
    _painter.fireRow(row, { 0, 0, f.width, f.height });
}

// Behind the jagged cursor (drawCursor) the 20-40 pt of waveform it just went
// over lies scorched and cracked, the freshest cracks still glowing, longer
// where the track is loud; clods and hot bits are kicked up on its beats. All
// in shades of the wave colour, burnt.
void CursorEffectModel::earthcrusher(const Frame &f, double played) {
    const fx::EarthShades shades = fx::earthShades(f.tokens.accent);
    const float now = level(f);
    const double length = 20.0 + 20.0 * now;
    const float flicker = std::clamp(0.75f + 0.25f * fx::noise1(static_cast<float>(std::fmod(f.now, 1000.0)) * 9.0f, 77u), 0.0f, 1.0f);
    const float heat = std::clamp(0.6f + 0.4f * now, 0.0f, 1.0f);
    const bool dark = theme::isDark(f.tokens.background);
    // The waveform's silhouette where it was drawn: its pixels per point are
    // the screen's, or as stretched during a live resize. Cut down to the zone,
    // so the clip covers a few thousand pixels, not the whole view.
    const MaskPlacement &placed = f.picture->placement();
    const double maskWidth = static_cast<double>(f.picture->maskWidth());
    const double scale = placed.stretched && placed.width > 0.0 ? maskWidth / placed.width : f.scale;
    const double left = std::max(played - length, placed.x), right = left + (std::min(played, placed.x + placed.width) - left);
    const double from = std::max(0.0, std::floor((left - placed.x) * scale));
    const double to = std::min(maskWidth, std::ceil((right - placed.x) * scale));
    if (f.waveHeight > 0.0 && scale > 0.0) {
        if (!_cracksMade || !same(_crackShades, shades)) {
            if (!_cracksMade) _crackTile = fx::makeCrackTile(kTilePixels, kTileCells, 0x3C6EF372u);
            _cracksMade = true;
            _crackShades = shades;
            _painter.setCrackImages(crackImages(_crackTile, shades));
        }
        if (right > left && to > from) {
            ScorchPlan plan;
            plan.zone = { played - length, f.waveY, length, f.waveHeight };
            plan.maskFrom = static_cast<std::size_t>(from);
            plan.maskTo = static_cast<std::size_t>(to);
            plan.maskRect = { placed.x + from / scale, f.waveY, (to - from) / scale, f.waveHeight };
            // Charring: a wash of the crack colour, darkest at the cursor
            plan.wash.from = { plan.zone.right(), 0 };
            plan.wash.to = { plan.zone.x, 0 };
            for (int i = 0; i < kWashSteps; ++i) {
                const float u = static_cast<float>(i) / (kWashSteps - 1);
                plan.wash.stops.emplace_back(u, p3(shades.crack, 0.55 * heat * fx::scorchFade(u)));
            }
            // Anchored at the track's start, so the cracks stay put on the
            // waveform as the zone moves along
            plan.tile = { f.width * f.zoom.acrossOf(0.0), f.waveY, kTilePoints, kTilePoints };
            plan.piecesAlpha = 0.4 + 0.6 * heat;
            const double emberWidth = length * 0.7;
            plan.embersAlpha = flicker * heat;
            plan.embersRect = { plan.zone.right() - emberWidth, f.waveY, emberWidth, f.waveHeight };
            plan.screen = dark;
            _painter.scorch(plan);
        }
    }
    const fx::LevelEnvelope &l = levels(f);
    if (l.empty() || f.duration <= 0.0) return;
    fx::sparksAt(f.position * f.duration, fx::debrisSparks(), [&](double t) { return l.burst(t); }, _sparks);
    sparks(f, p3(shades.ember), p3(shades.clod), false);
}

void CursorEffectModel::drawCursor(const Frame &f, const Rect &rect, double x) {
    if (f.effect == settings::CursorEffectFirewall) {
        // The field, standing on the line
        if (_fire.empty() || !(_fireCell > 0.0)) return;
        const int cols = _fire.width(), rows = _fire.height();
        _wallPixels.resize(static_cast<std::size_t>(cols) * static_cast<std::size_t>(rows) * 4);
        _fire.paint(_wallPixels.data(), static_cast<std::size_t>(cols) * 4);
        _painter.fireWall(_wallPixels.data(), cols, rows,
                          { x - (_fire.source() + 0.5) * _fireCell, rect.y, cols * _fireCell, rows * _fireCell }, rect);
        return;
    }
    fx::jaggedLine(static_cast<float>(rect.h), 5.0f, 2.0f + 2.5f * pulse(f) + 1.5f * level(f), f.now, 0x6A09E667u, _jags);
    if (_jags.size() < 2) return;
    _line.clear();
    for (const auto &[dx, y] : _jags) _line.push_back({ x + dx, rect.y + y });
    // A fissure: a glow round it, its dark broken edges, a hot core; the
    // dark edges keep the light core legible on a light background too
    const fx::EarthShades shades = fx::earthShades(f.tokens.accent);
    _painter.jaggedLine(_line, { { p3(shades.ember, 0.35), 5.0 }, { p3(shades.crack, 0.9), 2.6 }, { p3(shades.core), 1.0 } }, 4.0);
}

JL_COMPONENT_END
