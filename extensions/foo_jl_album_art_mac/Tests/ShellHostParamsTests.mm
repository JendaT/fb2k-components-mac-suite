//
//  ShellHostParamsTests.mm
//  foo_jl_album_art_mac
//
//  The host parameters' parse (Core/ShellHostParams.h), both layers: parse()
//  on a std::map and fromParameters() on what foobar2000 hands instantiate.
//  Spectrum's cases (what isn't a dictionary, keys and values that aren't
//  strings, jl_host absent, another host and any case of "shell", each slot in
//  any case, an unknown slot, a missing one and the 0.2.0 spike's "transport"),
//  plus the drawer slot, Album Art's own layout parameters beside the host's,
//  inShell and contextName for every slot.
//  Compiled standalone (no SDK); gating phase of Scripts/build.sh.
//

#import "TestHarness.h"
#include "../src/Core/ShellHostParams.h"

#include <cstring>
#include <map>
#include <string>

using namespace albumart_host;

namespace {

HostSlot parseMap(std::map<std::string, std::string> m) { return parse(m); }

HostSlot shellSlot(NSString *slot) { return fromParameters(@{@"jl_host" : @"shell", @"jl_slot" : slot}); }

bool nameIs(HostSlot slot, const char *expected) { return std::strcmp(contextName(slot), expected) == 0; }

void testParseMap() {
    TEST_CONTEXT("parse");
    CHECK_TRUE(parseMap({}) == HostSlot::Classic, "empty map is classic");
    CHECK_TRUE(parseMap({{"jl_slot", "pane"}}) == HostSlot::Classic, "slot without host is classic");
    CHECK_TRUE(parseMap({{"jl_host", "other"}, {"jl_slot", "pane"}}) == HostSlot::Classic, "another host is classic");
    CHECK_TRUE(parseMap({{"jl_host", ""}, {"jl_slot", "pane"}}) == HostSlot::Classic, "empty host is classic");
    CHECK_TRUE(parseMap({{"jl_host", "shells"}}) == HostSlot::Classic, "a longer host name is classic");
    CHECK_TRUE(parseMap({{"jl_host", "shel"}}) == HostSlot::Classic, "a shorter host name is classic");
    CHECK_TRUE(parseMap({{"JL_HOST", "shell"}, {"jl_slot", "pane"}}) == HostSlot::Classic, "keys match exactly");
    CHECK_TRUE(parseMap({{"jl_host", "shell"}}) == HostSlot::Other, "shell without slot is other");
    CHECK_TRUE(parseMap({{"jl_host", "SHELL"}, {"jl_slot", "Pane"}}) == HostSlot::Pane, "values ignore ASCII case");
    CHECK_TRUE(parseMap({{"jl_host", "shell"}, {"JL_SLOT", "pane"}}) == HostSlot::Other, "slot key matches exactly");
    CHECK_TRUE(parseMap({{"jl_host", "shell"}, {"jl_slot", "bar"}}) == HostSlot::Bar, "bar");
    CHECK_TRUE(parseMap({{"jl_host", "shell"}, {"jl_slot", "top"}}) == HostSlot::Top, "top");
    CHECK_TRUE(parseMap({{"jl_host", "shell"}, {"jl_slot", "pane"}}) == HostSlot::Pane, "pane");
    CHECK_TRUE(parseMap({{"jl_host", "shell"}, {"jl_slot", "page"}}) == HostSlot::Page, "page");
    CHECK_TRUE(parseMap({{"jl_host", "shell"}, {"jl_slot", "sidebar"}}) == HostSlot::Sidebar, "sidebar");
    CHECK_TRUE(parseMap({{"jl_host", "shell"}, {"jl_slot", "inspector"}}) == HostSlot::Inspector, "inspector");
    CHECK_TRUE(parseMap({{"jl_host", "shell"}, {"jl_slot", "drawer"}}) == HostSlot::Drawer, "drawer");
    CHECK_TRUE(parseMap({{"jl_host", "shell"}, {"jl_slot", "transport"}}) == HostSlot::Other, "transport has no alias");
    CHECK_TRUE(parseMap({{"jl_host", "shell"}, {"jl_slot", "main"}}) == HostSlot::Other, "unknown slot is other");
    CHECK_TRUE(parseMap({{"jl_host", "shell"}, {"jl_slot", ""}}) == HostSlot::Other, "empty slot is other");
    CHECK_TRUE(parseMap({{"jl_host", "shell"}, {"jl_slot", "pane "}}) == HostSlot::Other, "no trimming");
    CHECK_TRUE(parseMap({{"jl_host", "shell"}, {"jl_slot", "pan"}}) == HostSlot::Other, "a prefix is not a slot");
    CHECK_TRUE(parseMap({{"jl_host", "shell"}, {"jl_slot", "drawers"}}) == HostSlot::Other, "a longer name is not a slot");
    CHECK_TRUE(parseMap({{"jl_host", "shell"}, {"jl_slot", "pane"}, {"jl_bind", "active"}}) == HostSlot::Pane,
               "other keys are ignored");
}

void testFromParameters() {
    TEST_CONTEXT("fromParameters: not a dictionary");
    CHECK_TRUE(fromParameters(nil) == HostSlot::Classic, "nil");
    CHECK_TRUE(fromParameters(@[ @"jl_host", @"shell" ]) == HostSlot::Classic, "an NSArray");
    CHECK_TRUE(fromParameters(@"jl_host=shell") == HostSlot::Classic, "an NSString");
    CHECK_TRUE(fromParameters(@{}) == HostSlot::Classic, "empty dictionary");

    TEST_CONTEXT("fromParameters: non-string keys and values");
    CHECK_TRUE(fromParameters(@{@"jl_host" : @1}) == HostSlot::Classic, "a number as host is skipped");
    CHECK_TRUE(fromParameters(@{@"jl_host" : [NSNull null]}) == HostSlot::Classic, "NSNull as host is skipped");
    CHECK_TRUE(fromParameters(@{@"jl_host" : @"shell", @"jl_slot" : @2}) == HostSlot::Other,
               "a number as slot is skipped: shell, other slot");
    CHECK_TRUE(fromParameters(@{@"jl_host" : @"shell", @"jl_slot" : @[ @"pane" ]}) == HostSlot::Other,
               "an array as slot is skipped");
    CHECK_TRUE(fromParameters(@{@"jl_host" : @"shell", @"jl_slot" : [NSNull null]}) == HostSlot::Other,
               "NSNull as slot is skipped");
    CHECK_TRUE(fromParameters(@{@1 : @"shell", @"jl_slot" : @"pane"}) == HostSlot::Classic,
               "a number as key is skipped");
    CHECK_TRUE(fromParameters(@{@"jl_host" : @"shell", @3 : @"pane", @"jl_slot" : @"page"}) == HostSlot::Page,
               "a non-string key beside the real ones is skipped");

    TEST_CONTEXT("fromParameters: host");
    CHECK_TRUE(fromParameters(@{@"jl_slot" : @"pane"}) == HostSlot::Classic, "host absent");
    CHECK_TRUE(fromParameters(@{@"jl_host" : @"layout", @"jl_slot" : @"pane"}) == HostSlot::Classic, "another host");
    CHECK_TRUE(fromParameters(@{@"jl_host" : @"SHELL", @"jl_slot" : @"pane"}) == HostSlot::Pane, "SHELL");
    CHECK_TRUE(fromParameters(@{@"jl_host" : @"Shell"}) == HostSlot::Other, "Shell, slot absent");

    TEST_CONTEXT("fromParameters: slots");
    CHECK_TRUE(shellSlot(@"bar") == HostSlot::Bar, "bar");
    CHECK_TRUE(shellSlot(@"top") == HostSlot::Top, "top");
    CHECK_TRUE(shellSlot(@"pane") == HostSlot::Pane, "pane");
    CHECK_TRUE(shellSlot(@"page") == HostSlot::Page, "page");
    CHECK_TRUE(shellSlot(@"sidebar") == HostSlot::Sidebar, "sidebar");
    CHECK_TRUE(shellSlot(@"inspector") == HostSlot::Inspector, "inspector");
    CHECK_TRUE(shellSlot(@"drawer") == HostSlot::Drawer, "drawer");
    CHECK_TRUE(shellSlot(@"INSPECTOR") == HostSlot::Inspector, "INSPECTOR");
    CHECK_TRUE(shellSlot(@"Drawer") == HostSlot::Drawer, "Drawer");
    CHECK_TRUE(shellSlot(@"pAgE") == HostSlot::Page, "mixed case");
    CHECK_TRUE(shellSlot(@"transport") == HostSlot::Other, "transport");
    CHECK_TRUE(shellSlot(@"unknown") == HostSlot::Other, "unknown");
    CHECK_TRUE(shellSlot(@"páne") == HostSlot::Other, "non-ASCII is not folded");

    TEST_CONTEXT("fromParameters: beside the layout parameters");
    CHECK_TRUE(fromParameters(@{@"type" : @"back", @"square" : @""}) == HostSlot::Classic,
               "layout parameters alone are classic");
    CHECK_TRUE(fromParameters(@{@"jl_host" : @"shell", @"jl_slot" : @"page", @"type" : @"disc"}) == HostSlot::Page,
               "a layout parameter beside the host's is ignored here");
    CHECK_TRUE(fromParameters(@{@"jl_host" : @"shell", @"jl_slot" : @"page", @"type" : @5}) == HostSlot::Page,
               "a non-string layout parameter is skipped");
}

void testInShell() {
    TEST_CONTEXT("inShell");
    CHECK_FALSE(inShell(HostSlot::Classic), "classic is not in the shell");
    CHECK_TRUE(inShell(HostSlot::Bar), "bar");
    CHECK_TRUE(inShell(HostSlot::Top), "top");
    CHECK_TRUE(inShell(HostSlot::Pane), "pane");
    CHECK_TRUE(inShell(HostSlot::Page), "page");
    CHECK_TRUE(inShell(HostSlot::Sidebar), "sidebar");
    CHECK_TRUE(inShell(HostSlot::Inspector), "inspector");
    CHECK_TRUE(inShell(HostSlot::Drawer), "drawer");
    CHECK_TRUE(inShell(HostSlot::Other), "other");
}

void testContextName() {
    TEST_CONTEXT("contextName");
    CHECK_TRUE(nameIs(HostSlot::Classic, "layout"), "classic is layout");
    CHECK_TRUE(nameIs(HostSlot::Bar, "bar"), "bar");
    CHECK_TRUE(nameIs(HostSlot::Top, "top"), "top");
    CHECK_TRUE(nameIs(HostSlot::Pane, "pane"), "pane");
    CHECK_TRUE(nameIs(HostSlot::Page, "page"), "page");
    CHECK_TRUE(nameIs(HostSlot::Sidebar, "sidebar"), "sidebar");
    CHECK_TRUE(nameIs(HostSlot::Inspector, "inspector"), "inspector");
    CHECK_TRUE(nameIs(HostSlot::Drawer, "drawer"), "drawer");
    CHECK_TRUE(nameIs(HostSlot::Other, "shell"), "other is shell");

    // Each slot the shell names round-trips through its own name
    const HostSlot named[] = {HostSlot::Bar,     HostSlot::Top,       HostSlot::Pane,  HostSlot::Page,
                              HostSlot::Sidebar, HostSlot::Inspector, HostSlot::Drawer};
    for (HostSlot slot : named) {
        CHECK_TRUE(parseMap({{"jl_host", "shell"}, {"jl_slot", contextName(slot)}}) == slot, contextName(slot));
    }
}

}  // namespace

int main(void) {
    @autoreleasepool {
        testParseMap();
        testFromParameters();
        testInShell();
        testContextName();
    }
    return test_summary("ShellHostParamsTests");
}
