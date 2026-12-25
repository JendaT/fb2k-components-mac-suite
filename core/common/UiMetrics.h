#pragma once
#include "common/Base.h"

// Sizes and strengths the list components share, so SimPlaylist, Queue Manager and the others look alike. In points on
// the Mac, in units of 1/96 inch on Windows. All of it is inline: shared/UIStyles.h brings it to components that have no
// core library to link, and adds the system's colours and fonts.
JL_COMPONENT_BEGIN(ui)

// Stored by number in the components' settings.
enum class SizeVariant : int { Compact = 0, Normal = 1, Large = 2 };
enum class AccentMode : int { None = 0, Tinted = 1 };              // the column header's tint

namespace detail {
// A number that isn't a variant, from a damaged setting, reads as Normal.
constexpr double bySize(SizeVariant size, double compact, double normal, double large) {
    return size == SizeVariant::Compact ? compact : size == SizeVariant::Large ? large : normal;
}
}

constexpr double rowHeight(SizeVariant size) { return detail::bySize(size, 19, 22, 26); }
constexpr double rowFontSize(SizeVariant size) { return detail::bySize(size, 12, 13, 14); }
constexpr double headerHeight(SizeVariant size) { return detail::bySize(size, 22, 28, 34); }
constexpr double headerFontSize(SizeVariant size) { return detail::bySize(size, 11, 12, 13); }

inline constexpr double kHeaderTextPadding = 6;
inline constexpr double kCellTextPadding = 4;
inline constexpr double kResizeHandleWidth = 6;
inline constexpr double kStatusBarFontSize = 11;

// How much of one colour goes into another, or shows over it
inline constexpr double kAlternateRowTint = 0.03;                  // text colour in the background
inline constexpr double kHeaderAccentTint = 0.2;                   // accent colour in the background
inline constexpr double kGlassHeaderAccentAlpha = 0.15;            // accent colour over glass
inline constexpr double kGlassHeaderOpaqueAlpha = 0.8;             // the header over glass with transparency reduced
inline constexpr double kNowPlayingAlpha = 0.15;                   // yellow over the row
constexpr double headerHighlightAlpha(bool dark) { return dark ? 0.08 : 0.5; }   // white line at the header's top

JL_COMPONENT_END
