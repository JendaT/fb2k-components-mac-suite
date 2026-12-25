#pragma once
#include "common/Colour.h"

// The track's rows of text, which a click takes to its playlist. Two of them, one right under the other and centred in
// the height, or in the stacked layout the upper one alone. Text that doesn't fit is cut at its end; a single row then
// has all of it as its tooltip. Points.
JL_COMPONENT_BEGIN(playback_controls)
namespace track_info {

constexpr double kInset = 4;                                   // two rows: on both sides
constexpr double kSingleInset = 2;                             // one row: on the left only
constexpr double kMinWidth = 100;                              // two rows only
inline Font topFont(bool single) { return {FontRole::Body, 13, single ? 600 : 500}; }
inline Font bottomFont() { return {FontRole::Body, 10, 400}; }

// Under the mouse the upper row has the accent colour, on a rounded background: a grey for two rows, the text colour
// for one. The alpha takes the place of the colour's own.
constexpr double kHoverRadius = 4;
constexpr double kHoverGrey = 0.5;
constexpr double hoverAlpha(bool single) { return single ? 0.06 : 0.1; }
constexpr double kPressedAlpha = 0.7;                          // of the whole, while the button is down

}
JL_COMPONENT_END
