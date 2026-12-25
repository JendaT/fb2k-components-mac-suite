//
//  ShellHostParamsTests.mm
//  foo_jl_wave_seekbar_mac
//
//  The host parameters' parse (Core/ShellHostParams.h), both layers: parse()
//  on a std::map and fromParameters() on what foobar2000 hands instantiate.
//  What isn't a dictionary, keys and values that aren't strings (the parse
//  must not send UTF8String to a number), jl_host absent, another host and
//  any case of "shell", bar and top in any case, the other slots, an unknown
//  slot, a missing one and the 0.2.0 spike's "transport". Then presentationFor
//  row by row, and resolve().
//  Compiled standalone (no SDK); gating phase of Scripts/build.sh.
//

#import <Foundation/Foundation.h>
#include "../src/Core/ShellHostParams.h"
#include "TestHarness.h"

#include <map>
#include <string>

using namespace waveseek_host;

namespace {

HostSlot parseMap(std::map<std::string, std::string> m) { return parse(m); }

HostSlot shellSlot(NSString* slot) { return fromParameters(@{@"jl_host" : @"shell", @"jl_slot" : slot}); }

void testParseMap() {
    g_context = "parse";
    CHECK(parseMap({}) == HostSlot::Classic, "empty map is classic");
    CHECK(parseMap({{"jl_slot", "bar"}}) == HostSlot::Classic, "slot without host is classic");
    CHECK(parseMap({{"jl_host", "other"}, {"jl_slot", "bar"}}) == HostSlot::Classic, "another host is classic");
    CHECK(parseMap({{"jl_host", ""}, {"jl_slot", "bar"}}) == HostSlot::Classic, "empty host is classic");
    CHECK(parseMap({{"jl_host", "shells"}}) == HostSlot::Classic, "a longer host name is classic");
    CHECK(parseMap({{"jl_host", "shel"}}) == HostSlot::Classic, "a shorter host name is classic");
    CHECK(parseMap({{"JL_HOST", "shell"}, {"jl_slot", "bar"}}) == HostSlot::Classic, "keys match exactly");
    CHECK(parseMap({{"jl_host", "shell"}}) == HostSlot::ShellOther, "shell without slot is other");
    CHECK(parseMap({{"jl_host", "SHELL"}, {"jl_slot", "Bar"}}) == HostSlot::ShellBar, "values ignore ASCII case");
    CHECK(parseMap({{"jl_host", "shell"}, {"JL_SLOT", "bar"}}) == HostSlot::ShellOther, "slot key matches exactly");
    CHECK(parseMap({{"jl_host", "shell"}, {"jl_slot", "bar"}}) == HostSlot::ShellBar, "bar");
    CHECK(parseMap({{"jl_host", "shell"}, {"jl_slot", "top"}}) == HostSlot::ShellTop, "top");
    CHECK(parseMap({{"jl_host", "shell"}, {"jl_slot", "TOP"}}) == HostSlot::ShellTop, "TOP");
    CHECK(parseMap({{"jl_host", "shell"}, {"jl_slot", "pane"}}) == HostSlot::ShellOther, "pane is other");
    CHECK(parseMap({{"jl_host", "shell"}, {"jl_slot", "page"}}) == HostSlot::ShellOther, "page is other");
    CHECK(parseMap({{"jl_host", "shell"}, {"jl_slot", "sidebar"}}) == HostSlot::ShellOther, "sidebar is other");
    CHECK(parseMap({{"jl_host", "shell"}, {"jl_slot", "inspector"}}) == HostSlot::ShellOther, "inspector is other");
    CHECK(parseMap({{"jl_host", "shell"}, {"jl_slot", "transport"}}) == HostSlot::ShellOther, "transport has no alias");
    CHECK(parseMap({{"jl_host", "shell"}, {"jl_slot", "main"}}) == HostSlot::ShellOther, "unknown slot is other");
    CHECK(parseMap({{"jl_host", "shell"}, {"jl_slot", ""}}) == HostSlot::ShellOther, "empty slot is other");
    CHECK(parseMap({{"jl_host", "shell"}, {"jl_slot", "bar "}}) == HostSlot::ShellOther, "no trimming");
    CHECK(parseMap({{"jl_host", "shell"}, {"jl_slot", "ba"}}) == HostSlot::ShellOther, "a prefix is not a slot");
    CHECK(parseMap({{"jl_host", "shell"}, {"jl_slot", "bars"}}) == HostSlot::ShellOther, "a longer word is not a slot");
    CHECK(parseMap({{"jl_host", "shell"}, {"jl_slot", "top"}, {"jl_bind", "active"}}) == HostSlot::ShellTop,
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
    CHECK(fromParameters(@{@"jl_host" : @"shell", @"jl_slot" : @2}) == HostSlot::ShellOther,
          "a number as slot is skipped: shell, other slot");
    CHECK(fromParameters(@{@"jl_host" : @"shell", @"jl_slot" : @[ @"bar" ]}) == HostSlot::ShellOther,
          "an array as slot is skipped");
    CHECK(fromParameters(@{@1 : @"shell", @"jl_slot" : @"bar"}) == HostSlot::Classic, "a number as key is skipped");
    CHECK(fromParameters(@{@"jl_host" : @"shell", @3 : @"bar", @"jl_slot" : @"top"}) == HostSlot::ShellTop,
          "a non-string key beside the real ones is skipped");

    g_context = "fromParameters: host";
    CHECK(fromParameters(@{@"jl_slot" : @"bar"}) == HostSlot::Classic, "host absent");
    CHECK(fromParameters(@{@"jl_host" : @"layout", @"jl_slot" : @"bar"}) == HostSlot::Classic, "another host");
    CHECK(fromParameters(@{@"jl_host" : @"SHELL", @"jl_slot" : @"bar"}) == HostSlot::ShellBar, "SHELL");
    CHECK(fromParameters(@{@"jl_host" : @"Shell"}) == HostSlot::ShellOther, "Shell, slot absent");

    g_context = "fromParameters: slots";
    CHECK(shellSlot(@"bar") == HostSlot::ShellBar, "bar");
    CHECK(shellSlot(@"BAR") == HostSlot::ShellBar, "BAR");
    CHECK(shellSlot(@"top") == HostSlot::ShellTop, "top");
    CHECK(shellSlot(@"Top") == HostSlot::ShellTop, "Top");
    CHECK(shellSlot(@"pane") == HostSlot::ShellOther, "pane");
    CHECK(shellSlot(@"page") == HostSlot::ShellOther, "page");
    CHECK(shellSlot(@"sidebar") == HostSlot::ShellOther, "sidebar");
    CHECK(shellSlot(@"inspector") == HostSlot::ShellOther, "inspector");
    CHECK(shellSlot(@"transport") == HostSlot::ShellOther, "transport");
    CHECK(shellSlot(@"unknown") == HostSlot::ShellOther, "unknown");
    CHECK(shellSlot(@"tóp") == HostSlot::ShellOther, "non-ASCII is not folded");
}

// The parts every shell slot shares (G1, G2)
void checkShellCommon(const SlotPresentation& p) {
    CHECK(p.transparent, "no background fill");
    CHECK(!p.ownBlur, "no blur of its own");
    CHECK(!p.honourLocks, "size locks ignored");
    CHECK(!p.requiredMinSize, "no Required minimum size");
    CHECK(!p.showLockItems, "lock items hidden");
    CHECK(p.colourPin == ColourPin::Ignore, "follows the window's appearance");
    CHECK_FLOAT_EQ(p.containerRadius, 0.0, "no corner clip");
}

void testPresentation() {
    g_context = "presentation: classic";
    CHECK(!inShell(HostSlot::Classic), "classic is not in the shell");
    for (const SlotPresentation& p : {presentationFor(HostSlot::Classic), SlotPresentation{}}) {
        CHECK(!p.transparent, "draws its own background");
        CHECK(p.ownBlur, "the Glass setting's blur");
        CHECK(p.honourLocks, "size locks apply");
        CHECK(p.requiredMinSize, "keeps its minimum size");
        CHECK(p.showLockItems, "lock items shown");
        CHECK(p.colourPin == ColourPin::Honour, "honours Use: Light or Dark");
        CHECK_FLOAT_EQ(p.containerRadius, 6.0, "6 pt corners");
        CHECK(p.ruler == Tri::Follow, "ruler follows the setting");
        CHECK(p.gutter == Tri::Follow, "gutter follows the setting");
        CHECK(p.margins == Tri::Follow, "margins as before");
        CHECK(p.wheel == Wheel::Follow, "wheel zooms");
    }

    g_context = "presentation: bar";
    {
        const SlotPresentation p = presentationFor(HostSlot::ShellBar);
        CHECK(inShell(HostSlot::ShellBar), "in the shell");
        checkShellCommon(p);
        CHECK(p.ruler == Tri::ForceOff, "no ruler");
        CHECK(p.gutter == Tri::ForceOff, "no level gutter");
        CHECK(p.margins == Tri::ForceOff, "no margins: the waveform fills the height");
        CHECK(p.wheel == Wheel::Ignore, "the wheel goes to the host");
    }

    g_context = "presentation: top";
    {
        const SlotPresentation p = presentationFor(HostSlot::ShellTop);
        CHECK(inShell(HostSlot::ShellTop), "in the shell");
        checkShellCommon(p);
        CHECK(p.ruler == Tri::ForceOn, "ruler on");
        CHECK(p.gutter == Tri::Follow, "gutter follows the setting");
        CHECK(p.margins == Tri::Follow, "margins as before");
        CHECK(p.wheel == Wheel::Follow, "wheel zooms");
    }

    g_context = "presentation: other";
    {
        const SlotPresentation p = presentationFor(HostSlot::ShellOther);
        CHECK(inShell(HostSlot::ShellOther), "in the shell");
        checkShellCommon(p);
        CHECK(p.ruler == Tri::Follow, "ruler follows the setting");
        CHECK(p.gutter == Tri::Follow, "gutter follows the setting");
        CHECK(p.margins == Tri::Follow, "margins as before");
        CHECK(p.wheel == Wheel::Follow, "wheel zooms");
    }

    g_context = "presentation: through the parse";
    CHECK(presentationFor(shellSlot(@"transport")).ruler == Tri::Follow, "0.2.0's transport gets the generic shell");
    CHECK(presentationFor(shellSlot(@"transport")).transparent, "and is transparent");
    CHECK(!presentationFor(fromParameters(nil)).transparent, "no parameters: classic");
}

void testResolve() {
    g_context = "resolve";
    CHECK(resolve(Tri::Follow, true), "follow: on stays on");
    CHECK(!resolve(Tri::Follow, false), "follow: off stays off");
    CHECK(resolve(Tri::ForceOn, false), "force on over off");
    CHECK(resolve(Tri::ForceOn, true), "force on over on");
    CHECK(!resolve(Tri::ForceOff, true), "force off over on");
    CHECK(!resolve(Tri::ForceOff, false), "force off over off");
}

}  // namespace

int main() {
    @autoreleasepool {
        testParseMap();
        testFromParameters();
        testPresentation();
        testResolve();
    }
    TEST_MAIN_END();
}
