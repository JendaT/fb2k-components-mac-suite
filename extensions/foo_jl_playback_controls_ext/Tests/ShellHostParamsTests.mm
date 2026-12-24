//
//  ShellHostParamsTests.mm
//  foo_jl_playback_controls_ext
//
//  The host parameters' parse (Core/ShellHostParams.h), both layers: parse()
//  on a std::map and fromParameters() on what foobar2000 hands instantiate.
//  What isn't a dictionary, keys and values that aren't strings (the parse
//  must not send UTF8String to a number), jl_host absent, another host and
//  any case of "shell", bar and top in any case, the other slots, an unknown
//  slot, a missing one and the 0.2.0 spike's "transport". Then layoutFor for
//  each, and the stacked layout's measurements against JL Shell's slots.
//  Compiled standalone (no SDK); gating phase of Scripts/build.sh.
//

#import <Foundation/Foundation.h>
#include "../src/Core/ShellHostParams.h"
#include "playback_controls/StepVolume.h"
#include "TestHarness.h"

#include <map>
#include <string>

using namespace playback_controls_host;

namespace {

// JL Shell's geometry (its src/Core/ShellGeometry.h, P11 design section 3),
// copied as literals: the shell isn't part of this build.
constexpr double kShellControlsWidth = 320;  // kControlsWidth, controls beside the waveform
constexpr double kShellBarSlotHeight = 60;   // bottom bar 76, padding 8 + 8
constexpr double kShellTopSlotHeight = 120;  // top band 136, padding 8 + 8

HostSlot parseMap(std::map<std::string, std::string> m) { return parse(m); }

Layout layoutOfMap(std::map<std::string, std::string> m) { return layoutFor(parse(m)); }

HostSlot shellSlot(NSString* slot) { return fromParameters(@{@"jl_host" : @"shell", @"jl_slot" : slot}); }

Layout layoutOf(id params) { return layoutFor(fromParameters(params)); }

void testParseMap() {
    g_context = "parse";
    CHECK(parseMap({}) == HostSlot::Classic, "empty map is classic");
    CHECK(parseMap({{"jl_slot", "bar"}}) == HostSlot::Classic, "slot without host is classic");
    CHECK(parseMap({{"jl_host", "other"}, {"jl_slot", "bar"}}) == HostSlot::Classic, "another host is classic");
    CHECK(parseMap({{"jl_host", ""}, {"jl_slot", "bar"}}) == HostSlot::Classic, "empty host is classic");
    CHECK(parseMap({{"jl_host", "shells"}}) == HostSlot::Classic, "a longer host name is classic");
    CHECK(parseMap({{"jl_host", "shel"}}) == HostSlot::Classic, "a shorter host name is classic");
    CHECK(parseMap({{"JL_HOST", "shell"}, {"jl_slot", "bar"}}) == HostSlot::Classic, "keys match exactly");
    CHECK(parseMap({{"instance_id", "x"}}) == HostSlot::Classic, "a layout parameter alone is classic");
    CHECK(parseMap({{"jl_host", "shell"}}) == HostSlot::Other, "shell without slot is other");
    CHECK(parseMap({{"jl_host", "SHELL"}, {"jl_slot", "Bar"}}) == HostSlot::Bar, "values ignore ASCII case");
    CHECK(parseMap({{"jl_host", "shell"}, {"JL_SLOT", "bar"}}) == HostSlot::Other, "slot key matches exactly");
    CHECK(parseMap({{"jl_host", "shell"}, {"jl_slot", "bar"}}) == HostSlot::Bar, "bar");
    CHECK(parseMap({{"jl_host", "shell"}, {"jl_slot", "top"}}) == HostSlot::Top, "top");
    CHECK(parseMap({{"jl_host", "shell"}, {"jl_slot", "TOP"}}) == HostSlot::Top, "TOP");
    CHECK(parseMap({{"jl_host", "shell"}, {"jl_slot", "pane"}}) == HostSlot::Other, "pane is other");
    CHECK(parseMap({{"jl_host", "shell"}, {"jl_slot", "page"}}) == HostSlot::Other, "page is other");
    CHECK(parseMap({{"jl_host", "shell"}, {"jl_slot", "sidebar"}}) == HostSlot::Other, "sidebar is other");
    CHECK(parseMap({{"jl_host", "shell"}, {"jl_slot", "inspector"}}) == HostSlot::Other, "inspector is other");
    CHECK(parseMap({{"jl_host", "shell"}, {"jl_slot", "transport"}}) == HostSlot::Other, "transport has no alias");
    CHECK(parseMap({{"jl_host", "shell"}, {"jl_slot", "main"}}) == HostSlot::Other, "unknown slot is other");
    CHECK(parseMap({{"jl_host", "shell"}, {"jl_slot", ""}}) == HostSlot::Other, "empty slot is other");
    CHECK(parseMap({{"jl_host", "shell"}, {"jl_slot", "bar "}}) == HostSlot::Other, "no trimming");
    CHECK(parseMap({{"jl_host", "shell"}, {"jl_slot", "ba"}}) == HostSlot::Other, "a prefix is not a slot");
    CHECK(parseMap({{"jl_host", "shell"}, {"jl_slot", "bars"}}) == HostSlot::Other, "a longer word is not a slot");
    CHECK(parseMap({{"jl_host", "shell"}, {"jl_slot", "top"}, {"instance_id", "x"}}) == HostSlot::Top,
          "other keys are ignored");
}

void testLayoutForMap() {
    g_context = "layoutFor: no host";
    CHECK(layoutOfMap({}) == Layout::Classic, "no parameters");
    CHECK(layoutOfMap({{"jl_slot", "bar"}}) == Layout::Classic, "a slot without a host");
    CHECK(layoutOfMap({{"instance_id", "a"}}) == Layout::Classic, "instance_id only");

    g_context = "layoutFor: another host";
    CHECK(layoutOfMap({{"jl_host", "columns"}, {"jl_slot", "bar"}}) == Layout::Classic, "another host's bar");
    CHECK(layoutOfMap({{"jl_host", "shell2"}, {"jl_slot", "top"}}) == Layout::Classic, "a near miss");

    g_context = "layoutFor: shell slots";
    CHECK(layoutOfMap({{"jl_host", "shell"}, {"jl_slot", "bar"}}) == Layout::Stacked, "bar is stacked");
    CHECK(layoutOfMap({{"jl_host", "shell"}, {"jl_slot", "top"}}) == Layout::Stacked, "top is stacked");
    CHECK(layoutOfMap({{"jl_host", "shell"}, {"jl_slot", "page"}}) == Layout::Classic, "page is classic");
    CHECK(layoutOfMap({{"jl_host", "shell"}, {"jl_slot", "pane"}}) == Layout::Classic, "pane is classic");
    CHECK(layoutOfMap({{"jl_host", "shell"}, {"jl_slot", "sidebar"}}) == Layout::Classic, "sidebar is classic");
    CHECK(layoutOfMap({{"jl_host", "shell"}, {"jl_slot", "inspector"}}) == Layout::Classic,
          "inspector is classic");
    CHECK(layoutOfMap({{"jl_host", "shell"}, {"jl_slot", "transport"}}) == Layout::Classic,
          "0.2.0's transport is classic");
    CHECK(layoutOfMap({{"jl_host", "shell"}, {"jl_slot", "header"}}) == Layout::Classic, "unknown is classic");
    CHECK(layoutOfMap({{"jl_host", "shell"}}) == Layout::Classic, "missing slot is classic");

    g_context = "layoutFor: case";
    CHECK(layoutOfMap({{"jl_host", "Shell"}, {"jl_slot", "BAR"}}) == Layout::Stacked, "Shell + BAR");
    CHECK(layoutOfMap({{"jl_host", "SHELL"}, {"jl_slot", "Top"}}) == Layout::Stacked, "SHELL + Top");

    g_context = "layoutFor: every HostSlot";
    CHECK(layoutFor(HostSlot::Classic) == Layout::Classic, "Classic");
    CHECK(layoutFor(HostSlot::Bar) == Layout::Stacked, "Bar");
    CHECK(layoutFor(HostSlot::Top) == Layout::Stacked, "Top");
    CHECK(layoutFor(HostSlot::Other) == Layout::Classic, "Other");
}

void testFromParameters() {
    g_context = "fromParameters: not a dictionary";
    CHECK(fromParameters(nil) == HostSlot::Classic, "nil");
    CHECK(fromParameters(@[ @"jl_host", @"shell" ]) == HostSlot::Classic, "an NSArray");
    CHECK(fromParameters(@"jl_host=shell") == HostSlot::Classic, "an NSString");
    CHECK(fromParameters(@42) == HostSlot::Classic, "an NSNumber");
    CHECK(fromParameters(@{}) == HostSlot::Classic, "empty dictionary");

    g_context = "fromParameters: non-string keys and values";
    CHECK(fromParameters(@{@"jl_host" : @1}) == HostSlot::Classic, "a number as host is skipped");
    CHECK(fromParameters(@{@"jl_host" : [NSNull null]}) == HostSlot::Classic, "NSNull as host is skipped");
    CHECK(fromParameters(@{@"jl_host" : @"shell", @"jl_slot" : @2}) == HostSlot::Other,
          "a number as slot is skipped: shell, other slot");
    CHECK(fromParameters(@{@"jl_host" : @"shell", @"jl_slot" : @[ @"bar" ]}) == HostSlot::Other,
          "an array as slot is skipped");
    CHECK(fromParameters(@{@"jl_host" : @"shell", @"jl_slot" : [NSNull null]}) == HostSlot::Other,
          "NSNull as slot is skipped");
    CHECK(fromParameters(@{@1 : @"shell", @"jl_slot" : @"bar"}) == HostSlot::Classic,
          "a number as key is skipped");
    CHECK(fromParameters(@{@"jl_host" : @"shell", @3 : @"page", @"jl_slot" : @"bar"}) == HostSlot::Bar,
          "a non-string key beside the real ones is skipped");

    g_context = "fromParameters: host";
    CHECK(fromParameters(@{@"jl_slot" : @"bar"}) == HostSlot::Classic, "host absent");
    CHECK(fromParameters(@{@"instance_id" : @"main"}) == HostSlot::Classic, "instance_id only");
    CHECK(fromParameters(@{@"jl_host" : @"layout", @"jl_slot" : @"bar"}) == HostSlot::Classic, "another host");
    CHECK(fromParameters(@{@"jl_host" : @"SHELL", @"jl_slot" : @"bar"}) == HostSlot::Bar, "SHELL");
    CHECK(fromParameters(@{@"jl_host" : @"Shell"}) == HostSlot::Other, "Shell, slot absent");

    g_context = "fromParameters: slots";
    CHECK(shellSlot(@"bar") == HostSlot::Bar, "bar");
    CHECK(shellSlot(@"Bar") == HostSlot::Bar, "Bar");
    CHECK(shellSlot(@"top") == HostSlot::Top, "top");
    CHECK(shellSlot(@"TOP") == HostSlot::Top, "TOP");
    CHECK(shellSlot(@"pane") == HostSlot::Other, "pane");
    CHECK(shellSlot(@"page") == HostSlot::Other, "page");
    CHECK(shellSlot(@"sidebar") == HostSlot::Other, "sidebar");
    CHECK(shellSlot(@"inspector") == HostSlot::Other, "inspector");
    CHECK(shellSlot(@"transport") == HostSlot::Other, "transport");
    CHECK(shellSlot(@"unknown") == HostSlot::Other, "unknown");
    CHECK(shellSlot(@"bär") == HostSlot::Other, "non-ASCII is not folded");

    g_context = "fromParameters: layout";
    CHECK(layoutOf(nil) == Layout::Classic, "nil is classic");
    CHECK(layoutOf(@{@"jl_host" : @1, @"jl_slot" : @"bar"}) == Layout::Classic, "a number as host is classic");
    CHECK(layoutOf(@{@"jl_host" : @"shell", @"jl_slot" : @7}) == Layout::Classic,
          "a number as slot is classic");
    CHECK(layoutOf(@{@"jl_host" : @"shell", @"jl_slot" : @"bar"}) == Layout::Stacked, "bar is stacked");
    CHECK(layoutOf(@{@"jl_host" : @"shell", @"jl_slot" : @"top"}) == Layout::Stacked, "top is stacked");
    CHECK(layoutOf(@{@"jl_host" : @"shell", @"jl_slot" : @"page"}) == Layout::Classic, "page is classic");
}

void testStackedMeasurements() {
    g_context = "stacked measurements";
    CHECK_FLOAT_EQ(stacked::kGroupHeight, 52.0, "title 16 + gap 4 + controls 32");
    CHECK_FLOAT_EQ(stacked::kButtonsWidth, 134.0, "28 + 6 + 28 + 6 + 32 + 6 + 28");
    CHECK_FLOAT_EQ(kStackedFixedWidth, 238.0, "buttons 134 + 12 + 12 + volume 80");
    CHECK(stacked::kTitleHeight + stacked::kRowGap + stacked::kControlsRowHeight == stacked::kGroupHeight,
          "the rows make the group");
    CHECK(stacked::kPlayButtonSize <= stacked::kControlsRowHeight, "Play/Pause fits row 2");
    CHECK(stacked::kButtonSize <= stacked::kControlsRowHeight, "the other buttons fit row 2");
    CHECK(stacked::kVolumeHeight <= stacked::kControlsRowHeight, "the volume fits row 2");
    CHECK(jl::playback_controls::stepper::kMinWidth <= stacked::kVolumeWidth, "the stepper fits the volume's width");
    CHECK(jl::playback_controls::stepper::kButtonHeight <= stacked::kVolumeHeight,
          "the stepper's buttons fit the volume's height");

    g_context = "stacked measurements: JL Shell's slots";
    CHECK(kStackedFixedWidth <= kShellControlsWidth, "row 2's fixed part fits the 320 pt controls slot");
    CHECK_FLOAT_EQ(kShellControlsWidth - kStackedFixedWidth, 82.0, "the time label gets 82 pt there");
    CHECK(stacked::kGroupHeight <= kShellBarSlotHeight, "the group fits the bar's 60 pt slot");
    CHECK(stacked::kGroupHeight <= kShellTopSlotHeight, "the group fits the top band's 120 pt slot");
}

}  // namespace

int main() {
    @autoreleasepool {
        testParseMap();
        testLayoutForMap();
        testFromParameters();
        testStackedMeasurements();
    }
    TEST_MAIN_END();
}
