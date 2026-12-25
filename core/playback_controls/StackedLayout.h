#pragma once
#include "common/Colour.h"
#include "common/Geometry.h"
#include "common/Host.h"

JL_COMPONENT_BEGIN(playback_controls)

// Classic: a row of buttons that the user can arrange. Stacked: two fixed rows for JL Shell's bar and top band. Edit
// mode, the button order, the display mode and the context menu don't exist there, and nothing of it is saved.
enum class Layout { Classic, Stacked };
inline Layout layoutFor(HostSlot slot) {
    return slot == HostSlot::Bar || slot == HostSlot::Top ? Layout::Stacked : Layout::Classic;
}

// The stacked layout's measurements, in points.
//
//   row 1   track name                                         16
//           gap                                                 4
//   row 2   Previous Stop (Play) Next  12  time ...  >=12  volume  32
namespace stacked {

constexpr double kTitleHeight = 16;
constexpr double kRowGap = 4;
constexpr double kControlsRowHeight = 32;
constexpr double kGroupHeight = kTitleHeight + kRowGap + kControlsRowHeight;   // 52

constexpr double kButtonSize = 28;                             // Previous, Stop, Next
constexpr double kPlayButtonSize = 32;
constexpr double kButtonGap = 6;
constexpr double kButtonsWidth = 3 * kButtonSize + kPlayButtonSize + 3 * kButtonGap;   // 134
constexpr double kTimeGap = 12;                                // Next to the time
constexpr double kVolumeGap = 12;                              // the time to the volume, at least
constexpr double kVolumeWidth = 80;
constexpr double kVolumeHeight = 24;

// Everything in row 2 except the time, which gets the rest of the width.
constexpr double kFixedWidth = kButtonsWidth + kTimeGap + kVolumeGap + kVolumeWidth;   // 238

struct ButtonLook { const char* label; double iconSize; };     // the label is read out; the icon is of medium weight
constexpr ButtonLook kPrevious{"Previous", 14}, kStop{"Stop", 12}, kNext{"Next", 14};
inline Font timeFont() { return {.role = FontRole::Body, .size = 11, .weight = 400, .fixedDigits = true}; }

struct Frames { Rect title, previous, stop, play, next, time, volume; };
// Where the items go in a view of that size, y up, their edges on whole pixels. The rows are centred in the height, also
// in one that is too low for them. In a view narrower than kFixedWidth the left end is cut off. `time` is the size of
// the time's text; it gets less width if there is less.
Frames frames(Size view, Size time, double scale);

}
JL_COMPONENT_END
