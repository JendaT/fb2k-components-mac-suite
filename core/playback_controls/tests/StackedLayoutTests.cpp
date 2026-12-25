#include "common/tests/Check.h"
#include "playback_controls/StackedLayout.h"
#include "playback_controls/PlayButton.h"
#include "playback_controls/StepVolume.h"
#include "playback_controls/TrackInfo.h"
#include <algorithm>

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

TEST(framesInTheBar) {
    const auto f = stacked::frames({320, 60}, {64, 14}, 1);
    CHECK(f.title == (Rect{0, 40, 320, 16}));
    CHECK(f.previous == (Rect{0, 6, 28, 28}));
    CHECK(f.stop == (Rect{34, 6, 28, 28}));
    CHECK(f.play == (Rect{68, 4, 32, 32}));
    CHECK(f.next == (Rect{106, 6, 28, 28}));
    CHECK(f.time == (Rect{146, 13, 64, 14}));
    CHECK(f.volume == (Rect{240, 8, 80, 24}));
}

TEST(framesAtEveryWidth) {
    for (int w = 238; w <= 1000; w++) {
        const double width = w;
        const auto f = stacked::frames({width, 52}, {200, 14}, 1);
        CHECK(f.title == (Rect{0, 36, width, 16}));
        CHECK_EQ(f.previous.x, 0.0);
        CHECK_EQ(f.next.right(), stacked::kButtonsWidth);
        CHECK_EQ(f.time.w, std::min(200.0, width - 238));
        CHECK_EQ(f.volume.right(), width);
        CHECK(f.time.right() + stacked::kVolumeGap <= f.volume.x);
    }
}

TEST(framesWithoutRoom) {
    auto f = stacked::frames({200, 60}, {64, 14}, 1);          // too narrow: the right end stays
    CHECK(f.title == (Rect{-38, 40, 238, 16}));
    CHECK_EQ(f.previous.x, -38.0);
    CHECK_EQ(f.time.w, 0.0);
    CHECK(f.volume == (Rect{120, 8, 80, 24}));
    f = stacked::frames({320, 20}, {64, 14}, 1);               // too low: still in the middle
    CHECK_EQ(f.play.y, -16.0);
    CHECK_EQ(f.title.bottom(), 36.0);
}

TEST(framesOnWholePixels) {
    auto f = stacked::frames({320, 51}, {64, 14}, 1);          // the rows start at -0.5
    CHECK_EQ(f.play.y, 0.0);
    CHECK_EQ(f.title.y, 36.0);
    f = stacked::frames({320, 51}, {64, 14}, 2);
    CHECK_EQ(f.play.y, -0.5);
    CHECK_EQ(f.title.y, 35.5);
    f = stacked::frames({320.3, 60}, {64, 14}, 2);
    CHECK_EQ(f.volume.right(), 320.5);
    CHECK_EQ(f.volume.w, 80.0);
    f = stacked::frames({320.3, 60}, {64, 14}, 0);             // not on a screen
    CHECK_EQ(f.volume.right(), 320.3);
}

// Plain numbers and texts, so that a change of one is seen here.
TEST(looks) {
    using std::string;
    CHECK(track_info::topFont(false) == (Font{FontRole::Body, 13, 500}));
    CHECK(track_info::topFont(true) == (Font{FontRole::Body, 13, 600}));
    CHECK(track_info::bottomFont() == (Font{FontRole::Body, 10, 400}));
    CHECK_EQ(track_info::kInset, 4.0);
    CHECK_EQ(track_info::kSingleInset, 2.0);
    CHECK_EQ(track_info::kMinWidth, 100.0);
    CHECK_EQ(track_info::kHoverRadius, 4.0);
    CHECK_EQ(track_info::kHoverGrey, 0.5);
    CHECK_EQ(track_info::hoverAlpha(false), 0.1);
    CHECK_EQ(track_info::hoverAlpha(true), 0.06);
    CHECK_EQ(track_info::kPressedAlpha, 0.7);

    CHECK_EQ(string(stacked::kPrevious.label), "Previous");
    CHECK_EQ(stacked::kPrevious.iconSize, 14.0);
    CHECK_EQ(string(stacked::kStop.label), "Stop");
    CHECK_EQ(stacked::kStop.iconSize, 12.0);
    CHECK_EQ(string(stacked::kNext.label), "Next");
    CHECK_EQ(stacked::kNext.iconSize, 14.0);
    CHECK(stacked::timeFont() == (Font{.role = FontRole::Body, .size = 11, .weight = 400, .fixedDigits = true}));

    CHECK_EQ(play_button::kIconSize, 13.0);
    CHECK_EQ(string(play_button::label(false)), "Play");
    CHECK_EQ(string(play_button::label(true)), "Pause");

    CHECK_EQ(slider::kMuteSize, 20.0);
    CHECK_EQ(slider::kGap, 4.0);
    CHECK_EQ(stepper::kButtonWidth, 16.0);
    CHECK_EQ(stepper::kButtonHeight, 20.0);
    CHECK_EQ(stepper::kGap, 2.0);
    CHECK_EQ(stepper::kTextSize, 11.0);
    CHECK_EQ(string(stepper::kDownLabel), "Volume Down");
    CHECK_EQ(string(stepper::kUpLabel), "Volume Up");
    CHECK_EQ(string(stepper::kValueLabel), "Output device volume");
}
