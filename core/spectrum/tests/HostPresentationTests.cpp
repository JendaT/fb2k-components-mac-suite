#include "common/tests/Check.h"
#include "spectrum/HostPresentation.h"
#include "spectrum/SpectrumSettings.h"
using namespace jl;
using namespace jl::spectrum;

TEST(slotOfTheParameters) {
    const std::pair<HostParameters, HostSlot> cases[] = {
        {{}, HostSlot::Classic},
        {{{"jl_slot", "pane"}}, HostSlot::Classic},
        {{{"jl_host", "other"}, {"jl_slot", "pane"}}, HostSlot::Classic},
        {{{"jl_host", ""}, {"jl_slot", "pane"}}, HostSlot::Classic},
        {{{"jl_host", "shells"}}, HostSlot::Classic},
        {{{"jl_host", "shel"}}, HostSlot::Classic},
        {{{"JL_HOST", "shell"}, {"jl_slot", "pane"}}, HostSlot::Classic},
        {{{"jl_host", "shell"}}, HostSlot::Other},
        {{{"jl_host", "SHELL"}, {"jl_slot", "Pane"}}, HostSlot::Pane},
        {{{"jl_host", "shell"}, {"JL_SLOT", "pane"}}, HostSlot::Other},
        {{{"jl_host", "shell"}, {"jl_slot", "bar"}}, HostSlot::Bar},
        {{{"jl_host", "shell"}, {"jl_slot", "top"}}, HostSlot::Top},
        {{{"jl_host", "shell"}, {"jl_slot", "pane"}}, HostSlot::Pane},
        {{{"jl_host", "shell"}, {"jl_slot", "page"}}, HostSlot::Page},
        {{{"jl_host", "shell"}, {"jl_slot", "sidebar"}}, HostSlot::Sidebar},
        {{{"jl_host", "shell"}, {"jl_slot", "inspector"}}, HostSlot::Inspector},
        {{{"jl_host", "shell"}, {"jl_slot", "transport"}}, HostSlot::Other},
        {{{"jl_host", "shell"}, {"jl_slot", "main"}}, HostSlot::Other},
        {{{"jl_host", "shell"}, {"jl_slot", ""}}, HostSlot::Other},
        {{{"jl_host", "shell"}, {"jl_slot", "pane "}}, HostSlot::Other},
        {{{"jl_host", "shell"}, {"jl_slot", "pan"}}, HostSlot::Other},
        {{{"jl_host", "shell"}, {"jl_slot", "pane"}, {"jl_bind", "active"}}, HostSlot::Pane},
    };
    for (const auto& [parameters, slot] : cases) CHECK_EQ(hostSlot(parameters), slot);
}

TEST(classicDrawsItsOwnPanel) {
    CHECK(!inShell(HostSlot::Classic));
    for (const SlotPresentation& p : {presentationFor(HostSlot::Classic), SlotPresentation{}}) {
        CHECK(!p.transparent);
        CHECK(p.honourColourPin);
        CHECK(p.requiredMinSize);
        CHECK_EQ(p.containerRadius, 6.0);
    }
}

TEST(everyShellSlotLeavesThePanelToTheShell) {
    for (const HostSlot slot : {HostSlot::Bar, HostSlot::Top, HostSlot::Pane, HostSlot::Page, HostSlot::Sidebar,
                                HostSlot::Inspector, HostSlot::Drawer, HostSlot::Other}) {
        const SlotPresentation p = presentationFor(slot);
        CHECK(inShell(slot));
        CHECK(p.transparent);
        CHECK(!p.honourColourPin);
        CHECK(!p.requiredMinSize);
        CHECK_EQ(p.containerRadius, 0.0);
    }
}

TEST(useLightOrDarkPinsTheAppearance) {
    const bool classic = presentationFor(HostSlot::Classic).honourColourPin, shell = presentationFor(HostSlot::Pane).honourColourPin;
    CHECK(!pinnedDark(ColorModeSystem, classic));
    CHECK(pinnedDark(ColorModeLight, classic) == std::optional(false));
    CHECK(pinnedDark(ColorModeDark, classic) == std::optional(true));
    for (const int mode : {ColorModeSystem, ColorModeLight, ColorModeDark}) CHECK(!pinnedDark(mode, shell));
}
