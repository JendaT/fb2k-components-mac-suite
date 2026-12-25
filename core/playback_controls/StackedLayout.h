#pragma once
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

}
JL_COMPONENT_END
