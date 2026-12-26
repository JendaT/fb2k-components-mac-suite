//
//  ShellHostParamsTests.mm
//  foo_jl_playback_controls_ext
//
//  Which panel it is and what it shows at first, by what foobar2000 hands
//  instantiate: something that isn't a dictionary, keys and values that aren't
//  strings, and the dictionaries of JL Shell. The words themselves are tested in
//  core.
//
// TEST_DEPS: ../../shared/mac/MacBridge.mm
// TEST_LIBS: -framework Cocoa -DJL_OBJC_PREFIX=playback_controls_tests

#import <Foundation/Foundation.h>
#include "Bridge.h"
#include "playback_controls/ArrangementStore.h"
#include "TestHarness.h"

using jl::HostSlot;
using namespace jl::playback_controls;

namespace {

HostSlot fromParameters(id params) { return jl::hostSlot(jl::hostParameters(params)); }

HostSlot shellSlot(NSString* slot) { return fromParameters(@{@"jl_host" : @"shell", @"jl_slot" : slot}); }

std::string panelOf(id params) { return PanelKey::of(jl::hostParameters(params)).text; }

std::string shownAtFirst(id params) { return defaultFor(PanelKey::of(jl::hostParameters(params)).slot()).id; }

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

    g_context = "the panel";
    CHECK(panelOf(nil) == "main", "nil");
    CHECK(panelOf(@{@"instance_id" : @"controls-2"}) == "id.controls-2", "an id from the layout");
    CHECK(panelOf(@{@"instance_id" : @""}) == "main", "an empty id is none");
    CHECK(panelOf(@{@"instance_id" : @2}) == "main", "a number as id is skipped");
    CHECK(panelOf(@{@"jl_host" : @1, @"jl_slot" : @"bar"}) == "main", "a number as host");
    CHECK(panelOf(@{@"jl_host" : @"shell", @"jl_slot" : @7}) == "shell.other", "a number as slot");
    CHECK(panelOf(@{@"jl_host" : @"shell", @"jl_slot" : @"bar", @"instance_id" : @"a"}) == "shell.bar", "the slot counts before the id");

    g_context = "what shows at first";
    CHECK(shownAtFirst(nil) == kClassicId, "nil");
    CHECK(shownAtFirst(@{@"jl_host" : @1, @"jl_slot" : @"bar"}) == kClassicId, "a number as host");
    CHECK(shownAtFirst(@{@"jl_host" : @"shell", @"jl_slot" : @7}) == kClassicId, "a number as slot");
    CHECK(shownAtFirst(@{@"jl_host" : @"shell", @"jl_slot" : @"bar"}) == kPlayerBarId, "bar");
    CHECK(shownAtFirst(@{@"jl_host" : @"shell", @"jl_slot" : @"top"}) == kPlayerBarId, "top");
    CHECK(shownAtFirst(@{@"jl_host" : @"shell", @"jl_slot" : @"page"}) == kClassicId, "page");
}

}  // namespace

int main() {
    @autoreleasepool {
        testFromParameters();
    }
    TEST_MAIN_END();
}
