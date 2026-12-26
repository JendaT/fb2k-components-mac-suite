//
//  SeekbarLayout.h
//  foo_wave_seekbar_mac
//
//  Where the seekbar's parts go: the waveform between the ruler, the level
//  gutter and the margins, its lanes, the bar at the bottom right with its
//  segments, and the badges left of it. In points, y up from the bottom left.
//
//  Text-dependent sizes are for 10 pt text and scale with the configured
//  size: `textScale` is that size / 10.
//

#pragma once

#include "common/Drawing.h"
#include "wave_seekbar/SlotPresentation.h"

#include <map>
#include <memory>
#include <optional>
#include <string>
#include <string_view>
#include <vector>

JL_COMPONENT_BEGIN(wave_seekbar)

struct WaveformData;

// Styles that share geometry share masks
enum class Family { Layered, Simple, Classic };
Family familyOf(int style);
// Simple and Classic draw L and R in lanes, on a linear scale
inline bool usesLanes(int style) { return familyOf(style) != Family::Layered; }

// Lanes in a rect `height` high, `unit` per point: [0] = L on top, [1] = R
// below; one lane fills the rect. Layered: a gap between them, peaks 2 pt
// from the edges. Simple: a gap, peaks almost to the edge. Classic: no gap,
// 4 pt padding.
struct Lanes {
    int count = 1;
    double bottom[2] = {}, centre[2] = {};
    double height = 0.0, amplitude = 0.0;
};
Lanes lanesFor(double height, double unit, int count, Family family);
// Lanes the waveform is drawn in: two in Stereo, except that Layered and
// Classic give a mono track one; one in Mono and Split
int laneCount(int style, bool mono, bool split, const WaveformData *data);

namespace layout {

inline constexpr double kRulerHeight = 22.0;
inline constexpr double kGutterWidth = 48.0;
inline constexpr double kWaveformMargin = 8.0;      // above and below the waveform
// Each scale gives way when the view is too small to keep a usable waveform
inline constexpr double kMinWaveformHeight = 40.0;
inline constexpr double kMinWaveformWidth = 200.0;
inline constexpr double kBadgeInset = 6.0;
inline constexpr double kBadgePadX = 6.0;
inline constexpr double kBadgePadY = 3.0;
inline constexpr double kBarSegmentPadX = 5.0;
inline constexpr double kBarGroupGap = 7.0;         // with a hairline in it
inline constexpr double kBarIconSize = 11.0;

// The settings and the host's say in them
struct Scales {
    double textScale = 1.0;
    bool ruler = false, gutter = false;
    SlotPresentation host;
    bool design = false;        // no gutter, whatever the host says: no design has a dB axis
};

// Of the time ruler, 0 when it's off or doesn't fit
double rulerHeight(const Rect &bounds, const Scales &scales);
// The waveform's part of the view, after the scales that are on and fit; not
// yet on whole pixels
Rect waveformRect(const Rect &bounds, const Scales &scales);
// A GPU design's: the waveform's from side to side, from the ruler to the top
Rect designRect(const Rect &bounds, const Rect &wave, double ruler);
// The waveform's rect grown back over its top and bottom margins: the cursor
// and the marks run through them too
Rect cursorRect(const Rect &bounds, const Rect &wave);

}  // namespace layout

// The text of one size, measured once
class TextSizes {
public:
    explicit TextSizes(std::shared_ptr<TextMeasurer> measurer) : _measurer(std::move(measurer)) {}
    void setSize(double points);
    double scale() const { return _points / 10.0; }
    Font regular() const { return { FontRole::Monospaced, _points, 400 }; }
    Font semibold() const { return { FontRole::Monospaced, _points, 600 }; }
    Font bold() const { return { FontRole::Monospaced, _points, 700 }; }
    Size of(std::string_view text, const Font &font);
    Size of(std::string_view text) { return of(text, regular()); }

private:
    static constexpr std::size_t kMostKept = 256;       // times and values come and go

    const std::shared_ptr<TextMeasurer> _measurer;
    double _points = 10.0;
    std::map<std::string, Size, std::less<>> _known[3];     // by weight
};

// The bottom bar, left to right: with the mixer, the jumps with the size
// menu among them, Snap and the loop (of that size); always the cog with
// the controls' and the zoom's modes
enum class BarControl {
    None, Back32, Back16, BackSize, SizeMenu, ForwardSize, Forward16, Forward32, Snap, Loop, Cog,
};

struct BarSegment {
    BarControl control = BarControl::None;
    std::string title;          // empty: the cog's icon
    bool groupStart = false;    // a gap and a hairline before it
    Rect rect;
};

struct Bar {
    std::vector<BarSegment> segments;       // none: no room
    Rect box;                               // around them
    bool contains(Point p) const { return !segments.empty() && box.contains(p); }
};

// The bar in `wave`: the cog, with the mixer's jumps, Snap and loop to its
// left (without the jumps of 32 when they don't fit, the cog alone when that
// still doesn't). `mixer`: they can be used. `cog`: its icon's size, or none.
Bar barFor(const Rect &wave, bool mixer, int beatSize, std::optional<Size> cog, TextSizes &sizes);
// Where the bottom row's badges end on the right: the bar, or the waveform's edge
inline double badgeRowRight(const Rect &wave, const Bar &bar) { return bar.segments.empty() ? wave.right() : bar.box.x; }
// Reset zoom, left of `right`; none when the waveform is too narrow
inline constexpr const char *kZoomButtonTitle = "Reset zoom";
std::optional<Rect> zoomButtonRect(const Rect &wave, double right, TextSizes &sizes);

JL_COMPONENT_END
