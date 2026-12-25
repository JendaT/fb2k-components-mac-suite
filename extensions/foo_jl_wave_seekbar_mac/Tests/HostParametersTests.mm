//
//  HostParametersTests.mm
//  foo_jl_wave_seekbar_mac
//
//  The parameters foobar2000 hands the seekbar at instantiate, through the
//  shared bridge to core's slot: what isn't a dictionary, keys and values
//  that aren't strings (UTF8String must not be sent to a number), jl_host
//  absent, another host and any case of "shell", and each slot. How a slot
//  looks: core's SlotPresentationTests.
//
// TEST_DEPS: ../../shared/mac/MacBridge.mm
// TEST_LIBS: -framework Cocoa
//

#import <Foundation/Foundation.h>
#include "Bridge.h"
#include "TestHarness.h"

using jl::HostSlot;

namespace {

HostSlot fromHost(id parameters) { return jl::hostSlot(jl::hostParameters(parameters)); }
HostSlot shellSlot(NSString* slot) { return fromHost(@{@"jl_host" : @"shell", @"jl_slot" : slot}); }

void testFromHost() {
    g_context = "parameters: not a dictionary";
    CHECK(fromHost(nil) == HostSlot::Classic, "nil");
    CHECK(fromHost(@[ @"jl_host", @"shell" ]) == HostSlot::Classic, "an NSArray");
    CHECK(fromHost(@"jl_host=shell") == HostSlot::Classic, "an NSString");
    CHECK(fromHost(@{}) == HostSlot::Classic, "empty dictionary");

    g_context = "parameters: non-string keys and values";
    CHECK(fromHost(@{@"jl_host" : @1}) == HostSlot::Classic, "a number as host is skipped");
    CHECK(fromHost(@{@"jl_host" : [NSNull null]}) == HostSlot::Classic, "NSNull as host is skipped");
    CHECK(fromHost(@{@"jl_host" : @"shell", @"jl_slot" : @2}) == HostSlot::Other,
          "a number as slot is skipped: shell, other slot");
    CHECK(fromHost(@{@"jl_host" : @"shell", @"jl_slot" : @[ @"bar" ]}) == HostSlot::Other,
          "an array as slot is skipped");
    CHECK(fromHost(@{@1 : @"shell", @"jl_slot" : @"bar"}) == HostSlot::Classic, "a number as key is skipped");
    CHECK(fromHost(@{@"jl_host" : @"shell", @3 : @"bar", @"jl_slot" : @"top"}) == HostSlot::Top,
          "a non-string key beside the real ones is skipped");

    g_context = "parameters: host";
    CHECK(fromHost(@{@"jl_slot" : @"bar"}) == HostSlot::Classic, "host absent");
    CHECK(fromHost(@{@"jl_host" : @"layout", @"jl_slot" : @"bar"}) == HostSlot::Classic, "another host");
    CHECK(fromHost(@{@"jl_host" : @"SHELL", @"jl_slot" : @"bar"}) == HostSlot::Bar, "SHELL");
    CHECK(fromHost(@{@"jl_host" : @"Shell"}) == HostSlot::Other, "Shell, slot absent");

    g_context = "parameters: slots";
    CHECK(shellSlot(@"bar") == HostSlot::Bar, "bar");
    CHECK(shellSlot(@"BAR") == HostSlot::Bar, "BAR");
    CHECK(shellSlot(@"top") == HostSlot::Top, "top");
    CHECK(shellSlot(@"Top") == HostSlot::Top, "Top");
    CHECK(shellSlot(@"pane") == HostSlot::Pane, "pane");
    CHECK(shellSlot(@"page") == HostSlot::Page, "page");
    CHECK(shellSlot(@"sidebar") == HostSlot::Sidebar, "sidebar");
    CHECK(shellSlot(@"inspector") == HostSlot::Inspector, "inspector");
    CHECK(shellSlot(@"transport") == HostSlot::Other, "transport");
    CHECK(shellSlot(@"unknown") == HostSlot::Other, "unknown");
    CHECK(shellSlot(@"tóp") == HostSlot::Other, "non-ASCII is not folded");
}

}  // namespace

int main() {
    @autoreleasepool {
        testFromHost();
    }
    TEST_MAIN_END();
}
