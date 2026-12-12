//
//  AppearanceOverrides.h
//  foo_simplaylist_mac
//
//  The colours and font sizes the user set on the Appearance page, as one value in the panel settings
//  (SimPlaylistSettings::appearance). No SDK and no AppKit here: the view's side is UI/SimPlaylistAppearance.h.
//
//  A colour role not set reads as the system colour it had before, so an install that never opens the page looks
//  and draws as it did. A colour is stored 0xAARRGGBB in Display P3 (shared/ThemeColor.h), as the Vectorscope's are,
//  once for light and once for dark appearance; 0 means "not set". A font size is in points, 0 meaning automatic: the
//  size the Display Size and Column Header Size settings give.
//
//  Fixed-width members only, and sizeof a multiple of 8, so SimPlaylistSettings.h's size check can add it to its own
//  number whatever the platform.
//

#pragma once

#include <algorithm>
#include <cstdint>

namespace simplaylist {

// What a colour is for. The order is the storage order of AppearanceOverrides::light and dark.
enum class ColorRole : int {
    Background = 0,      // The list's background
    Text,                // Track text
    DimmedText,          // Secondary text: dimmed (parentheses), durations, disc headers, artist lines
    SelectionBackground, // A selected row
    SelectedText,        // Text on a selected row
    NowPlayingRow,       // The playing row's fill (its alpha is the fill's)
    AlbumHeaderText,     // The album header's title
    ColumnHeaderBackground,
    ColumnHeaderText,
    Count
};
constexpr int kColorRoleCount = (int)ColorRole::Count;

// What a font size is for.
enum class FontRole : int {
    TrackText = 0,   // The track's own text: List's first column, Rows' title line (its artist line a point smaller)
    AlbumHeader,     // The album header's title (List, Rows); its duration and badge follow it
    SubgroupHeader,  // A subgroup (disc) header row
    ColumnHeader,    // The column header bar, and a bound panel's band
    Details,         // List's other columns, and the right side of Rows' tracks (the length). Appended: stored sizes keep their roles
    Count
};
constexpr int kFontRoleCount = (int)FontRole::Count;

// Which colour pair draws: the one for the system's appearance, or always the light or the dark one.
enum ColorMode : int32_t { kColorModeSystem = 0, kColorModeLight = 1, kColorModeDark = 2 };

constexpr int kFontSizeAutomatic = 0;
constexpr int kMinFontSize = 8;
constexpr int kMaxFontSize = 24;
// The column header bar is a fixed 22 to 34 points tall, so its text can't follow the others up.
constexpr int kMaxColumnHeaderFontSize = 16;

constexpr int kMaxFontSizeFor(FontRole role) {
    return role == FontRole::ColumnHeader ? kMaxColumnHeaderFontSize : kMaxFontSize;
}

// 0 stays 0 (automatic); anything else is held inside what the page offers, since the stored value is editable.
constexpr int32_t clampedFontSize(FontRole role, int64_t value) {
    if (value <= 0) return kFontSizeAutomatic;
    const int64_t hi = kMaxFontSizeFor(role);
    return (int32_t)(value < kMinFontSize ? kMinFontSize : (value > hi ? hi : value));
}

constexpr int32_t clampedColorMode(int64_t value) {
    return (value == kColorModeLight || value == kColorModeDark) ? (int32_t)value : (int32_t)kColorModeSystem;
}

// A colour with no alpha at all can't be drawn and 0 is "not set", so a stored 0 stays unset and anything else is
// kept; the page stores alpha 0 as unset too.
constexpr bool colorIsSet(uint32_t argb) { return (argb >> 24) != 0; }

struct AppearanceOverrides {
    uint32_t light[kColorRoleCount] = {};
    uint32_t dark[kColorRoleCount] = {};
    int32_t fontSize[kFontRoleCount] = {};
    int32_t colorMode = kColorModeSystem;

    uint32_t color(ColorRole role, bool darkPair) const {
        return (darkPair ? dark : light)[(int)role];
    }
    int32_t font(FontRole role) const { return fontSize[(int)role]; }

    // Whether anything is set: the defaults draw exactly as before.
    bool any() const {
        for (int i = 0; i < kColorRoleCount; i++) {
            if (colorIsSet(light[i]) || colorIsSet(dark[i])) return true;
        }
        for (int i = 0; i < kFontRoleCount; i++) {
            if (fontSize[i] != kFontSizeAutomatic) return true;
        }
        return colorMode != kColorModeSystem;
    }

    bool operator==(const AppearanceOverrides &other) const {
        return std::equal(light, light + kColorRoleCount, other.light) &&
               std::equal(dark, dark + kColorRoleCount, other.dark) &&
               std::equal(fontSize, fontSize + kFontRoleCount, other.fontSize) && colorMode == other.colorMode;
    }
    bool operator!=(const AppearanceOverrides &other) const { return !(*this == other); }
};
static_assert(sizeof(AppearanceOverrides) % 8 == 0, "SimPlaylistSettings.h's size check counts on a multiple of 8");
static_assert(sizeof(AppearanceOverrides) == (2 * kColorRoleCount + kFontRoleCount + 1) * 4, "no padding expected");

// The row height a font size needs: the display size's own height, or this when the font is larger than the size's
// text. The default 13 pt in 22 pt rows leaves 9, which the same rule keeps for any size. A font in 0 (automatic)
// asks for nothing. A track row holds both the track text and the details, so the larger of the two sets it.
constexpr double rowHeightForFont(double baseRowHeight, int32_t trackFontSize) {
    if (trackFontSize <= 0) return baseRowHeight;
    const double wanted = trackFontSize + 9.0;
    return wanted > baseRowHeight ? wanted : baseRowHeight;
}

}  // namespace simplaylist
