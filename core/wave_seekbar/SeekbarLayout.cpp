#include "wave_seekbar/SeekbarLayout.h"

#include "wave_seekbar/SeekbarSettings.h"
#include "wave_seekbar/WaveformData.h"
#include "wave_seekbar/WaveformGeometry.h"

#include <algorithm>
#include <cmath>

JL_COMPONENT_BEGIN(wave_seekbar)

Family familyOf(int style) {
    using namespace settings;
    switch (style) {
        case StyleTwoTone: case StyleGlow: case StyleHeat: return Family::Simple;
        case StyleHeatMap: case StyleRainbow: case StyleSolid: return Family::Classic;
        default: return Family::Layered;
    }
}

Lanes lanesFor(double height, double unit, int count, Family family) {
    Lanes l;
    l.count = count == 1 ? 1 : 2;
    const double gap = family == Family::Classic ? 0.0 : 2.0;
    const double inset = family == Family::Layered ? 2.0 : family == Family::Classic ? kWaveformPadding : 1.0;
    l.height = l.count == 1 ? height : std::max(0.0, (height - gap * unit) / 2.0);
    l.bottom[0] = height - l.height;
    l.bottom[1] = 0.0;
    for (int i = 0; i < l.count; ++i) l.centre[i] = l.bottom[i] + l.height / 2.0;
    l.amplitude = std::max(0.0, l.height / 2.0 - inset * unit);
    return l;
}

int laneCount(int style, bool mono, bool split, const WaveformData *data) {
    if (mono || split) return 1;
    if (familyOf(style) == Family::Simple) return 2;
    return data && data->channelCount == 2 ? 2 : 1;
}

namespace layout {

double rulerHeight(const Rect &bounds, const Scales &scales) {
    const double height = kRulerHeight * scales.textScale;
    return resolve(scales.host.ruler, scales.ruler) && bounds.h >= height + kMinWaveformHeight ? height : 0.0;
}

Rect waveformRect(const Rect &bounds, const Scales &scales) {
    Rect r = bounds;
    const double ruler = rulerHeight(bounds, scales);
    r.y += ruler;
    r.h -= ruler;
    const double gutter = kGutterWidth * scales.textScale;
    if (!scales.design && resolve(scales.host.gutter, scales.gutter) && r.w >= gutter + kMinWaveformWidth) r.w -= gutter;
    if (resolve(scales.host.margins, true) && r.h >= kMinWaveformHeight + 2 * kWaveformMargin) r = r.inset(0, kWaveformMargin);
    return r;
}

Rect designRect(const Rect &bounds, const Rect &wave, double ruler) {
    return { wave.x, ruler, wave.w, std::max(0.0, bounds.h - ruler) };
}

Rect cursorRect(const Rect &bounds, const Rect &wave) {
    const double top = std::min(bounds.bottom(), wave.bottom() + kWaveformMargin);
    const double bottom = std::max(bounds.y, wave.y - kWaveformMargin);
    return { wave.x, bottom, wave.w, top - bottom };
}

}  // namespace layout

void TextSizes::setSize(double points) {
    if (points == _points) return;
    _points = points;
    for (auto &known : _known) known.clear();
}

Size TextSizes::of(std::string_view text, const Font &font) {
    auto &known = _known[font.weight == 400 ? 0 : font.weight == 600 ? 1 : 2];
    if (const auto it = known.find(text); it != known.end()) return it->second;
    if (known.size() >= kMostKept) known.clear();
    const TextMetrics m = _measurer->measure(text, font);
    return known.emplace(std::string(text), Size{ m.width, m.height }).first->second;
}

Bar barFor(const Rect &wave, bool mixer, int beatSize, std::optional<Size> cog, TextSizes &sizes) {
    using namespace layout;
    const double scale = sizes.scale();
    const double height = std::ceil(sizes.of("I").h + 2 * kBadgePadY * scale);
    const double bottom = wave.y + kBadgeInset;

    // 0: the whole mixer; 1: without the jumps of 32; 2: the cog alone
    const auto layOut = [&](int stage) {
        Bar bar;
        std::vector<BarSegment> &segments = bar.segments;
        const auto add = [&](BarControl control, std::string title, bool groupStart = false) {
            segments.push_back({ control, std::move(title), groupStart, {} });
        };
        if (stage < 2) {
            if (stage == 0) add(BarControl::Back32, "‹32");
            add(BarControl::Back16, "‹16");
            add(BarControl::BackSize, "‹");
            add(BarControl::SizeMenu, std::to_string(beatSize) + "▾");
            add(BarControl::ForwardSize, "›");
            add(BarControl::Forward16, "16›");
            if (stage == 0) add(BarControl::Forward32, "32›");
            add(BarControl::Snap, "Snap", true);
            add(BarControl::Loop, "Loop");
        }
        add(BarControl::Cog, cog ? "" : "Controls", stage < 2);
        double total = 0.0;
        for (BarSegment &s : segments) {
            const double content = s.title.empty() ? cog->w : sizes.of(s.title).w;
            s.rect.w = std::ceil(content + 2 * kBarSegmentPadX * scale);
            s.rect.h = height;
            total += s.rect.w + (s.groupStart ? kBarGroupGap * scale : 0.0);
        }
        double x = std::round(wave.right() - kBadgeInset - total);
        bar.box = { x, bottom, total, height };
        for (BarSegment &s : segments) {
            if (s.groupStart) x += kBarGroupGap * scale;
            s.rect.x = x;
            s.rect.y = bottom;
            x += s.rect.w;
        }
        return bar;
    };

    int stage = mixer ? 0 : 2;
    Bar bar = layOut(stage);
    while (bar.box.x < wave.x + kBadgeInset && stage < 2) bar = layOut(++stage);
    if (bar.box.x < wave.x + kBadgeInset || bar.box.bottom() > wave.bottom()) return {};
    return bar;
}

std::optional<Rect> zoomButtonRect(const Rect &wave, double right, TextSizes &sizes) {
    using namespace layout;
    const Size size = sizes.of(kZoomButtonTitle);
    const double w = std::ceil(size.w + 2 * kBadgePadX * sizes.scale());
    const double h = std::ceil(size.h + 2 * kBadgePadY * sizes.scale());
    const Rect box{ std::round(right - kBadgeInset - w), wave.y + kBadgeInset, w, h };
    return box.x < wave.x ? std::nullopt : std::optional(box);
}

JL_COMPONENT_END
