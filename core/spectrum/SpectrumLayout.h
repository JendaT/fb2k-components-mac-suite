//
//  SpectrumLayout.h
//
//  What goes where in the panel: the plot between its scales, grid lines and
//  their labels, bars. Numbers in points, y upwards; nothing here draws.
//

#pragma once

#include <string>
#include "common/Drawing.h"
#include "spectrum/CurvePath.h"
#include "spectrum/SpectrumSettings.h"

JL_COMPONENT_BEGIN(spectrum)

// Scale labels: monospaced, large enough to read at a glance next to a busy
// spectrum, the decades heavier. Those of bars are a size smaller, in the
// system's own font.
inline const Font kLabelFont{.role = FontRole::Monospaced, .size = 11, .weight = 400};
inline const Font kDecadeLabelFont{.role = FontRole::Monospaced, .size = 11, .weight = 600};
inline const Font kBarLabelFont{.role = FontRole::Body, .size = 10, .weight = 400};

// --- Frequency axis ---

// The stretch of frequencies drawn. Maps as the analyzer's bands do, so grid
// lines line up with the levels.
struct FrequencyAxis {
    int scale = kDefaultFreqScale;                // FreqScale
    double minHz = kDefaultMinHz, maxHz = kDefaultMaxHz;

    double fractionOf(double hz) const;           // 0..1 along the axis
    double hzAt(double fraction) const;
};

// The analyzer stops at half the sample rate, and so does the axis. Bars of
// the filter bank are bands, which keep their place above it and read zero.
// A rate of 0 is one not known yet: 44.1 kHz.
FrequencyAxis frequencyAxis(const DisplaySettings& display, double sampleRate);

// Frequencies with a grid line on an axis this long, ascending. Log scales use
// 1..9 x 10^e, adding 1.5x (and 1.25x/1.75x) where that decade's 1x..2x span
// is wide enough, so the top octave isn't left empty. The linear scale uses a
// round step about 50 points apart.
std::vector<double> frequencyTicks(const FrequencyAxis& axis, double length);
bool isDecade(double hz);                         // 100, 1k, 10k
std::string tickText(double hz);                  // "100", "1.5k"

struct AxisLabel {
    std::string text;
    Size size;
    double start = 0;                             // along the axis
    bool decade = false;                          // drawn in the decade font
};
// Centred on their lines but kept inside the axis, so the ends of the range
// stay labelled. On log scales decades go first, then 2x and 5x, then 3x, 4x,
// 6x and 8x; one that would come too close to one already placed is left out,
// so narrow panels keep only the first of these.
std::vector<AxisLabel> frequencyLabels(const FrequencyAxis& axis, const std::vector<double>& ticks, double length, bool upright,
                                       TextMeasurer& measurer);

// --- Level scale ---

// Top line first. Numbers only, as on studio analyzers; the topmost line names
// the unit.
struct DbGuide { int db = 0; std::string text; };
std::vector<DbGuide> dbGuides(int topDb, int rangeDb);
double levelOf(const DbGuide& guide, int topDb, int rangeDb);   // 0..1

inline constexpr double kDbLabelGap = 6.0;        // plot edge to level label
// Beside a plot that lies: at least 42 points, or as wide as its widest label
// needs.
double dbColumnWidth(int topDb, int rangeDb, TextMeasurer& measurer);

// --- The plot in the panel ---

// Nothing goes around it: in a foobar2000 layout the panel sits flush against
// its neighbours, so the plot and its labels run edge to edge.

// The length of the frequency axis, and which scales there is room for. Only
// the level labels shorten it, the frequency labels run across the other axis,
// so it is known before bar labels are laid out.
struct AxisRoom { double length = 0; bool db = false, frequency = false; };
AxisRoom axisRoom(const ViewSettings& settings, Size panel, TextMeasurer& measurer);

// As many bars as fit at 2 points each, or curve points at 1.
int autoBarCount(const ViewSettings& settings, Size panel, TextMeasurer& measurer);

// --- Bars ---

// Edges on device pixels. With narrow bars a fractional gap would be smeared
// into two faint pixels or vanish, depending on where it falls, and neighbours
// would look fused in a repeating pattern. Any gap is at least one pixel wide.
struct BarSpan { double offset = 0, thickness = 0; };
std::vector<BarSpan> barSpans(std::size_t count, double length, int gapPercent, double scale);
Rect barRect(const Plot& plot, const BarSpan& span, double level);
Rect peakRect(const Plot& plot, const BarSpan& span, double level);

// Each bar's label, with the sizes that decide how many are shown.
struct BarLabels {
    struct Label { std::string text; Size size; };
    std::vector<Label> labels;
    double widest = 0, highest = 0;               // whole points
};
// The analyzer's band centres: geometric mean of the band's edges on a log
// scale, arithmetic on a linear one. Bars of the filter bank carry their
// band's own label (IEC nominal: 31.5, 63, 125).
BarLabels barLabels(const DisplaySettings& display, const FrequencyAxis& axis, std::size_t count, TextMeasurer& measurer);

// One lane when every bar fits a label, otherwise two staggered ones (as on
// RME DigiCheck) and, if still too dense, a label for every so many bars.
struct BarLabelLanes {
    int lanes = 1;
    std::size_t stride = 1;
    double size = 0;                              // of one lane, across the axis
};
BarLabelLanes barLabelLanes(const BarLabels& labels, double length, double across, bool upright);
struct PlacedLabel { std::size_t bar = 0; double start = 0; int lane = 0; };
std::vector<PlacedLabel> placeBarLabels(const BarLabels& labels, const BarLabelLanes& lanes, double length, bool upright);

JL_COMPONENT_END
