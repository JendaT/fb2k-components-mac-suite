//
//  SlotPresentationTests.cpp
//
//  JL Shell's parameters, from the map of strings to what the panel does in
//  that slot: jl_host absent, another host and any case of "shell", each
//  jl_slot, an unknown one, a missing one and the 0.2.0 spike's "transport".
//

#include "common/tests/Check.h"
#include "spectrogram/SlotPresentation.h"

using namespace jl;
using namespace jl::spectrogram;

TEST(theSlot) {
    CHECK_EQ(hostSlot({}), HostSlot::Classic);   // empty map is classic
    CHECK_EQ(hostSlot({{"jl_slot", "pane"}}), HostSlot::Classic);   // slot without host is classic
    CHECK_EQ(hostSlot({{"jl_host", "other"}, {"jl_slot", "pane"}}), HostSlot::Classic);   // another host is classic
    CHECK_EQ(hostSlot({{"jl_host", ""}, {"jl_slot", "pane"}}), HostSlot::Classic);   // empty host is classic
    CHECK_EQ(hostSlot({{"jl_host", "shells"}}), HostSlot::Classic);   // a longer host name is classic
    CHECK_EQ(hostSlot({{"jl_host", "shel"}}), HostSlot::Classic);   // a shorter host name is classic
    CHECK_EQ(hostSlot({{"JL_HOST", "shell"}, {"jl_slot", "pane"}}), HostSlot::Classic);   // keys match exactly
    CHECK_EQ(hostSlot({{"jl_host", "shell"}}), HostSlot::Other);   // shell without slot is other
    CHECK_EQ(hostSlot({{"jl_host", "SHELL"}, {"jl_slot", "Pane"}}), HostSlot::Pane);   // values ignore ASCII case
    CHECK_EQ(hostSlot({{"jl_host", "shell"}, {"JL_SLOT", "pane"}}), HostSlot::Other);   // slot key matches exactly
    CHECK_EQ(hostSlot({{"jl_host", "shell"}, {"jl_slot", "bar"}}), HostSlot::Bar);
    CHECK_EQ(hostSlot({{"jl_host", "shell"}, {"jl_slot", "top"}}), HostSlot::Top);
    CHECK_EQ(hostSlot({{"jl_host", "shell"}, {"jl_slot", "pane"}}), HostSlot::Pane);
    CHECK_EQ(hostSlot({{"jl_host", "shell"}, {"jl_slot", "page"}}), HostSlot::Page);
    CHECK_EQ(hostSlot({{"jl_host", "shell"}, {"jl_slot", "sidebar"}}), HostSlot::Sidebar);
    CHECK_EQ(hostSlot({{"jl_host", "shell"}, {"jl_slot", "inspector"}}), HostSlot::Inspector);
    CHECK_EQ(hostSlot({{"jl_host", "shell"}, {"jl_slot", "transport"}}), HostSlot::Other);   // transport has no alias
    CHECK_EQ(hostSlot({{"jl_host", "shell"}, {"jl_slot", "main"}}), HostSlot::Other);   // unknown slot is other
    CHECK_EQ(hostSlot({{"jl_host", "shell"}, {"jl_slot", ""}}), HostSlot::Other);   // empty slot is other
    CHECK_EQ(hostSlot({{"jl_host", "shell"}, {"jl_slot", "pane "}}), HostSlot::Other);   // no trimming
    CHECK_EQ(hostSlot({{"jl_host", "shell"}, {"jl_slot", "pan"}}), HostSlot::Other);   // a prefix is not a slot
    CHECK_EQ(hostSlot({{"jl_host", "shell"}, {"jl_slot", "pane"}, {"jl_bind", "active"}}), HostSlot::Pane);   // other keys are ignored
}

namespace {
void checkClassic(const SlotPresentation& p) {
    CHECK(!p.transparent);
    CHECK(p.honourColourPin);
    CHECK(p.requiredMinSize);
    CHECK_EQ(p.containerRadius, 6.0);
}

void checkShell(HostSlot slot) {
    const SlotPresentation p = presentationFor(slot);
    CHECK(inShell(slot));
    CHECK(p.transparent);
    CHECK(!p.honourColourPin);
    CHECK(!p.requiredMinSize);
    CHECK_EQ(p.containerRadius, 0.0);
}
}

TEST(presentation) {
    CHECK(!inShell(HostSlot::Classic));
    checkClassic(presentationFor(HostSlot::Classic));
    checkClassic(SlotPresentation{});
    for (const HostSlot slot : {HostSlot::Bar, HostSlot::Top, HostSlot::Pane, HostSlot::Page, HostSlot::Sidebar,
                                HostSlot::Inspector, HostSlot::Drawer, HostSlot::Other}) checkShell(slot);
}
