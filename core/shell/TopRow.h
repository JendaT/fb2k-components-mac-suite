//
//  TopRow.h
//  foo_jl_shell
//
//  The Compact titlebar's top row (P13c, P15), from the window's effective
//  titlebar and its measured buttons:
//  - with a top band: its strip (compactStrip of the windowed titlebar
//    height), and the corner button in the strip, level with the window
//    buttons;
//  - otherwise the columns: forced headers that drag, the first visible
//    column's header keeping room for the window buttons, the last one's
//    holding the corner button;
//  - the notches: the top band's outline curves around the window buttons
//    and the corner button; without a band, the first visible column's top
//    panel around the buttons and the last one's around the corner button
//    (one column: both, as deep as the deeper one), each page area rounded
//    where a notch's curve reaches it.
//  Not Compact (or yielded): none of it, and no button.
//
//  The notches come from the measured zoom button and constants only, never
//  from a panel's or the corner button's frame, so they are right before any
//  layout and never go stale on a resize (R2).
//

#pragma once

#include "common/Geometry.h"
#include "shell/ShellGeometry.h"

#include <optional>
#include <string>

JL_COMPONENT_BEGIN(shell)

struct TopRowFacts {
    bool compact = false, yielded = false, fullScreen = false, buttonsHidden = false;
    double safeTop = 0;  // the titlebar's height above the root's top, now
    Rect zoomButton;     // from the root's top left, empty without one
    bool sidebarPages = false, middlePages = false, inspectorPages = false;  // the columns that have pages
    bool bandBuilt = false;                                                  // the top band is there
    double radius = kRadius;                                                 // of the look
};

struct TopRowColumn {
    bool holdsButton = false;
    Notches notches;                               // of its top panel
    CornerRadii corners;                           // of its page area
    double leadingReserve = 0, trailingReserve = 0;  // in its header
};

struct TopRowLayout {
    bool compact = false;
    /// The columns' height changes with the row: an open fold is fitted
    /// before anything below is applied, so the window never grows (D381).
    bool heightChanges = false;
    bool columnsTop = false;  // the columns are the row: their headers stay and drag the window
    double strip = 0;         // the top band's, 0 without one
    double lightsRoom = 0;    // for the window buttons, 0 when not Compact
    TopRowColumn sidebar, middle, inspector;
    Notches band;
    bool buttonInBand = false;
    double buttonHeight = 0;
    double buttonCentre = 0;  // in the band, from its top
    std::optional<std::string> log;  // when it differs from the last one
};

class TopRow {
public:
    /// The strip `plan`'s top band gets, from the titlebar's height as last
    /// measured outside full screen; 0 when not Compact or without a band.
    double stripFor(const ShellPlan& plan, bool compact) const;
    /// Window mode only. Full screen keeps the strip and the button where
    /// the window had them.
    TopRowLayout update(const ShellPlan& plan, const TopRowFacts& facts);

    // As update last left them.
    bool compact() const { return compact_; }
    double strip() const { return strip_; }
    double lightsRoom() const { return lightsRoom_; }

private:
    bool compact_ = false;
    double strip_ = 0, lightsRoom_ = 0;
    double windowedSafeTop_ = 0;    // 0 before the first measurement
    double windowedLightsMid_ = 0;  // the window buttons' middle from the root's top
    std::optional<std::string> logged_;
};

JL_COMPONENT_END
