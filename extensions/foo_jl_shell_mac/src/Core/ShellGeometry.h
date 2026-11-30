//
//  ShellGeometry.h
//  foo_jl_shell
//
//  Every size the shell gives its regions, in points, and the arithmetic
//  that places them. SDK-free; Tests/ShellGeometryTests.cpp covers it.
//
//  Window mode (docs/design/2026-10-30-jl-shell.md, P11):
//  - panels sit kGap from the window's edges and from each other;
//  - the bottom bar (76) holds the regions on Edge::Bottom, the top band
//    (136) those on Edge::Top; each band pads its slots 12 left and right,
//    8 top and bottom, so a bar slot is 60 tall and a top slot 120;
//  - controls and seekbar in one band: the controls get kControlsWidth,
//    kSlotGap, then the seekbar takes the rest; one region alone spans it;
//  - the top row (the top band, or the split without one) starts at
//    topOffset(safe area top): below a full-bleed titlebar, never under it.
//  - the content column holds the pages panel over the visualisation pane,
//    kGap apart; the pane opens at half the column and keeps its minimum
//    and the pages theirs (clampPaneHeight); a column too short for both
//    gets equal shares and lowered minimums (openPaneMinimums); its items
//    sit side by side, kPaneItemGap apart, a Square item no wider than the
//    pane is tall.
//

#pragma once

#include "ShellPlan.h"

#include <optional>
#include <vector>

namespace jlshell {

inline constexpr double kGap = 8;             // window edge to panels, between panels, every divider
inline constexpr double kRadius = 12;         // panels and bands
inline constexpr double kRadiusLarge = 18;    // the same, with Large corners (P12-6)
inline constexpr double kHeaderHeight = 36;   // content panel header (P11-9)

inline constexpr double kBottomBarHeight = 76;
inline constexpr double kTopBandHeight = 136;
inline constexpr double kBandPaddingX = 12;
inline constexpr double kBandPaddingY = 8;
inline constexpr double kControlsWidth = 320;  // controls beside the seekbar in one band
inline constexpr double kSlotGap = 12;         // between the controls slot and the seekbar slot

struct SideMetrics {
    double minimum, maximum, initial;
    float holding;  // NSLayoutPriority
};
inline constexpr SideMetrics kSidebarMetrics{200, 320, 240, 260};
inline constexpr SideMetrics kInspectorMetrics{220, 380, 280, 260};
inline constexpr double kContentMin = 320;
inline constexpr float kContentHolding = 250;  // window resizing goes to the content

// The content column split (P11-10).
inline constexpr double kPagesMinHeight = 160;
inline constexpr float kPagesHolding = 250;
inline constexpr double kPaneMinHeight = 120;
inline constexpr float kPaneHolding = 251;     // window height changes go to the pages
inline constexpr double kPaneItemGap = 8;
// The side drawers (P12) reuse these: in a side column the element plays the
// pages' part (kPagesMinHeight, kPagesHolding) and the drawer plays the
// pane's (kPaneMinHeight, kPaneHolding), with the same 288 threshold.

/// The overflow pins' priorities (drawer tabs, JLShellSlotPinningOverflow),
/// the only link from a tab's size to its slot. Each is just below the side
/// column's holding priority on its axis, so nothing inside a tab moves a
/// split or the window, and above default hugging, so ordinary content still
/// fills the slot. A pin above a holding priority passes the tab's own
/// hugging on to that split (found offscreen, P12-3: a 750 hug pulled the
/// drawer from 384 to its 120 pt minimum, and the sidebar from 240 to 200).
/// - Across: below the sides' 260; above a label's default hugging, 251.
/// - Down: below the drawer's 251; above 250, NSStackView's own hugging.
inline constexpr float kOverflowPinWidthPriority = 259;
inline constexpr float kOverflowPinHeightPriority = 250.5f;

/// Band height for the regions on `edge`: Bottom 76, Top 136, None 0.
double bandHeight(Edge edge);
/// A slot's height inside that band: the height less the vertical padding.
double bandSlotHeight(Edge edge);

struct SlotFrame {
    double x = 0, y = 0, width = 0, height = 0;
    bool operator==(const SlotFrame&) const = default;
};

struct BandSlots {
    std::optional<SlotFrame> controls, seekbar;
};

/// Slot frames inside a band `bandWidth` wide; y is measured from the
/// band's bottom (the padding is the same at the top). A slot is absent when
/// its region is; widths never go negative in a band too narrow for both.
BandSlots bandSlots(double bandWidth, Edge edge, bool controls, bool seekbar);

/// Where the top row starts below the root's top: kGap, or the titlebar's
/// safe-area inset when that is larger (full-bleed).
double topOffset(double safeAreaTop);

/// A side's width from its stored state: 0 or less means the initial width;
/// anything else is clamped to the side's minimum and maximum.
double sideWidth(long long stored, const SideMetrics& side);

/// The narrowest split that holds the shown sides and the content at their
/// minimums, with a divider gap beside each shown side. Initial widths are
/// applied only once the split is at least this wide.
double initialWidthsMinimum(bool sidebar, bool inspector);

struct SideWidths {
    double sidebar = 0, inspector = 0;  // 0 for a side that isn't shown
};

/// The side widths to set in a split `splitWidth` wide: the wanted widths
/// when they leave the content its minimum; otherwise each side gives up
/// width in proportion to what it has above its minimum, so the content
/// keeps kContentMin and no side drops below its own minimum. `wanted` 0
/// means the side isn't shown; reduced widths are whole points. Call only
/// when splitWidth is at least initialWidthsMinimum for the shown sides.
SideWidths fitSideWidths(double splitWidth, SideWidths wanted);

/// The pane's height when none is remembered, in a column `column` tall:
/// half of what the gap above the pane leaves, (column - kGap) / 2; never
/// negative.
double defaultPaneHeight(double column);

/// `height` fitted to a column `column` tall: at least kPaneMinHeight, and
/// no more than leaves the pages kPagesMinHeight below the gap. A column
/// under 288 can't hold both minimums, so pane and pages share it equally,
/// whatever `height` asks. Never negative.
double clampPaneHeight(double height, double column);

/// The pane's height from its stored state (pane_height): 0 or less means
/// defaultPaneHeight; either way fitted by clampPaneHeight.
double paneHeight(long long stored, double column);

/// True when a column `column` tall holds the pages and the pane at their
/// minimums with the gap between (288 or more). An open pane in a shorter
/// column needs lowered minimums (openPaneMinimums), or AppKit grows the
/// window to honour them.
bool columnHoldsPane(double column);

/// The split items' minimums while the pane is open `paneHeight` tall.
struct PaneMinimums {
    double pages = kPagesMinHeight;
    double pane = kPaneMinHeight;
    bool operator==(const PaneMinimums&) const = default;
};

/// The minimums for a pane open `paneHeight` tall in a column `column`
/// tall: kPagesMinHeight and kPaneMinHeight when they leave room for this
/// height; otherwise each is lowered to what it gets, the pages to what the
/// pane and the gap leave and the pane to its height. So the minimums never
/// ask for more than the column, which AppKit would honour by growing the
/// window. For a height from clampPaneHeight that means: the usual
/// minimums when the column holds both (288 or more), and lowered ones,
/// half the column less the gap each, below that. Never negative.
PaneMinimums openPaneMinimums(double paneHeight, double column);

/// The frames of the pane's items, left to right in `kinds` order, in a pane
/// `width` x `height`, kPaneItemGap apart; y is 0 and every item is the
/// pane's height. A Square item is as wide as an equal share of the width,
/// but no wider than the pane is tall; Flexible items share the rest
/// equally. With no Flexible item every item gets an equal share. Widths
/// never go negative; align the frames to the backing store when placing.
std::vector<SlotFrame> paneItemFrames(double width, double height, const std::vector<PaneKind>& kinds);

}  // namespace jlshell
