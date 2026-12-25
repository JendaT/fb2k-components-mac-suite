//
//  ShellHostParamsTests.mm
//  foo_jl_album_art_mac
//
//  The host's parameters from what foobar2000 hands instantiate (shared/mac's
//  hostParameters) to the slot: what isn't a dictionary, keys and values that
//  aren't strings, and Album Art's own layout parameters beside the host's. The
//  slots themselves are in core/album_art/tests/HeroSlotsTests.cpp.
//  Compiled standalone (no SDK); gating phase of Scripts/build.sh.
//

#import "TestHarness.h"
#include "Bridge.h"

using jl::HostSlot;

namespace {

HostSlot fromParameters(id params) { return jl::hostSlot(jl::hostParameters(params)); }

HostSlot shellSlot(NSString *slot) { return fromParameters(@{@"jl_host" : @"shell", @"jl_slot" : slot}); }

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

}  // namespace

int main(void) {
    @autoreleasepool {
        testFromParameters();
    }
    return test_summary("ShellHostParamsTests");
}
