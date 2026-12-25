//
//  TopRow.cpp
//  foo_jl_shell
//

#include "shell/TopRow.h"

#include "common/Numbers.h"

#include <utility>

JL_COMPONENT_BEGIN(shell)

namespace {

constexpr double kUnmeasuredTitlebar = 32;  // as on macOS 27

/// "69x23", or "none".
std::string notchText(const Notch& notch) {
    return notch.empty() ? "none" : num::fixed(notch.width, 0) + "x" + num::fixed(notch.depth, 0);
}

std::string notchesText(const Notch& leading, const Notch& trailing, bool fullScreen) {
    return ", notches " + notchText(leading) + " and " + notchText(trailing) + (fullScreen ? " (full screen)" : "");
}

}  // namespace

double TopRow::stripFor(const ShellPlan& plan, bool compact) const {
    if (!compact || !hasBand(plan, Edge::Top)) return 0;
    return compactStrip(windowedSafeTop_ > 0 ? windowedSafeTop_ : kUnmeasuredTitlebar);
}

TopRowLayout TopRow::update(const ShellPlan& plan, const TopRowFacts& facts) {
    const bool compact = facts.compact;
    const bool topBand = hasBand(plan, Edge::Top);
    Rect zoom;
    if (compact && !facts.fullScreen) {
        if (facts.safeTop > 0) windowedSafeTop_ = facts.safeTop;
        if (!facts.zoomButton.empty() && !facts.buttonsHidden) {
            zoom = facts.zoomButton;
            windowedLightsMid_ = zoom.y + zoom.h / 2;
        }
    }
    const bool noLights = facts.buttonsHidden || zoom.empty();

    TopRowLayout row;
    row.compact = compact;
    row.strip = stripFor(plan, compact);
    row.lightsRoom = compact ? compactLightsRoom(zoom.right(), kGap, facts.fullScreen, noLights) : 0;
    row.heightChanges = compact != compact_ || row.strip != strip_;
    row.columnsTop = compact && !topBand;
    compact_ = compact;
    strip_ = row.strip;
    lightsRoom_ = row.lightsRoom;

    const Notch lights = compact ? compactLeadingNotch(zoom.right(), zoom.bottom(), facts.fullScreen, noLights) : Notch{};
    const Notch headerButton = compactTrailingNotch(kHeaderHeight / 2, kCompactButtonHeight);

    // The visible columns that have pages, from the left.
    TopRowColumn* visible[3];
    const char* names[3];
    std::size_t count = 0;
    const auto add = [&](bool there, TopRowColumn& column, const char* name) {
        if (!there) return;
        visible[count] = &column;
        names[count++] = name;
    };
    if (row.columnsTop) {
        add(facts.sidebarPages && plan.sidebarShown, row.sidebar, "sidebar");
        add(facts.middlePages, row.middle, "middle column");
        add(facts.inspectorPages && plan.inspectorShown, row.inspector, "inspector");
    }
    const TopRowColumn none;
    const TopRowColumn* first = count ? visible[0] : &none;
    const TopRowColumn* last = count ? visible[count - 1] : &none;
    for (std::size_t i = 0; i < count; ++i) {
        TopRowColumn& column = *visible[i];
        column.holdsButton = &column == last;
        column.notches = fitNotches(&column == first ? lights : Notch{}, column.holdsButton ? headerButton : Notch{}, kHeaderHeight);
        const Notch &leading = column.notches.leading, &trailing = column.notches.trailing;
        column.corners = notchedContentCorners(facts.radius, leading, trailing, kHeaderHeight);
        // The switcher and the accessory keep kCompactLightsGap clear of a notch (R5).
        column.leadingReserve =
            !leading.empty() ? leading.width + kCompactLightsGap : (&column == first ? row.lightsRoom : 0);
        column.trailingReserve = trailing.empty() ? 0 : trailing.width + kCompactLightsGap;
    }

    // Level with the window buttons; the strip's middle without a measurement.
    row.buttonCentre = (windowedLightsMid_ > 0 ? windowedLightsMid_ : kGap + row.strip / 2) - kGap;
    row.buttonInBand = compact && topBand && facts.bandBuilt;
    row.buttonHeight = row.buttonInBand ? kCompactStripButtonHeight : kCompactButtonHeight;
    if (row.buttonInBand) {
        row.band = fitNotches(lights, compactTrailingNotch(row.buttonCentre, kCompactStripButtonHeight), row.strip);
    }

    std::string text;
    if (!compact) {
        text = facts.yielded ? "top row: below the titlebar (compact yielded)" : "top row: below the titlebar";
    } else if (topBand) {
        text = "compact top row: top band with a " + num::fixed(row.strip, 0) + " pt strip, shell button in the strip" +
               notchesText(row.band.leading, row.band.trailing, facts.fullScreen);
    } else {
        text = "compact top row: columns at " + num::fixed(kGap, 0) + " pt, window buttons' room " + num::fixed(row.lightsRoom, 0) +
               " pt in the " + (count ? names[0] : "no") + " header, shell button in the " + (count ? names[count - 1] : "no") +
               " header" + notchesText(first->notches.leading, last->notches.trailing, facts.fullScreen);
    }
    if (logged_ != text && (compact || logged_)) row.log = logged_ = text;
    return row;
}

JL_COMPONENT_END
