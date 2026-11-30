//
//  ShellHostParamsTests.mm
//  foo_jl_spectrogram_mac
//
//  The host parameters' parse (Core/ShellHostParams.h), both layers: parse()
//  on a std::map and fromParameters() on what foobar2000 hands instantiate.
//  What isn't a dictionary, keys and values that aren't strings (the parse
//  must not send UTF8String to a number), jl_host absent, another host and
//  any case of "shell", each jl_slot in any case, an unknown slot, a missing
//  one and the 0.2.0 spike's "transport". Then presentationFor row by row.
//  Compiled standalone (no SDK); gating phase of Scripts/build.sh. Copied
//  from Spectrum Analyzer's Tests/ShellHostParamsTests.mm.
//

#import <Foundation/Foundation.h>
#include "../src/Core/ShellHostParams.h"
#include "TestHarness.h"

#include <map>
#include <string>

using namespace spectrogram_host;

namespace {

HostSlot parseMap(std::map<std::string, std::string> m) { return parse(m); }

HostSlot shellSlot(NSString* slot) { return fromParameters(@{@"jl_host" : @"shell", @"jl_slot" : slot}); }

void testParseMap() {
    g_context = "parse";
    CHECK(parseMap({}) == HostSlot::Classic, "empty map is classic");
    CHECK(parseMap({{"jl_slot", "pane"}}) == HostSlot::Classic, "slot without host is classic");
    CHECK(parseMap({{"jl_host", "other"}, {"jl_slot", "pane"}}) == HostSlot::Classic, "another host is classic");
    CHECK(parseMap({{"jl_host", ""}, {"jl_slot", "pane"}}) == HostSlot::Classic, "empty host is classic");
    CHECK(parseMap({{"jl_host", "shells"}}) == HostSlot::Classic, "a longer host name is classic");
    CHECK(parseMap({{"jl_host", "shel"}}) == HostSlot::Classic, "a shorter host name is classic");
    CHECK(parseMap({{"JL_HOST", "shell"}, {"jl_slot", "pane"}}) == HostSlot::Classic, "keys match exactly");
    CHECK(parseMap({{"jl_host", "shell"}}) == HostSlot::Other, "shell without slot is other");
    CHECK(parseMap({{"jl_host", "SHELL"}, {"jl_slot", "Pane"}}) == HostSlot::Pane, "values ignore ASCII case");
    CHECK(parseMap({{"jl_host", "shell"}, {"JL_SLOT", "pane"}}) == HostSlot::Other, "slot key matches exactly");
    CHECK(parseMap({{"jl_host", "shell"}, {"jl_slot", "bar"}}) == HostSlot::Bar, "bar");
    CHECK(parseMap({{"jl_host", "shell"}, {"jl_slot", "top"}}) == HostSlot::Top, "top");
    CHECK(parseMap({{"jl_host", "shell"}, {"jl_slot", "pane"}}) == HostSlot::Pane, "pane");
    CHECK(parseMap({{"jl_host", "shell"}, {"jl_slot", "page"}}) == HostSlot::Page, "page");
    CHECK(parseMap({{"jl_host", "shell"}, {"jl_slot", "sidebar"}}) == HostSlot::Sidebar, "sidebar");
    CHECK(parseMap({{"jl_host", "shell"}, {"jl_slot", "inspector"}}) == HostSlot::Inspector, "inspector");
    CHECK(parseMap({{"jl_host", "shell"}, {"jl_slot", "transport"}}) == HostSlot::Other, "transport has no alias");
    CHECK(parseMap({{"jl_host", "shell"}, {"jl_slot", "main"}}) == HostSlot::Other, "unknown slot is other");
    CHECK(parseMap({{"jl_host", "shell"}, {"jl_slot", ""}}) == HostSlot::Other, "empty slot is other");
    CHECK(parseMap({{"jl_host", "shell"}, {"jl_slot", "pane "}}) == HostSlot::Other, "no trimming");
    CHECK(parseMap({{"jl_host", "shell"}, {"jl_slot", "pan"}}) == HostSlot::Other, "a prefix is not a slot");
    CHECK(parseMap({{"jl_host", "shell"}, {"jl_slot", "pane"}, {"jl_bind", "active"}}) == HostSlot::Pane,
          "other keys are ignored");
}

void testFromParameters() {
    g_context = "fromParameters: not a dictionary";
    CHECK(fromParameters(nil) == HostSlot::Classic, "nil");
    CHECK(fromParameters(@[ @"jl_host", @"shell" ]) == HostSlot::Classic, "an NSArray");
    CHECK(fromParameters(@"jl_host=shell") == HostSlot::Classic, "an NSString");
    CHECK(fromParameters(@{}) == HostSlot::Classic, "empty dictionary");

    g_context = "fromParameters: non-string keys and values";
    CHECK(fromParameters(@{@"jl_host" : @1}) == HostSlot::Classic, "a number as host is skipped");
    CHECK(fromParameters(@{@"jl_host" : [NSNull null]}) == HostSlot::Classic, "NSNull as host is skipped");
    CHECK(fromParameters(@{@"jl_host" : @"shell", @"jl_slot" : @2}) == HostSlot::Other,
          "a number as slot is skipped: shell, other slot");
    CHECK(fromParameters(@{@"jl_host" : @"shell", @"jl_slot" : @[ @"pane" ]}) == HostSlot::Other,
          "an array as slot is skipped");
    CHECK(fromParameters(@{@1 : @"shell", @"jl_slot" : @"pane"}) == HostSlot::Classic,
          "a number as key is skipped");
    CHECK(fromParameters(@{@"jl_host" : @"shell", @3 : @"pane", @"jl_slot" : @"page"}) == HostSlot::Page,
          "a non-string key beside the real ones is skipped");

    g_context = "fromParameters: host";
    CHECK(fromParameters(@{@"jl_slot" : @"pane"}) == HostSlot::Classic, "host absent");
    CHECK(fromParameters(@{@"jl_host" : @"layout", @"jl_slot" : @"pane"}) == HostSlot::Classic, "another host");
    CHECK(fromParameters(@{@"jl_host" : @"SHELL", @"jl_slot" : @"pane"}) == HostSlot::Pane, "SHELL");
    CHECK(fromParameters(@{@"jl_host" : @"Shell"}) == HostSlot::Other, "Shell, slot absent");

    g_context = "fromParameters: slots";
    CHECK(shellSlot(@"bar") == HostSlot::Bar, "bar");
    CHECK(shellSlot(@"top") == HostSlot::Top, "top");
    CHECK(shellSlot(@"pane") == HostSlot::Pane, "pane");
    CHECK(shellSlot(@"page") == HostSlot::Page, "page");
    CHECK(shellSlot(@"sidebar") == HostSlot::Sidebar, "sidebar");
    CHECK(shellSlot(@"inspector") == HostSlot::Inspector, "inspector");
    CHECK(shellSlot(@"INSPECTOR") == HostSlot::Inspector, "INSPECTOR");
    CHECK(shellSlot(@"transport") == HostSlot::Other, "transport");
    CHECK(shellSlot(@"unknown") == HostSlot::Other, "unknown");
    CHECK(shellSlot(@"páne") == HostSlot::Other, "non-ASCII is not folded");
}

void checkClassic(const SlotPresentation& p, const char* what) {
    g_context = what;
    CHECK(!p.transparent, "draws its own background");
    CHECK(p.honourColourPin, "honours Use: Light or Dark");
    CHECK(p.requiredMinSize, "keeps its minimum size");
    CHECK_FLOAT_EQ(p.containerRadius, 6.0, "6 pt corners");
}

void checkShell(HostSlot slot, const char* what) {
    g_context = what;
    const SlotPresentation p = presentationFor(slot);
    CHECK(inShell(slot), "in the shell");
    CHECK(p.transparent, "no panel background");
    CHECK(!p.honourColourPin, "follows the shell's appearance");
    CHECK(!p.requiredMinSize, "no Required minimum size");
    CHECK_FLOAT_EQ(p.containerRadius, 0.0, "no corner clip");
}

void testPresentation() {
    CHECK(!inShell(HostSlot::Classic), "classic is not in the shell");
    checkClassic(presentationFor(HostSlot::Classic), "presentation: classic");
    checkClassic(SlotPresentation{}, "presentation: defaults are classic");
    checkShell(HostSlot::Bar, "presentation: bar");
    checkShell(HostSlot::Top, "presentation: top");
    checkShell(HostSlot::Pane, "presentation: pane");
    checkShell(HostSlot::Page, "presentation: page");
    checkShell(HostSlot::Sidebar, "presentation: sidebar");
    checkShell(HostSlot::Inspector, "presentation: inspector");
    checkShell(HostSlot::Other, "presentation: other");
}

}  // namespace

int main() {
    @autoreleasepool {
        testParseMap();
        testFromParameters();
        testPresentation();
    }
    TEST_MAIN_END();
}
