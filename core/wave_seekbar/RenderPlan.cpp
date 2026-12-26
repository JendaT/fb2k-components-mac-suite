#include "wave_seekbar/RenderPlan.h"

#include "wave_seekbar/LayeredShape.h"
#include "wave_seekbar/MaskPaths.h"
#include "wave_seekbar/SeekbarSettings.h"
#include "wave_seekbar/SimpleShape.h"
#include "wave_seekbar/WaveformColorMap.h"

#include <algorithm>
#include <cmath>

JL_COMPONENT_BEGIN(wave_seekbar)

namespace {

// Layered: peak envelope fill and edge, then the loudness body tinted by the
// passage's spectral balance (theme::tintColor)
constexpr double kPeakFillAlpha = 0.26;
constexpr double kPeakEdgeAlpha = 0.55;
constexpr float kTwoTonePeakMix = 0.5f;                      // accent towards the background
constexpr float kGlowPeakMix[3] = { 0.82f, 0.55f, 0.20f };   // edge, mid, centre

// Classic styles draw as the original did: 2048 one-point strokes at their
// bucket positions (the antialiasing gives them their fine texture), halves
// without a gap, peaks 4 pt from the edges. All 4096 strokes in one path take
// CoreGraphics 20-60 ms, so they are stroked in runs. Where two runs meet, the
// neighbouring strokes' overlap is blended instead of merged, a few pixels
// slightly off.
constexpr std::size_t kClassicBuckets = 2048;
constexpr std::size_t kClassicStrokeRun = 256;

// The outline of the heights, broken where they drop under half a pixel so
// silence leaves only the centre line, and where they sit at full scale so a
// track limited to 0 dBFS doesn't draw a flat line along the top
constexpr float kEdgeCeiling = 0.995f;   // within ~0.2 dB of 0 dBFS on the -36 dB axis

// One path with a vertex per pixel column takes CoreGraphics 0.1-0.35 s to
// stroke, on the main thread, and runs of 16 take about half as long as runs
// of 64. Each run starts where the last one ended; round caps close the joins.
constexpr std::size_t kEdgeChunk = 16;

void strokeEdge(MaskSink &sink, const std::vector<float> &frac, double centreY, double amplitude, double dir) {
    std::size_t points = 0;
    const auto finishRun = [&] {
        points > 1 ? sink.stroke() : sink.drop();
        points = 0;
    };
    for (std::size_t c = 0; c < frac.size(); ++c) {
        const double h = frac[c] * amplitude;
        if (h < 0.5 || frac[c] >= kEdgeCeiling) { finishRun(); continue; }
        const Point p{ static_cast<double>(c) + 0.5, centreY + dir * h };
        points == 0 ? sink.moveTo(p.x, p.y) : sink.lineTo(p.x, p.y);
        if (++points == kEdgeChunk) {
            sink.stroke();
            sink.moveTo(p.x, p.y);
            points = 1;
        }
    }
    finishRun();
}

template <typename ColourAt>
std::vector<std::uint8_t> strip(std::size_t width, ColourAt colourAt) {
    const auto byte = [](float v) { return static_cast<std::uint8_t>(std::lround(std::clamp(v, 0.0f, 1.0f) * 255)); };
    std::vector<std::uint8_t> pixels(width * 4);
    for (std::size_t c = 0; c < width; ++c) {
        const theme::RGB colour = colourAt(c);
        pixels[c * 4] = byte(colour.r);
        pixels[c * 4 + 1] = byte(colour.g);
        pixels[c * 4 + 2] = byte(colour.b);
        pixels[c * 4 + 3] = 255;
    }
    return pixels;
}

theme::RGB rgb(const Rgb &c) { return { static_cast<float>(c.r), static_cast<float>(c.g), static_cast<float>(c.b) }; }

}  // namespace

void WaveformPicture::drop() {
    _painter.dropMasks();
    _built = false;
    _width = _height = 0;
    _columns = {};
    recolour();
}

void WaveformPicture::draw(Canvas &canvas, const Frame &f, const WaveformLook &look) {
    if (f.pixelWidth == 0 || f.pixelHeight == 0) return;

    // The part of the track in view (less than the view when centring shows
    // space beyond its ends), and a pixel's share of the track
    const double grid = f.zoom.span() / static_cast<double>(f.pixelWidth);
    const double from = std::max(0.0, f.zoom.start), to = std::min(1.0, f.zoom.end());
    if (!(to > from)) return;
    const bool covered = _built && f.pixelHeight == _height && _family == familyOf(look.style) && _mono == look.mono &&
                         _viewWidth == f.pixelWidth && _viewZoom == f.zoom.zoom &&
                         from >= _range.start - grid / 2 && to <= _range.end() + grid / 2;
    if (!covered && drawStretched(canvas, f, look, from, to)) return;
    if (!covered) {
        // A view's width more on each side, on whole pixels of the track;
        // else just what is in view
        double m0 = from, m1 = to;
        if (f.wider) {
            m0 = std::max(0.0, std::floor((f.zoom.start - f.zoom.span()) / grid) * grid);
            m1 = std::min(1.0, f.zoom.end() + f.zoom.span());
        }
        ZoomRange range;
        range.zoom = 1.0 / (m1 - m0);
        range.start = m0;
        const auto width = static_cast<std::size_t>(std::max<std::int64_t>(1, std::llround((m1 - m0) / grid)));
        if (!build(f, look, range, width)) {
            drop();
            return;
        }
    }
    if (!_coloured && !colour(f.scale, look)) return;

    // At whole pixels, so the picture is never resampled
    const std::int64_t offset = std::llround((_range.start - f.zoom.start) / grid);
    const double x = static_cast<double>(offset) / f.scale, width = static_cast<double>(_width) / f.scale;
    _placement = { x, width, offset, false };
    canvas.pushClip(Shape::of(f.rect));
    _painter.drawPicture({ f.rect.x + x, f.rect.y, width, f.rect.h }, false);
    canvas.pop();
}

void WaveformPicture::gather(const WaveformData &data, std::size_t pixelWidth, double points) {
    if (pixelWidth == 0 || (_width == pixelWidth && _columns.count == pixelWidth)) return;
    drop();
    _range = {};
    _columns = analysis::aggregateColumns(data, pixelWidth, 0.0, 1.0, nullptr);
    _width = pixelWidth;
    _placement = { 0.0, points, 0, false };
}

// During a live resize: the picture stretched into the new rect instead of
// masks rebuilt at every step (coloured again at the masks' size if it was
// freed). Not when the masks can't stand in (none yet, another style family or
// channel mode, another zoom, or the view left them).
bool WaveformPicture::drawStretched(Canvas &canvas, const Frame &f, const WaveformLook &look, double from, double to) {
    StretchQuery q;
    q.liveResize = f.resizing;
    q.haveMasks = _built;
    q.sameShape = _family == familyOf(look.style) && _mono == look.mono;
    q.maskViewZoom = _viewZoom;
    q.viewZoom = f.zoom.zoom;
    q.maskStart = _range.start;
    q.maskSpan = _range.span();
    q.maskWidth = _width;
    q.viewFrom = from;
    q.viewTo = to;
    if (!canStretch(q)) return false;
    if (!_coloured && !colour(f.scale, look)) return false;

    const StretchDest d = stretchDest(f.rect.x, f.rect.w, _range.start, _range.span(), f.zoom.start, f.zoom.span());
    _placement = { d.x - f.rect.x, d.width, 0, true };
    canvas.pushClip(Shape::of(f.rect));
    _painter.drawPicture({ d.x, f.rect.y, d.width, f.rect.h }, true);
    canvas.pop();
    return true;
}

// Masks `width` pixels wide for `range` of the track, at the scale of the
// view at its zoom
bool WaveformPicture::build(const Frame &f, const WaveformLook &look, const ZoomRange &range, std::size_t width) {
    drop();
    _range = range;
    _viewZoom = f.zoom.zoom;
    _viewWidth = f.pixelWidth;
    _columns = analysis::aggregateColumns(*f.data, width, range.start, range.end(), f.detail);
    if (_columns.count != width) return false;
    _width = width;
    _height = f.pixelHeight;
    _family = familyOf(look.style);
    _mono = look.mono;
    if (_family == Family::Classic) {
        _built = buildClassic(f, look);     // the original styles mix mono themselves
    } else if (look.mono) {
        const analysis::Columns mixed = analysis::mixdown(_columns);
        _built = _family == Family::Simple ? buildSimple(mixed, look, f.scale) : buildLayered(mixed, look, f.scale);
    } else {
        _built = _family == Family::Simple ? buildSimple(_columns, look, f.scale) : buildLayered(_columns, look, f.scale);
    }
    return _built;
}

// Each channel mirrored in its lane on a dBFS axis, or in Split L up and R
// down around one centre line; peak envelope (fill and edge) around the
// short-term loudness body
bool WaveformPicture::buildLayered(const analysis::Columns &cols, const WaveformLook &look, double scale) {
    const layered::Shape shape = layered::shapeFor(cols);
    _bodyTint = layered::tintPositions(cols);
    const Lanes lanes = lanesFor(static_cast<double>(_height), scale, look.split ? 1 : shape.lanes, Family::Layered);
    _laneCount = lanes.count;
    const double dirs[2] = { 1.0, -1.0 };
    // Channel drawn in a lane's upper (0) and lower (1) half
    const auto channelOf = [&](int lane, int half) { return look.split ? std::min(half, shape.lanes - 1) : lane; };

    for (int m = 0; m < kLayeredMasks; ++m) {
        MaskSink *sink = _painter.beginMask(_width, _height, scale, true);
        if (!sink) return false;
        if (m == kPeakEdge) {
            for (int l = 0; l < lanes.count; ++l) {
                for (int half = 0; half < 2; ++half) {
                    strokeEdge(*sink, shape.peak[channelOf(l, half)], lanes.centre[l], lanes.amplitude, dirs[half]);
                }
            }
        } else {
            masks::fillInRuns(*sink, _width, [&](std::size_t c0, std::size_t c1) {
                for (int l = 0; l < lanes.count; ++l) {
                    for (int half = 0; half < 2; ++half) {
                        const int ch = channelOf(l, half);
                        const std::vector<float> &frac = m == kPeakFill ? shape.peak[ch] : shape.body[ch];
                        masks::addHalfShape(*sink, frac, c0, c1, lanes.centre[l], lanes.amplitude, dirs[half]);
                    }
                }
            });
        }
        if (!_painter.endMask(m)) return false;
    }
    return true;
}

// L and R in their own lanes, linear; sample min/max around an RMS core.
// Split: one lane, L's levels up and R's down.
bool WaveformPicture::buildSimple(const analysis::Columns &cols, const WaveformLook &look, double scale) {
    const simple::Shape shape = look.split ? simple::splitShapeFor(cols) : simple::shapeFor(cols, look.mono ? 1 : 2);
    const Lanes lanes = lanesFor(static_cast<double>(_height), scale, shape.lanes, Family::Simple);
    _laneCount = lanes.count;

    for (const int m : { static_cast<int>(kPeak), static_cast<int>(kCore) }) {
        MaskSink *sink = _painter.beginMask(_width, _height, scale, false);
        if (!sink) return false;
        masks::fillInRuns(*sink, _width, [&](std::size_t c0, std::size_t c1) {
            for (int l = 0; l < shape.lanes; ++l) {
                const simple::Lane &lane = shape.lane[l];
                masks::addBand(*sink, m == kPeak ? lane.top : lane.coreTop, m == kPeak ? lane.bottom : lane.coreBottom, c0, c1,
                               lanes.centre[l], lanes.amplitude);
            }
        });
        if (!_painter.endMask(m)) return false;
    }
    return true;
}

// As the original styles drew, a 1 pt stroke per bucket out to the larger of
// |min| and |max|, mirrored about each half's centre. Mono: Solid averages the
// channels' min and max as it used to; Heat map and Rainbow take the larger
// channel. Mono tracks use one lane. Split: one lane, up to L's peak and down
// to R's.
bool WaveformPicture::buildClassic(const Frame &f, const WaveformLook &look) {
    // Its bucket count is per view width
    const auto bucketCount = static_cast<std::size_t>(std::max<std::int64_t>(
        1, std::llround(static_cast<double>(kClassicBuckets) * static_cast<double>(_width) / static_cast<double>(_viewWidth))));
    const analysis::Columns buckets = analysis::aggregateColumns(*f.data, bucketCount, _range.start, _range.end(), f.detail);
    if (buckets.count != bucketCount) return false;
    const bool stereo = buckets.channels == 2 && !look.mono;
    const bool split = stereo && look.split;
    const bool averageMono = look.style == settings::StyleSolid;
    const Lanes lanes = lanesFor(static_cast<double>(_height), f.scale, stereo && !split ? 2 : 1, Family::Classic);
    _laneCount = lanes.count;
    _halves = split;

    const auto peakOf = [&](std::size_t i, int lane) {
        const analysis::Columns &c = buckets;
        if (stereo || c.channels == 1) {
            const int ch = stereo ? lane : 0;
            return std::max(-c.low[ch][i], c.high[ch][i]);
        }
        if (averageMono) {
            return std::max(-(c.low[0][i] + c.low[1][i]) * 0.5f, (c.high[0][i] + c.high[1][i]) * 0.5f);
        }
        return std::max(std::max(-c.low[0][i], -c.low[1][i]), std::max(c.high[0][i], c.high[1][i]));
    };

    MaskSink *sink = _painter.beginMask(_width, _height, f.scale, false);
    if (!sink) return false;
    const double width = static_cast<double>(_width), count = static_cast<double>(bucketCount);
    for (std::size_t i0 = 0; i0 < bucketCount; i0 += kClassicStrokeRun) {
        const std::size_t i1 = std::min(bucketCount, i0 + kClassicStrokeRun);
        for (int l = 0; l < lanes.count; ++l) {
            for (std::size_t i = i0; i < i1; ++i) {
                const double up = std::min(1.0f, peakOf(i, l)) * lanes.amplitude;
                const double down = split ? std::min(1.0f, peakOf(i, 1)) * lanes.amplitude : up;
                if (up <= 0.0 && down <= 0.0) continue;
                const double x = static_cast<double>(i) / count * width;
                sink->moveTo(x, lanes.centre[l] - down);
                sink->lineTo(x, lanes.centre[l] + up);
            }
        }
        sink->stroke();
    }
    if (!_painter.endMask(kPeak)) return false;

    // Heat map colours per pixel column, from the bucket under it; per half in Split
    for (std::vector<float> &peaks : _lanePeak) peaks.clear();
    for (int l = 0; l < (split ? 2 : lanes.count); ++l) {
        _lanePeak[l].resize(_width);
        for (std::size_t c = 0; c < _width; ++c) {
            const std::size_t i = std::min(bucketCount - 1, static_cast<std::size_t>((static_cast<double>(c) + 0.5) / width * count));
            _lanePeak[l][c] = std::min(1.0f, peakOf(i, l));
        }
    }
    return true;
}

bool WaveformPicture::colour(double scale, const WaveformLook &look) {
    _coloured = _painter.makePicture(_width, _height, layers(scale, look));
    return _coloured;
}

// What each style paints through which mask
std::vector<PictureLayer> WaveformPicture::layers(double scale, const WaveformLook &look) const {
    using namespace settings;
    const theme::Tokens &t = look.tokens;
    const double width = static_cast<double>(_width), height = static_cast<double>(_height);
    const Rect full{ 0, 0, width, height };
    const Lanes lanes = lanesFor(height, scale, _laneCount, _family);
    std::vector<PictureLayer> out;

    const auto flat = [&](int mask, const theme::RGB &c, double alpha) { out.push_back({ mask, { { full, p3(c, alpha) } } }); };
    // A vertical gradient mirrored around each lane's centre
    const auto mirrored = [&](int mask, const theme::RGB &edge, const theme::RGB &mid, const theme::RGB &centre) {
        PictureLayer layer{ mask, {} };
        for (int l = 0; l < lanes.count; ++l) {
            Gradient g;
            g.from = { 0, lanes.bottom[l] };
            g.to = { 0, lanes.bottom[l] + lanes.height };
            g.stops = { { 0.0, p3(edge) }, { 0.25, p3(mid) }, { 0.5, p3(centre) },
                        { 0.75, p3(mid) }, { 1.0, p3(edge) } };
            layer.parts.push_back({ { 0, lanes.bottom[l], width, lanes.height }, std::move(g) });
        }
        out.push_back(std::move(layer));
    };
    // The Simple styles fade towards the background they draw on. Their
    // bright end (hot) is near white, so on a light background the dark end
    // (deep) stands out instead.
    const theme::RGB &base = t.background;
    const bool onDark = theme::isDark(base);
    const theme::RGB &strong = onDark ? t.hot : t.deep;
    const theme::RGB &faint = onDark ? t.deep : t.hot;

    switch (look.style) {
        case StyleTwoTone:
            flat(kPeak, theme::mix(t.accent, base, kTwoTonePeakMix), 1.0);
            flat(kCore, t.accent, 1.0);
            break;
        case StyleGlow:
            mirrored(kPeak, theme::mix(t.accent, base, kGlowPeakMix[0]), theme::mix(t.accent, base, kGlowPeakMix[1]),
                     theme::mix(t.accent, base, kGlowPeakMix[2]));
            mirrored(kCore, t.accent, t.accent, strong);
            break;
        case StyleHeat:
            mirrored(kPeak, strong, t.accent, faint);
            break;
        case StyleSolid: {
            if (look.gradientBands <= 0) {
                flat(kPeak, t.accent, 1.0);
                break;
            }
            // Per lane, mirrored stepped bands of the accent from the centre
            // line out to full amplitude (bandAlpha)
            const int bands = look.gradientBands;
            Gradient g;
            const auto stop = [&](double at, double alpha) { g.stops.emplace_back(at, p3(t.accent, alpha)); };
            for (int k = bands - 1; k >= 0; --k) {      // bottom edge up to the centre
                const double alpha = bandAlpha(k, bands);
                stop(0.5 - static_cast<double>(k + 1) / bands * 0.5, alpha);
                stop(0.5 - static_cast<double>(k) / bands * 0.5, alpha);
            }
            for (int k = 0; k < bands; ++k) {           // centre up to the top edge
                const double alpha = bandAlpha(k, bands);
                stop(0.5 + static_cast<double>(k) / bands * 0.5, alpha);
                stop(0.5 + static_cast<double>(k + 1) / bands * 0.5, alpha);
            }
            g.extendStart = g.extendEnd = true;
            PictureLayer layer{ kPeak, {} };
            for (int l = 0; l < lanes.count; ++l) {
                g.from = { 0, lanes.centre[l] - lanes.amplitude };
                g.to = { 0, lanes.centre[l] + lanes.amplitude };
                layer.parts.push_back({ { 0, lanes.bottom[l], width, lanes.height }, g });
            }
            out.push_back(std::move(layer));
            break;
        }
        case StyleHeatMap:
        case StyleRainbow: {
            // Per lane, Heat map by the column's peak, Rainbow by position.
            // Split: L's colours above the centre line, R's below.
            const double mid = std::round(lanes.centre[0]);
            PictureLayer layer{ kPeak, {} };
            for (int l = 0; l < (_halves ? 2 : lanes.count); ++l) {
                if (_lanePeak[l].size() != _width) continue;
                const Rect band = !_halves ? Rect{ 0, lanes.bottom[l], width, lanes.height }
                                : l == 0 ? Rect{ 0, mid, width, height - mid } : Rect{ 0, 0, width, mid };
                layer.parts.push_back({ band, strip(_width, [&](std::size_t c) {
                    return rgb(look.style == StyleHeatMap
                        ? heatMapColor(_lanePeak[l][c])
                        : rainbowColor(static_cast<float>(_range.positionAt((static_cast<double>(c) + 0.5) / width))));
                }) });
            }
            out.push_back(std::move(layer));
            break;
        }
        default:
            flat(kPeakFill, t.accent, kPeakFillAlpha);
            flat(kPeakEdge, t.accent, kPeakEdgeAlpha);
            // The body, tinted by each passage's spectral balance
            out.push_back({ kBody, { { full, strip(_width, [&](std::size_t c) {
                return theme::tintColor(t.accent, _bodyTint[c], look.tintStrength);
            }) } } });
            break;
    }
    return out;
}

JL_COMPONENT_END
