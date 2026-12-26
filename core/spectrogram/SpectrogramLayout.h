//
//  SpectrogramLayout.h
//
//  The places around the plot, the frequencies and levels that get a label,
//  and their texts. In points, y up: frequency grows upward or rightward.
//

#pragma once

#include "common/Drawing.h"
#include "spectrogram/SpectrogramSettings.h"
#include <string>
#include <vector>

JL_COMPONENT_BEGIN(spectrogram)

// Right of the plot: a gap, the frequency labels, then the dB color scale
// (bar, then its labels). Label widths follow the font size.
inline constexpr double kAxisGap = 6.0;      // plot edge to frequency labels
inline constexpr double kLegendGap = 8.0;    // frequency labels to the color bar
inline constexpr double kBarWidth = 7.0;
inline constexpr double kBarLabelGap = 5.0;  // color bar to its labels
inline constexpr double kEdgeGap = 4.0;      // labels to the panel's right edge
inline constexpr double kAxisRowPad = 3.0;   // above and below the frequency labels (horizontal)

// The labels' font: monospaced. Weights: 400 frequencies and levels, 500 the readout, 600 decades.
inline Font labelFont(double size, int weight) { return {.role = FontRole::Monospaced, .size = size, .weight = weight}; }

struct DbLabel { int db = 0; std::string text; };

struct PanelLayout {
    Rect   plot;
    bool   axis = false;            // there is room for the frequency labels, and they are wanted
    bool   legend = false;          // the same of the dB scale
    double axisWidth = 0.0;         // gap plus frequency labels (vertical: right of the plot)
    double axisHeight = 0.0;        // gap plus frequency labels (horizontal: below the plot)
    double legendWidth = 0.0;       // color bar plus its labels
    Size   axisLabel;               // of the widest frequency label
    double dbLabelHeight = 0.0;
    std::vector<DbLabel> dbLabels;  // top first
};
PanelLayout layoutPanel(const config::Display& settings, Size bounds, TextMeasurer& text);

// Frequencies to label on an axis of `length` points, chosen so labels stay at
// least `gap` points apart. Round numbers win: decades first, then 2 and 5,
// then the rest.
std::vector<double> labelFrequencies(const config::Display& settings, double length, double gap);
bool isDecade(double hz);

// Compact 3-significant-digit frequency in the style of hardware analyzers:
// 21.5, 147, 1k14, 12k5, 20k.
std::string compactHz(double hz);
// Exact readout; finer than the axis labels.
std::string readoutHz(double hz);
// Nearest equal-tempered note (A4 = 440 Hz), e.g. "C#3"; empty below C-1.
std::string noteName(double hz);

JL_COMPONENT_END
