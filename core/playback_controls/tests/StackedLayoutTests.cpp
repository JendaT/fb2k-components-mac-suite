#include "common/tests/Check.h"
#include "playback_controls/StackedLayout.h"
#include "playback_controls/StepVolume.h"

using namespace jl;
using namespace jl::playback_controls;

namespace {
// JL Shell's slots (src/Core/ShellGeometry.h), as numbers: the shell isn't part of this build.
constexpr double kShellControlsWidth = 320;                    // controls beside the waveform
constexpr double kShellBarSlotHeight = 60;                     // bottom bar 76, padding 8 + 8
constexpr double kShellTopSlotHeight = 120;                    // top band 136, padding 8 + 8

Layout layoutOf(const HostParameters& parameters) { return layoutFor(hostSlot(parameters)); }
}

TEST(layoutByParameters) {
    CHECK_EQ(layoutOf({}), Layout::Classic);
    CHECK_EQ(layoutOf({{"jl_slot", "bar"}}), Layout::Classic);
    CHECK_EQ(layoutOf({{"instance_id", "a"}}), Layout::Classic);
    CHECK_EQ(layoutOf({{"jl_host", "columns"}, {"jl_slot", "bar"}}), Layout::Classic);
    CHECK_EQ(layoutOf({{"jl_host", "shell2"}, {"jl_slot", "top"}}), Layout::Classic);
    for (const char* slot : {"bar", "top", "BAR", "Top"}) {
        CHECK_EQ(layoutOf({{"jl_host", "shell"}, {"jl_slot", slot}}), Layout::Stacked);
        CHECK_EQ(layoutOf({{"jl_host", "Shell"}, {"jl_slot", slot}, {"instance_id", "x"}}), Layout::Stacked);
    }
    // 0.2.0 of the shell said "transport". There is no alias for it.
    for (const char* slot : {"page", "pane", "sidebar", "inspector", "drawer", "transport", "header", "main", "bar ", "ba", "bars", ""}) {
        CHECK_EQ(layoutOf({{"jl_host", "shell"}, {"jl_slot", slot}}), Layout::Classic);
    }
    CHECK_EQ(layoutOf({{"jl_host", "shell"}}), Layout::Classic);
    CHECK_EQ(layoutOf({{"jl_host", "shell"}, {"JL_SLOT", "bar"}}), Layout::Classic);
}

TEST(layoutOfEverySlot) {
    CHECK_EQ(layoutFor(HostSlot::Bar), Layout::Stacked);
    CHECK_EQ(layoutFor(HostSlot::Top), Layout::Stacked);
    for (const HostSlot slot : {HostSlot::Classic, HostSlot::Pane, HostSlot::Page, HostSlot::Sidebar, HostSlot::Inspector, HostSlot::Drawer, HostSlot::Other}) {
        CHECK_EQ(layoutFor(slot), Layout::Classic);
    }
}

TEST(measurements) {
    CHECK_EQ(stacked::kGroupHeight, 52.0);
    CHECK_EQ(stacked::kButtonsWidth, 134.0);
    CHECK_EQ(stacked::kFixedWidth, 238.0);
    CHECK(stacked::kPlayButtonSize <= stacked::kControlsRowHeight);
    CHECK(stacked::kButtonSize <= stacked::kControlsRowHeight);
    CHECK(stacked::kVolumeHeight <= stacked::kControlsRowHeight);
    CHECK(stepper::kMinWidth <= stacked::kVolumeWidth);
    CHECK(stepper::kButtonHeight <= stacked::kVolumeHeight);
}

TEST(fitsTheShell) {
    CHECK_EQ(kShellControlsWidth - stacked::kFixedWidth, 82.0);    // for the time
    CHECK(stacked::kGroupHeight <= kShellBarSlotHeight);
    CHECK(stacked::kGroupHeight <= kShellTopSlotHeight);
}
