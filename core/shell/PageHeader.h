//
//  PageHeader.h
//  foo_jl_shell
//
//  The strip over a column's pages: the pages' labels, what the strip shows,
//  and its layout numbers. Rooms are what other things keep free at its
//  ends: the window buttons or a notch leading, a notch trailing.
//

#pragma once

#include "common/Base.h"

#include <algorithm>
#include <optional>

JL_COMPONENT_BEGIN(shell)

/// The label of each page: its title from `titles` unless empty or missing,
/// else a short built-in label, else what `displayName` answers for the
/// element, else the layout name.
std::vector<std::string> pageTitles(const std::vector<std::string>& elements, const std::vector<std::string>& titles,
                                    const std::function<std::string(const std::string&)>& displayName);

/// In place of the pages when there are none.
inline constexpr std::string_view kNoPagesText = "No pages configured";

/// The icon beside a single page's title.
enum class PageIcon { None, Person, Info, Playlists };

/// A header without a switcher names its page in a side or a drawer; the
/// content column's single page has no label.
struct SinglePageLabel {
    std::string title;
    PageIcon icon = PageIcon::None;
};
std::optional<SinglePageLabel> singlePageLabel(const std::string& slot, const std::vector<std::string>& elements,
                                               const std::vector<std::string>& titles);

/// With several pages, an accessory or a corner button to hold, or when the
/// owner wants it (Compact's top row).
constexpr bool headerShown(std::size_t pageCount, bool accessory, bool corner, bool forced) {
    return pageCount > 1 || accessory || corner || forced;
}

/// Between the switcher and what is beside it, and its least distance from
/// the header's edges.
inline constexpr double kHeaderSpacing = 8;
constexpr double switcherMargin(double reserve) { return std::max(kHeaderSpacing, reserve); }

/// The trailing accessory's distance from the header's trailing edge: left
/// of the corner button when there is one, and clear of a notch.
double accessoryInset(bool corner, double trailingReserve);
/// What accessories take at the trailing edge; no width for no accessory.
double accessoryRoom(double inset, std::optional<double> accessoryWidth);

struct HeaderRooms {
    double leading = 0, trailing = 0, buttons = 0;
    bool operator==(const HeaderRooms&) const = default;
};

/// Where the header paints, horizontally. The icon is centred vertically,
/// the title starts at headerTitleStart, the separator lies on the edge to
/// the pages, one pixel thick.
struct HeaderDrawing {
    struct Span {
        double x = 0, width = 0;
        bool operator==(const Span&) const = default;
    };
    bool sheen = false;  // ShellPalette.h; a cutout has no fill, so none with one
    Span separator;
    std::optional<Span> icon, title;  // none without room
};
HeaderDrawing headerDrawing(double width, const HeaderRooms& rooms, bool hasTitle, bool hasIcon, bool increaseContrast);
inline constexpr double kHeaderIconSize = 15;
/// From the edge to the pages, in whole points.
double headerTitleStart(double headerHeight, double titleHeight);

/// Only the familiar pair, the playlist and Now Playing, gets icons in the
/// content column's switcher.
bool switcherMayHaveIcons(const std::string& slot, const std::vector<std::string>& elements);
/// ... and only while both labels, `textWidth` together, fit beside them.
bool switcherIconsFit(double headerWidth, double leadingReserve, double buttons, double textWidth);

JL_COMPONENT_END
