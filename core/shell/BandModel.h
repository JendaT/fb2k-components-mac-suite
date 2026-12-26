//
//  BandModel.h
//  foo_jl_shell
//
//  What a band holds and says: the bar along the bottom, the top band, or a
//  column's footer with Playback Controls alone. Sizes in ShellGeometry.h.
//

#pragma once

#include "shell/ShellGeometry.h"
#include "shell/ShellLook.h"
#include "shell/ShellPlan.h"

#include <optional>
#include <string>

JL_COMPONENT_BEGIN(shell)

struct BandModel {
    std::string controls, seekbar;  // layout names, "" for none
    Edge edge = Edge::Bottom;       // Bottom for a footer
    Column footer = Column::None;   // the column a footer is in

    bool isFooter() const { return footer != Column::None; }
    /// The same regions, whatever the place.
    bool holds(const BandModel& other) const { return controls == other.controls && seekbar == other.seekbar; }

    /// Compact's strip as it applies here: only the top band has one.
    double strip(double wanted) const;
    /// "No waveform" in the seekbar's place while nothing plays: only in a
    /// top band without controls, which gets lower then.
    bool idle(bool stopped) const;
    double height(double strip, bool idle) const;

    // The log lines.
    std::string name() const;  // "sidebar footer", "top band", "bottom bar"
    std::string placedText(const BandStyle& style) const;
    std::string surfaceText(const BandStyle& style) const;
    std::string notchedText(const BandStyle& style, bool notched) const;
};

/// The band `plan` has on `edge`, if any.
std::optional<BandModel> bandOn(const ShellPlan& plan, Edge edge);

/// The bands of `plan` from the ones there are. One that already has the
/// regions `plan` puts on its edge stays: the top band outlives a move of
/// the controls (P13b). The others go before any new one comes, so Playback
/// Controls is never there twice.
struct BandChanges {
    std::vector<std::size_t> remove;  // first, in this order
    std::vector<BandModel> create;    // then these: the top one, the bottom one
};
BandChanges reconcileBands(const std::vector<BandModel>& there, const ShellPlan& plan);

/// Whether nothing plays, given what foobar2000 says. No answer counts as
/// playing: the seekbar stays visible.
constexpr bool playerStopped(std::optional<bool> playing) { return !playing.value_or(true); }

/// "liquid glass", "liquid glass, clear, radius 18".
std::string bandStyleText(const BandStyle& style);

inline constexpr std::string_view kIdleLabel = "No waveform";
inline constexpr double kIdleLabelSize = 11;  // medium weight

/// Where a `width` x `height` band draws the idle label, whose text measures
/// `textWidth` x `textHeight`: a waveform symbol, the text, and a line on
/// each side if there is room. Frames y up from the bottom.
struct IdleLabel {
    SlotFrame symbol;
    double textX = 0, textY = 0;
    bool lines = false;
    SlotFrame line[2];  // `pixel` tall
};
/// None in a band too narrow for it.
std::optional<IdleLabel> idleLabel(double width, double height, double textWidth, double textHeight, double pixel);

JL_COMPONENT_END
