//
//  HeroSlotsTests.cpp
//
//  What a panel makes of the slot JL Shell put it in: the slots as this
//  component has always read them (common/Host.h), their names in the settings
//  keys, the stored key for each, and the track rule for each (Classic always
//  selection first; Hero on the page follows playback, D406).
//

#include "album_art/HeroSettings.h"
#include "common/tests/Check.h"

#include <cstring>

using namespace jl::album_art;
using jl::hostSlot;
using jl::HostSlot;
using jl::inShell;

namespace {

bool nameIs(HostSlot slot, const char* expected) { return std::strcmp(slotName(slot), expected) == 0; }

TEST(slots) {
    CHECK(hostSlot({}) == HostSlot::Classic);  // empty map is classic
    CHECK(hostSlot({{"jl_slot", "pane"}}) == HostSlot::Classic);  // slot without host is classic
    CHECK(hostSlot({{"jl_host", "other"}, {"jl_slot", "pane"}}) == HostSlot::Classic);  // another host is classic
    CHECK(hostSlot({{"jl_host", ""}, {"jl_slot", "pane"}}) == HostSlot::Classic);  // empty host is classic
    CHECK(hostSlot({{"jl_host", "shells"}}) == HostSlot::Classic);  // a longer host name is classic
    CHECK(hostSlot({{"jl_host", "shel"}}) == HostSlot::Classic);  // a shorter host name is classic
    CHECK(hostSlot({{"JL_HOST", "shell"}, {"jl_slot", "pane"}}) == HostSlot::Classic);  // keys match exactly
    CHECK(hostSlot({{"jl_host", "shell"}}) == HostSlot::Other);  // shell without slot is other
    CHECK(hostSlot({{"jl_host", "SHELL"}, {"jl_slot", "Pane"}}) == HostSlot::Pane);  // values ignore ASCII case
    CHECK(hostSlot({{"jl_host", "shell"}, {"JL_SLOT", "pane"}}) == HostSlot::Other);  // slot key matches exactly
    CHECK(hostSlot({{"jl_host", "shell"}, {"jl_slot", "bar"}}) == HostSlot::Bar);
    CHECK(hostSlot({{"jl_host", "shell"}, {"jl_slot", "top"}}) == HostSlot::Top);
    CHECK(hostSlot({{"jl_host", "shell"}, {"jl_slot", "pane"}}) == HostSlot::Pane);
    CHECK(hostSlot({{"jl_host", "shell"}, {"jl_slot", "page"}}) == HostSlot::Page);
    CHECK(hostSlot({{"jl_host", "shell"}, {"jl_slot", "sidebar"}}) == HostSlot::Sidebar);
    CHECK(hostSlot({{"jl_host", "shell"}, {"jl_slot", "inspector"}}) == HostSlot::Inspector);
    CHECK(hostSlot({{"jl_host", "shell"}, {"jl_slot", "drawer"}}) == HostSlot::Drawer);
    CHECK(hostSlot({{"jl_host", "shell"}, {"jl_slot", "transport"}}) == HostSlot::Other);  // transport has no alias
    CHECK(hostSlot({{"jl_host", "shell"}, {"jl_slot", "main"}}) == HostSlot::Other);  // unknown slot is other
    CHECK(hostSlot({{"jl_host", "shell"}, {"jl_slot", ""}}) == HostSlot::Other);  // empty slot is other
    CHECK(hostSlot({{"jl_host", "shell"}, {"jl_slot", "pane "}}) == HostSlot::Other);  // no trimming
    CHECK(hostSlot({{"jl_host", "shell"}, {"jl_slot", "pan"}}) == HostSlot::Other);  // a prefix is not a slot
    CHECK(hostSlot({{"jl_host", "shell"}, {"jl_slot", "drawers"}}) == HostSlot::Other);  // a longer name is not a slot
    CHECK(hostSlot({{"jl_host", "shell"}, {"jl_slot", "pane"}, {"jl_bind", "active"}}) == HostSlot::Pane);  // other keys are ignored
}

TEST(insideTheShell) {
    CHECK(!inShell(HostSlot::Classic));  // classic is not in the shell
    CHECK(inShell(HostSlot::Bar));
    CHECK(inShell(HostSlot::Top));
    CHECK(inShell(HostSlot::Pane));
    CHECK(inShell(HostSlot::Page));
    CHECK(inShell(HostSlot::Sidebar));
    CHECK(inShell(HostSlot::Inspector));
    CHECK(inShell(HostSlot::Drawer));
    CHECK(inShell(HostSlot::Other));
}

TEST(slotNames) {
    CHECK(nameIs(HostSlot::Classic, "layout"));  // classic is layout
    CHECK(nameIs(HostSlot::Bar, "bar"));
    CHECK(nameIs(HostSlot::Top, "top"));
    CHECK(nameIs(HostSlot::Pane, "pane"));
    CHECK(nameIs(HostSlot::Page, "page"));
    CHECK(nameIs(HostSlot::Sidebar, "sidebar"));
    CHECK(nameIs(HostSlot::Inspector, "inspector"));
    CHECK(nameIs(HostSlot::Drawer, "drawer"));
    CHECK(nameIs(HostSlot::Other, "shell"));  // other is shell

    // Each slot the shell names round-trips through its own name
    const HostSlot named[] = {HostSlot::Bar,     HostSlot::Top,       HostSlot::Pane,  HostSlot::Page,
                              HostSlot::Sidebar, HostSlot::Inspector, HostSlot::Drawer};
    for (HostSlot slot : named) {
        CHECK(hostSlot({{"jl_host", "shell"}, {"jl_slot", slotName(slot)}}) == slot);
    }
}

TEST(keys) {
    CHECK(viewKey(HostSlot::Classic) == "view.layout");  // layout panels
    CHECK(viewKey(HostSlot::Page) == "view.shell.page");
    CHECK(viewKey(HostSlot::Sidebar) == "view.shell.sidebar");
    CHECK(viewKey(HostSlot::Inspector) == "view.shell.inspector");
    CHECK(viewKey(HostSlot::Drawer) == "view.shell.drawer");
    CHECK(viewKey(HostSlot::Pane) == "view.shell.pane");
    CHECK(viewKey(HostSlot::Top) == "view.shell.top");
    CHECK(viewKey(HostSlot::Bar) == "view.shell.bar");
    CHECK(viewKey(HostSlot::Other) == "view.shell.shell");  // an unknown slot
}

TEST(trackSource) {
    const HostSlot slots[] = {HostSlot::Classic, HostSlot::Bar,     HostSlot::Top,       HostSlot::Pane, HostSlot::Page,
                              HostSlot::Sidebar, HostSlot::Inspector, HostSlot::Drawer, HostSlot::Other};
    for (HostSlot slot : slots) {
        for (bool follows : {false, true}) {
            CHECK(trackSourceFor(slot, ViewChoice::Classic, follows) == TrackSource::SelectionFirst);  // classic is always selection first
            const bool expectPlaying = follows && slot == HostSlot::Page;
            CHECK((trackSourceFor(slot, ViewChoice::Hero, follows) == TrackSource::PlayingFirst) == expectPlaying);  // hero follows playback only on the page, only when set
        }
    }
    CHECK(kPageFollowsPlayback);  // D406: the Now Playing page follows playback
    CHECK(trackSourceFor(HostSlot::Page, ViewChoice::Hero) == TrackSource::PlayingFirst);  // Hero on the page follows the playing track by default
    CHECK(trackSourceFor(HostSlot::Page, ViewChoice::Classic) == TrackSource::SelectionFirst);  // Classic on the page keeps the selection first
    CHECK(trackSourceFor(HostSlot::Classic, ViewChoice::Hero) == TrackSource::SelectionFirst);  // Hero in a layout panel keeps the selection first
    CHECK(trackSourceFor(HostSlot::Sidebar, ViewChoice::Hero) == TrackSource::SelectionFirst);  // Hero in another shell slot keeps the selection first
}

}  // namespace
