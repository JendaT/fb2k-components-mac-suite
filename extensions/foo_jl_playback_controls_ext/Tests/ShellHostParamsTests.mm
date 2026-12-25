//
//  ShellHostParamsTests.mm
//  foo_jl_playback_controls_ext
//
//  The layout by what foobar2000 hands instantiate: something that isn't a
//  dictionary, keys and values that aren't strings, and the dictionaries of
//  JL Shell. The words themselves are tested in core.
//
// TEST_DEPS: ../../shared/mac/MacBridge.mm
// TEST_LIBS: -framework Cocoa -DJL_OBJC_PREFIX=playback_controls_tests

#import <Foundation/Foundation.h>
#include "Bridge.h"
#include "playback_controls/StackedLayout.h"
#include "TestHarness.h"

using jl::HostSlot;
using jl::playback_controls::Layout;

namespace {

HostSlot fromParameters(id params) { return jl::hostSlot(jl::hostParameters(params)); }

HostSlot shellSlot(NSString* slot) { return fromParameters(@{@"jl_host" : @"shell", @"jl_slot" : slot}); }

Layout layoutOf(id params) { return jl::playback_controls::layoutFor(fromParameters(params)); }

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
    CHECK(shellSlot(@"pane") == HostSlot::Pane, "pane");
    CHECK(shellSlot(@"page") == HostSlot::Page, "page");
    CHECK(shellSlot(@"sidebar") == HostSlot::Sidebar, "sidebar");
    CHECK(shellSlot(@"inspector") == HostSlot::Inspector, "inspector");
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

}  // namespace

int main() {
    @autoreleasepool {
        testFromParameters();
    }
    TEST_MAIN_END();
}
