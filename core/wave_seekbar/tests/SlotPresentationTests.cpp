//
//  SlotPresentationTests.cpp
//  foo_jl_wave_seekbar_mac
//
//  Which of its three looks the seekbar takes for the host's parameters: in
//  the shell with bar and top in any case, the other slots, an unknown one, a
//  missing one and the 0.2.0 spike's "transport"; classic without the shell.
//  Then presentationFor row by row, and resolve().
//

#include "TestHarness.h"
#include "wave_seekbar/SlotPresentation.h"

using namespace jl;
using namespace jl::wave_seekbar;

namespace {

// The slots the seekbar tells apart: to it every other one of the shell is the same
HostSlot parseMap(HostParameters m) {
    const HostSlot slot = hostSlot(m);
    return !inShell(slot) || slot == HostSlot::Bar || slot == HostSlot::Top ? slot : HostSlot::Other;
}

HostSlot shellSlot(const char* slot) { return parseMap({{"jl_host", "shell"}, {"jl_slot", slot}}); }

void testParseMap() {
    g_context = "parse";
    CHECK(parseMap({}) == HostSlot::Classic, "empty map is classic");
    CHECK(parseMap({{"jl_slot", "bar"}}) == HostSlot::Classic, "slot without host is classic");
    CHECK(parseMap({{"jl_host", "other"}, {"jl_slot", "bar"}}) == HostSlot::Classic, "another host is classic");
    CHECK(parseMap({{"jl_host", ""}, {"jl_slot", "bar"}}) == HostSlot::Classic, "empty host is classic");
    CHECK(parseMap({{"jl_host", "shells"}}) == HostSlot::Classic, "a longer host name is classic");
    CHECK(parseMap({{"jl_host", "shel"}}) == HostSlot::Classic, "a shorter host name is classic");
    CHECK(parseMap({{"JL_HOST", "shell"}, {"jl_slot", "bar"}}) == HostSlot::Classic, "keys match exactly");
    CHECK(parseMap({{"jl_host", "shell"}}) == HostSlot::Other, "shell without slot is other");
    CHECK(parseMap({{"jl_host", "SHELL"}, {"jl_slot", "Bar"}}) == HostSlot::Bar, "values ignore ASCII case");
    CHECK(parseMap({{"jl_host", "shell"}, {"JL_SLOT", "bar"}}) == HostSlot::Other, "slot key matches exactly");
    CHECK(parseMap({{"jl_host", "shell"}, {"jl_slot", "bar"}}) == HostSlot::Bar, "bar");
    CHECK(parseMap({{"jl_host", "shell"}, {"jl_slot", "top"}}) == HostSlot::Top, "top");
    CHECK(parseMap({{"jl_host", "shell"}, {"jl_slot", "TOP"}}) == HostSlot::Top, "TOP");
    CHECK(parseMap({{"jl_host", "shell"}, {"jl_slot", "pane"}}) == HostSlot::Other, "pane is other");
    CHECK(parseMap({{"jl_host", "shell"}, {"jl_slot", "page"}}) == HostSlot::Other, "page is other");
    CHECK(parseMap({{"jl_host", "shell"}, {"jl_slot", "sidebar"}}) == HostSlot::Other, "sidebar is other");
    CHECK(parseMap({{"jl_host", "shell"}, {"jl_slot", "inspector"}}) == HostSlot::Other, "inspector is other");
    CHECK(parseMap({{"jl_host", "shell"}, {"jl_slot", "transport"}}) == HostSlot::Other, "transport has no alias");
    CHECK(parseMap({{"jl_host", "shell"}, {"jl_slot", "main"}}) == HostSlot::Other, "unknown slot is other");
    CHECK(parseMap({{"jl_host", "shell"}, {"jl_slot", ""}}) == HostSlot::Other, "empty slot is other");
    CHECK(parseMap({{"jl_host", "shell"}, {"jl_slot", "bar "}}) == HostSlot::Other, "no trimming");
    CHECK(parseMap({{"jl_host", "shell"}, {"jl_slot", "ba"}}) == HostSlot::Other, "a prefix is not a slot");
    CHECK(parseMap({{"jl_host", "shell"}, {"jl_slot", "bars"}}) == HostSlot::Other, "a longer word is not a slot");
    CHECK(parseMap({{"jl_host", "shell"}, {"jl_slot", "top"}, {"jl_bind", "active"}}) == HostSlot::Top,
          "other keys are ignored");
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
        const SlotPresentation p = presentationFor(HostSlot::Bar);
        CHECK(inShell(HostSlot::Bar), "in the shell");
        checkShellCommon(p);
        CHECK(p.ruler == Tri::ForceOff, "no ruler");
        CHECK(p.gutter == Tri::ForceOff, "no level gutter");
        CHECK(p.margins == Tri::ForceOff, "no margins: the waveform fills the height");
        CHECK(p.wheel == Wheel::Ignore, "the wheel goes to the host");
    }

    g_context = "presentation: top";
    {
        const SlotPresentation p = presentationFor(HostSlot::Top);
        CHECK(inShell(HostSlot::Top), "in the shell");
        checkShellCommon(p);
        CHECK(p.ruler == Tri::ForceOn, "ruler on");
        CHECK(p.gutter == Tri::Follow, "gutter follows the setting");
        CHECK(p.margins == Tri::Follow, "margins as before");
        CHECK(p.wheel == Wheel::Follow, "wheel zooms");
    }

    g_context = "presentation: other";
    {
        const SlotPresentation p = presentationFor(HostSlot::Other);
        CHECK(inShell(HostSlot::Other), "in the shell");
        checkShellCommon(p);
        CHECK(p.ruler == Tri::Follow, "ruler follows the setting");
        CHECK(p.gutter == Tri::Follow, "gutter follows the setting");
        CHECK(p.margins == Tri::Follow, "margins as before");
        CHECK(p.wheel == Wheel::Follow, "wheel zooms");
    }

    g_context = "presentation: through the parse";
    CHECK(presentationFor(shellSlot("transport")).ruler == Tri::Follow, "0.2.0's transport gets the generic shell");
    CHECK(presentationFor(shellSlot("transport")).transparent, "and is transparent");
    CHECK(!presentationFor(hostSlot({})).transparent, "no parameters: classic");
}

// Every slot the shell has beside bar and top looks like an unknown one
void testEverySlot() {
    g_context = "every slot";
    for (const char* name : {"pane", "page", "sidebar", "inspector", "drawer", "unknown"}) {
        const HostSlot slot = hostSlot({{"jl_host", "shell"}, {"jl_slot", name}});
        const SlotPresentation p = presentationFor(slot);
        CHECK(inShell(slot), name);
        checkShellCommon(p);
        CHECK(p.ruler == Tri::Follow && p.gutter == Tri::Follow && p.margins == Tri::Follow && p.wheel == Wheel::Follow, name);
        CHECK(std::string(slotName(slot)) == "other", name);
    }
    CHECK(std::string(slotName(HostSlot::Bar)) == "bar (compact)", "the bar's name in the console");
    CHECK(std::string(slotName(HostSlot::Top)) == "top (large)", "the top's");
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
    testParseMap();
    testPresentation();
    testEverySlot();
    testResolve();
    TEST_MAIN_END();
}
