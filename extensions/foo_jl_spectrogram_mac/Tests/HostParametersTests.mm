//
//  HostParametersTests.mm
//  foo_jl_spectrogram_mac
//
//  The host slot from what foobar2000 hands instantiate: what isn't a
//  dictionary, keys and values that aren't strings, hosts and slots.
//

// TEST_DEPS: ../../shared/mac/MacBridge.mm

#include "common/tests/Check.h"
#import "Bridge.h"

__asm__(".linker_option \"-framework\", \"AppKit\"");

using jl::HostSlot;

namespace {
HostSlot slotOf(id parameters) { return jl::hostSlot(jl::hostParameters(parameters)); }
HostSlot shellSlot(NSString* slot) { return slotOf(@{@"jl_host" : @"shell", @"jl_slot" : slot}); }
}

TEST(whatInstantiateGets) {
    CHECK_EQ(slotOf(nil), HostSlot::Classic);
    CHECK_EQ(slotOf(@[ @"jl_host", @"shell" ]), HostSlot::Classic);
    CHECK_EQ(slotOf(@"jl_host=shell"), HostSlot::Classic);
    CHECK_EQ(slotOf(@{}), HostSlot::Classic);
    CHECK_EQ(slotOf(@{@"jl_host" : @1}), HostSlot::Classic);   // a number as host is skipped
    CHECK_EQ(slotOf(@{@"jl_host" : [NSNull null]}), HostSlot::Classic);   // NSNull as host is skipped
    CHECK_EQ(slotOf(@{@"jl_host" : @"shell", @"jl_slot" : @2}), HostSlot::Other);   // a number as slot is skipped: shell, other slot
    CHECK_EQ(slotOf(@{@"jl_host" : @"shell", @"jl_slot" : @[ @"pane" ]}), HostSlot::Other);   // an array as slot is skipped
    CHECK_EQ(slotOf(@{@1 : @"shell", @"jl_slot" : @"pane"}), HostSlot::Classic);   // a number as key is skipped
    CHECK_EQ(slotOf(@{@"jl_host" : @"shell", @3 : @"pane", @"jl_slot" : @"page"}), HostSlot::Page);   // a non-string key beside the real ones is skipped
    CHECK_EQ(slotOf(@{@"jl_slot" : @"pane"}), HostSlot::Classic);
    CHECK_EQ(slotOf(@{@"jl_host" : @"layout", @"jl_slot" : @"pane"}), HostSlot::Classic);
    CHECK_EQ(slotOf(@{@"jl_host" : @"SHELL", @"jl_slot" : @"pane"}), HostSlot::Pane);
    CHECK_EQ(slotOf(@{@"jl_host" : @"Shell"}), HostSlot::Other);   // Shell, slot absent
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
