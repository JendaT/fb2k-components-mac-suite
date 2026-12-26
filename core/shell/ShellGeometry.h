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
//  - controls and seekbar in one band: the controls get their set width
//    (kControlsWidth unless changed), kSlotGap, then the seekbar takes the
//    rest; one region alone spans it;
//  - the top row (the top band, or the split without one) starts at
//    topOffset(safe area top): below a full-bleed titlebar, never under it;
//    with the Compact titlebar (P13c) at kGap from the window top, its
//    first column's header keeping room for the window buttons
//    (compactLightsRoom) and the last one's for the shell's corner button
//    (kCompactButtonReserve); a top band gets a strip at its top instead
//    (compactStrip), which holds both, and its slots sit below it; the
//    top panel's outline makes notches around both (P15, Notch below).
//  - the content column holds the pages panel over the visualisation pane,
//    kGap apart; the pane opens at half the column and keeps its minimum
//    and the pages theirs (clampPaneHeight); a column too short for both
//    gets equal shares and lowered minimums (openPaneMinimums); its items
//    sit side by side, kPaneItemGap apart, a Square item no wider than the
//    pane is tall.
//  - a column footer (P13b, Waveform on top) holds Playback Controls at the
//    bottom of the sidebar, the middle column or the inspector: 76 tall like
//    the bar, its slot padded 8 on every side (60 tall, the bar slot's
//    height), kGap below the column's panels, which give up 84. A side
//    holding it is at least 320 wide where the window has room, so the
//    stacked controls' time label keeps 66 of the slot's 304.
//

#pragma once

#include "shell/ShellPlan.h"

#include <optional>
#include <vector>

JL_COMPONENT_BEGIN(shell)

inline constexpr double kGap = 8;             // window edge to panels, between panels, every divider
inline constexpr double kRadius = 12;         // panels and bands
inline constexpr double kRadiusLarge = 18;    // the same, with Large corners (P12-6)
inline constexpr double kHeaderHeight = 36;   // content panel header (P11-9)

inline constexpr double kBottomBarHeight = 76;
inline constexpr double kTopBandHeight = 136;
inline constexpr double kIdleBandHeight = 46;  // waveform placeholder including a normal Compact strip
inline constexpr double kBandPaddingX = 12;
inline constexpr double kBandPaddingY = 8;
inline constexpr double kSlotGap = 12;             // between the controls slot and the seekbar slot
inline constexpr double kSeekbarMinWidth = 240;    // what wider controls leave the seekbar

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

// The column footer (P13b).
inline constexpr double kColumnFooterHeight = kBottomBarHeight;          // 76
inline constexpr double kFooterPaddingX = 8;
inline constexpr double kFooterPaddingY = 8;                            // slot 60 tall
inline constexpr double kColumnFooterReserve = kColumnFooterHeight + kGap;  // 84: the footer and the gap above it
/// Playback Controls' stacked row 2 without its time label (its
/// kStackedFixedWidth: buttons 134, gaps 12 + 12, volume 80).
inline constexpr double kControlsFixedWidth = 238;
/// The time label's room: "9:59 / 9:59" at 11 pt monospaced digits fits in
/// 63 (measured), plus 3 for font differences across macOS versions.
/// "59:59 / 59:59" needs 77 and truncates at this width.
inline constexpr double kControlsTimeWidth = 66;
/// A side holding the controls: the fixed row, the time and the footer's
/// padding, 320 (the sidebar's maximum).
inline constexpr double kControlsColumnMinWidth = kControlsFixedWidth + kControlsTimeWidth + 2 * kFooterPaddingX;

/// `plan` has a region on `edge`, so a band there.
bool hasBand(const ShellPlan& plan, Edge edge);

/// Band height for the regions on `edge`: Bottom 76, Top 136, None 0.
double bandHeight(Edge edge);
/// The same with a strip `strip` tall at the band's top (Compact's top
/// band): the slots keep their size and sit below the strip. None stays 0.
double bandHeight(Edge edge, double strip, bool idle = false);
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
/// Beside a seekbar the controls get `controlsWidth`, but above
/// kControlsWidth only what leaves the seekbar kSeekbarMinWidth.
/// A band with a strip (bandHeight(edge, strip)) uses the same frames: from
/// its top they sit `strip` lower, wholly below the strip.
BandSlots bandSlots(double bandWidth, Edge edge, bool controls, bool seekbar, double controlsWidth = kControlsWidth);

/// The controls' slot in a column footer `width` wide; y is measured from
/// the footer's bottom: {8, 8, width - 16, 60}, the width never negative.
SlotFrame columnFooterSlot(double width);

/// Where the top row starts below the root's top: kGap, or the titlebar's
/// safe-area inset when that is larger (full-bleed).
double topOffset(double safeAreaTop);

/// The height of the outer split (every column) for `plan` in a root
/// `rootHeight` tall whose safe area starts `safeAreaTop` down: what the
/// bands and gaps leave. Window mode: from the top band's bottom plus kGap
/// (or the top offset without one) to kGap above the bar (or above the
/// root's bottom without one); a top band is `topStrip` taller (Compact,
/// whose callers pass safeAreaTop 0: the top row starts at kGap). Tabs
/// mode: from the root's top to kGap above its bar (or the root's bottom).
/// Never negative.
double splitHeightFor(const ShellPlan& plan, double rootHeight, double safeAreaTop, double topStrip = 0, bool idle = false);

/// The height a column's fold (its panels and the gap between them) gets
/// in a column `column` tall: all of it, or kColumnFooterReserve less with
/// the controls' footer. Never negative.
double foldHeight(double column, bool footer);

// The Compact titlebar (P13c, D402-D404).
/// The strip a top band gets under Compact is at least this tall.
inline constexpr double kCompactStripMin = 20;
/// The window buttons' room ends this far past the zoom button.
inline constexpr double kCompactLightsGap = 8;
/// A notched band's Liquid Glass is two glass views merged by their container
/// (notchedGlassParts), and the merge makes the notches' inner corners; the
/// container's spacing sets how round. At a spacing of one radius they came
/// out about a third of the radius (the user's screenshot, 2026-12-08), so
/// the spacing is this many radii, for inner corners as round as the Corners
/// setting.
inline constexpr double kNotchGlassMerge = 3;
/// The shell's corner button in a header: 42 x 24 (speaker and disclosure),
/// kGap from the header's trailing edge; the header's own accessory moves
/// left by this reserve, the button's width and the gap.
inline constexpr double kCompactButtonWidth = 42;
inline constexpr double kCompactButtonHeight = 24;
inline constexpr double kCompactButtonReserve = kCompactButtonWidth + kGap;  // 50
/// In a top band's strip the button is 20 tall.
inline constexpr double kCompactStripButtonHeight = 20;

/// The room the first column's header keeps at its leading edge for the
/// window buttons, whose zoom button ends at `zoomMaxX` and the column
/// starts at `columnMinX` (both in the root's coordinates): up to
/// kCompactLightsGap past the zoom button, whole points; 0 in full screen
/// (the buttons are in the hidden titlebar) or when they are hidden.
double compactLightsRoom(double zoomMaxX, double columnMinX, bool fullScreen, bool buttonsHidden);

/// The strip a top band gets under Compact, from the titlebar's height in
/// the window (its safe-area top outside full screen): what lies below kGap
/// (the band's top), at least kCompactStripMin. In full screen the caller
/// passes the last windowed height, so nothing moves.
double compactStrip(double windowedSafeTop);

// The Compact notches (P15): the top panel's outline makes a rounded detour
// around the window buttons (top-left) and the shell's corner button
// (top-right), so both sit on the window background and the panel curves
// around them. Only under Compact; the top band gets both, otherwise the
// first visible column's top panel the leading one and the last one's the
// trailing one (a single column both).

/// A rectangle cut out of a panel's top-leading or top-trailing corner:
/// `width` in from the panel's side, `depth` down from its top. Empty (no
/// notch) when either is 0 or less.
struct Notch {
    double width = 0, depth = 0;
    bool empty() const { return width <= 0 || depth <= 0; }
    bool operator==(const Notch&) const = default;
};

/// The notch around the window buttons in the top-left panel, which starts
/// at (kGap, kGap) in the root: compactLightsRoom wide (kCompactLightsGap
/// past the zoom button), as deep as kCompactLightsGap below the zoom
/// button, which ends `zoomMaxX` from the root's leading edge and `zoomMaxY`
/// below its top; whole points. Empty in full screen, with the buttons
/// hidden, or when they don't reach into the panel. From the measured zoom
/// button only, so it never depends on a panel's frame (P15 R2).
Notch compactLeadingNotch(double zoomMaxX, double zoomMaxY, bool fullScreen, bool buttonsHidden);

/// The notch around the shell's corner button, which sits kGap in from the
/// top-right panel's trailing edge, centred `centerFromTop` below the
/// panel's top and `buttonHeight` tall: kCompactLightsGap past the button on
/// its leading side and below it, 58 wide; whole points. In a header (18,
/// 24): 58 x 38; in the top band's strip (lights mid - kGap, 20).
Notch compactTrailingNotch(double centerFromTop, double buttonHeight);

struct Notches {
    Notch leading, trailing;
    bool operator==(const Notches&) const = default;
};

/// The notches one panel gets when its content starts `contentTop` below
/// its top (a column's 36 pt header, the top band's strip): neither deeper
/// than that, and with both, both as deep as the deeper one, so the outline
/// is symmetric. An empty notch stays empty (all zero).
Notches fitNotches(Notch leading, Notch trailing, double contentTop);

/// One corner of a panel's outline: the vertex (y down from the panel's
/// top-left) and the radius it is rounded by. `own`: one of the panel's own
/// corners (a layer draws those continuous); otherwise a notch's corner,
/// `concave` for its inner one.
struct OutlineVertex {
    double x = 0, y = 0, radius = 0;
    bool own = false, concave = false;
    bool operator==(const OutlineVertex&) const = default;
};

/// The outline of a panel `width` x `height` rounded by `radius`, with the
/// notches: its corners clockwise on screen, from the top-left one (the
/// leading notch's outer bottom corner when there is one), each rounded by
/// min(radius, half of each edge it joins), so neighbouring curves never
/// overlap and a big panel's own corners keep `radius`. No notches: the 4
/// corners of the rounded rectangle. A notch that doesn't fit is left out:
/// one as deep as the panel, or notches as wide as the panel together.
std::vector<OutlineVertex> notchedOutline(double width, double height, double radius, Notch leading, Notch trailing);

/// `outline` moved `inset` inward: every edge `inset` in, a convex corner's
/// radius `inset` less (never below 0), a concave one's `inset` more. A
/// stroke along it, 2 x `inset` wide, lies just inside the outline (the
/// hairline: inset half a device pixel).
std::vector<OutlineVertex> insetOutline(const std::vector<OutlineVertex>& outline, double inset);

/// Liquid Glass takes a corner radius, not a path, so a notched band's glass
/// is two glass views whose union is the notched outline, merged by the
/// system (the inner corners are its own): the body, the panel's full width
/// from the deeper notch down, and the tab between the notches, from the top
/// to `radius` past the body's top, so its rounded bottom corners lie inside
/// the body. Frames y down from the panel's top-left. No notches: the body
/// is the whole panel and the tab is empty (all zero).
struct GlassParts {
    SlotFrame body, tab;
    bool operator==(const GlassParts&) const = default;
};
GlassParts notchedGlassParts(double width, double height, double radius, Notch leading, Notch trailing);

/// The radius the top-leading and top-trailing corners of a panel's content
/// area need so nothing in it shows past the notched outline (P15 R1). The
/// content spans the panel's width from `contentTop` down (the pages' page
/// area below the 36 pt header); the notches come from fitNotches, so none
/// is deeper than contentTop. A notch's outer bottom corner curves down to
/// its depth plus its radius, min(radius, notch width / 2) in a panel tall
/// enough (every top panel is: kPagesMinHeight). When that passes
/// contentTop, the content's corner on that side takes the same radius (the
/// same curve, lower or level, so inside the outline); otherwise 0.
struct CornerRadii {
    double leading = 0, trailing = 0;
    bool operator==(const CornerRadii&) const = default;
};
CornerRadii notchedContentCorners(double radius, Notch leading, Notch trailing, double contentTop);

/// A window button's frame measured from the window's top-left corner (y
/// down), from its frame in window coordinates (y up from the window's
/// bottom) in a window `windowHeight` tall. A resize leaves it unchanged
/// while the button keeps its place in the titlebar, so comparing these
/// finds only real moves (a toolbar shown or hidden, full screen). An empty
/// frame (a missing button) gives {0, 0, 0, 0}.
SlotFrame frameFromWindowTop(const SlotFrame& inWindow, double windowHeight);

/// A side's width from its stored state: 0 or less means the initial width;
/// anything else is clamped to the side's minimum and maximum.
double sideWidth(long long stored, const SideMetrics& side);

/// A side's metrics while it holds the controls' footer: the minimum and
/// the initial width raised to kControlsColumnMinWidth, or to the side's
/// maximum when that is less; the maximum and holding priority unchanged.
/// Sidebar 320/320/320, inspector 320/380/320.
SideMetrics sideMetricsHoldingControls(SideMetrics side);

/// The minimum to set on a side that holds the controls in a split
/// `splitWidth` wide, beside the other side `otherWidth` wide (0 when
/// hidden; `otherShown` says which): kControlsColumnMinWidth, but no more
/// than the side's maximum or the room the content's kContentMin and the
/// divider gaps leave, and never below the side's own minimum. So raising
/// it never grows the window; with less room the footer clips.
double controlsSideMinimum(double splitWidth, double otherWidth, bool otherShown, SideMetrics side);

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

JL_COMPONENT_END
