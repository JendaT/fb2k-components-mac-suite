//
//  HostParametersTests.mm
//  foo_jl_spectrum_mac
//
//  What foobar2000 hands the panel at instantiate, from the dictionary to the
//  slot: not a dictionary, keys and values that aren't strings, another host,
//  and each slot. Compiled standalone (no SDK); gating phase of Scripts/build.sh.
//
// TEST_DEPS: ../../shared/mac/MacBridge.mm
// TEST_LIBS: -DJL_OBJC_PREFIX=foo_jl_spectrum -framework AppKit

#import "Bridge.h"
#include "common/tests/Check.h"
using jl::HostSlot;

namespace {
HostSlot fromParameters(id parameters) { return jl::hostSlot(jl::hostParameters(parameters)); }
HostSlot shellSlot(NSString* slot) { return fromParameters(@{@"jl_host" : @"shell", @"jl_slot" : slot}); }
}

TEST(slotFromTheHostsDictionary) {
    // Not a dictionary
    CHECK_EQ(fromParameters(nil), HostSlot::Classic);
    CHECK_EQ(fromParameters(@[ @"jl_host", @"shell" ]), HostSlot::Classic);
    CHECK_EQ(fromParameters(@"jl_host=shell"), HostSlot::Classic);
    CHECK_EQ(fromParameters(@{}), HostSlot::Classic);

    // Non-string keys and values
    CHECK_EQ(fromParameters(@{@"jl_host" : @1}), HostSlot::Classic);   // a number as host is skipped
    CHECK_EQ(fromParameters(@{@"jl_host" : [NSNull null]}), HostSlot::Classic);   // NSNull as host is skipped
    CHECK_EQ(fromParameters(@{@"jl_host" : @"shell", @"jl_slot" : @2}), HostSlot::Other);   // a number as slot is skipped: shell, other slot
    CHECK_EQ(fromParameters(@{@"jl_host" : @"shell", @"jl_slot" : @[ @"pane" ]}), HostSlot::Other);   // an array as slot is skipped
    CHECK_EQ(fromParameters(@{@1 : @"shell", @"jl_slot" : @"pane"}), HostSlot::Classic);   // a number as key is skipped
    CHECK_EQ(fromParameters(@{@"jl_host" : @"shell", @3 : @"pane", @"jl_slot" : @"page"}), HostSlot::Page);   // a non-string key beside the real ones is skipped

    // Host
    CHECK_EQ(fromParameters(@{@"jl_slot" : @"pane"}), HostSlot::Classic);
    CHECK_EQ(fromParameters(@{@"jl_host" : @"layout", @"jl_slot" : @"pane"}), HostSlot::Classic);
    CHECK_EQ(fromParameters(@{@"jl_host" : @"SHELL", @"jl_slot" : @"pane"}), HostSlot::Pane);
    CHECK_EQ(fromParameters(@{@"jl_host" : @"Shell"}), HostSlot::Other);   // Shell, slot absent

    // Slots
    CHECK_EQ(shellSlot(@"bar"), HostSlot::Bar);
    CHECK_EQ(shellSlot(@"top"), HostSlot::Top);
    CHECK_EQ(shellSlot(@"pane"), HostSlot::Pane);
    CHECK_EQ(shellSlot(@"page"), HostSlot::Page);
    CHECK_EQ(shellSlot(@"sidebar"), HostSlot::Sidebar);
    CHECK_EQ(shellSlot(@"inspector"), HostSlot::Inspector);
    CHECK_EQ(shellSlot(@"INSPECTOR"), HostSlot::Inspector);
    CHECK_EQ(shellSlot(@"transport"), HostSlot::Other);
    CHECK_EQ(shellSlot(@"unknown"), HostSlot::Other);
    CHECK_EQ(shellSlot(@"páne"), HostSlot::Other);   // non-ASCII is not folded
}
