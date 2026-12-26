//
//  ShellMenusTests.cpp
//  foo_jl_shell
//

#include "common/tests/Check.h"
#include "shell/ShellMenus.h"

using namespace jl;
using namespace jl::shell;

namespace {

std::string text(const std::vector<MenuItem>& items) {
    std::string out;
    for (const MenuItem& i : items) {
        if (!out.empty()) out += "|";
        if (i.kind == MenuItem::Kind::Separator) { out += "-"; continue; }
        out += std::to_string(i.id) + (i.checked ? "*" : "") + (i.enabled ? "" : "!") + i.title;
    }
    return out;
}

ShellPlan plan(std::vector<std::string> vis, bool spectrogram, PaneMode mode = PaneMode::Vis) {
    ShellPlan p;
    p.paneVis = std::move(vis);
    p.spectrogramAvailable = spectrogram;
    p.paneMode = mode;
    return p;
}

const std::string kPrefs = "7JL Shell Preferences\xE2\x80\xA6";

}  // namespace

TEST(paneMenuModes) {
    const ShellMenuState folded{.hasPane = true};
    CHECK_EQ(text(paneMenu(plan({"spectrum", "vectorscope"}, true), folded)),
             "1Show Visualisations|-|2*Spectrum and Vectorscope|3Spectrogram|4Spectrogram over the Playlist");
    CHECK_EQ(text(paneMenu(plan({"vectorscope"}, true, PaneMode::SpectrogramOverPages), {.hasPane = true, .paneOpen = true})),
             "1Hide Visualisations|-|2Vectorscope|3Spectrogram|4*Spectrogram over the Playlist");
    CHECK_EQ(text(paneMenu(plan({"spectrum"}, false), folded)),
             "1Show Visualisations|-|2*Spectrum|3!Spectrogram (not installed)|4!Spectrogram over the Playlist (not installed)");
    CHECK_EQ(text(paneMenu(plan({}, true, PaneMode::Spectrogram), folded)),
             "1Show Visualisations|-|2!Spectrum and Vectorscope (none available)|3*Spectrogram|4Spectrogram over the Playlist");
    // A name that is no candidate has no title.
    CHECK_EQ(text(paneMenu(plan({"other", "spectrum"}, true), {})), "2*Spectrum|3Spectrogram|4Spectrogram over the Playlist");
    CHECK_EQ(text(paneMenu(plan({}, false), folded)), "1Show Visualisations");
    CHECK(paneMenu(plan({}, false), {}).empty());
}

TEST(shellMenuGroups) {
    ShellMenuState state{.hasPane = true, .paneOpen = true};
    CHECK_EQ(text(shellMenu(plan({}, false), {})), kPrefs);
    CHECK_EQ(text(shellMenu(plan({}, false), state)), "1Hide Visualisations|-|" + kPrefs);
    state.sidebar = {.there = true, .open = false, .titles = "Queue and Album List"};
    state.inspector = {.there = true, .open = true, .titles = "Last.fm"};
    CHECK_EQ(text(shellMenu(plan({"spectrum"}, true), state)),
             "1Hide Visualisations|2*Spectrum|3Spectrogram|4Spectrogram over the Playlist|-|"
             "5Show Queue and Album List|6Hide Last.fm|-|" + kPrefs);
    state.hasPane = false;
    state.sidebar.there = false;
    CHECK_EQ(text(shellMenu(plan({}, false), state)), "6Hide Last.fm|-|" + kPrefs);
}

TEST(customizeControlsOnlyIfTheyCan) {
    ShellMenuState state{.hasPane = true, .customizeControls = true};
    CHECK_EQ(text(shellMenu(plan({}, false), state)), "1Show Visualisations|-|8Customize Playback Controls\xE2\x80\xA6|" + kPrefs);
    CHECK_EQ(text(paneMenu(plan({}, false), state)), "1Show Visualisations");
}

TEST(tabsModeHasNoMenus) {
    ShellPlan p = plan({"spectrum"}, true);
    p.tabs = true;
    CHECK(shellMenu(p, {.hasPane = true, .customizeControls = true}).empty());
    CHECK(paneMenu(p, {.hasPane = true}).empty());
}

TEST(commandsAndModes) {
    CHECK(!paneModeOf(ShellCommand::None) && !paneModeOf(ShellCommand::TogglePane) && !paneModeOf(ShellCommand::Preferences));
    CHECK(!paneModeOf(static_cast<ShellCommand>(-1)) && !paneModeOf(static_cast<ShellCommand>(99)));
    CHECK(paneModeOf(ShellCommand::PaneVis) == PaneMode::Vis);
    CHECK(paneModeOf(ShellCommand::PaneSpectrogram) == PaneMode::Spectrogram);
    CHECK(paneModeOf(ShellCommand::PaneSpectrogramOverPages) == PaneMode::SpectrogramOverPages);
    CHECK_EQ(kShellMenuTitle, std::string_view("JL Shell"));
    CHECK_EQ(kPaneMenuTitle, std::string_view("Visualisations"));
}

TEST(aChosenModeIsAlwaysStored) {
    struct Lines : Log { std::string all; void line(std::string_view t) override { all += std::string(t) + "\n"; } } log;
    ShellConfig config(makeMemorySettings());
    int told = 0;
    const auto token = config.changed.add([&](const SettingsChange&) { ++told; });
    choosePaneMode(config, log, PaneMode::SpectrogramOverPages);
    choosePaneMode(config, log, PaneMode::Vis);
    CHECK_EQ(config.loadString(keys::kPaneMode, ""), "vis");
    CHECK_EQ(log.all, "pane mode chosen: spectrogram_over_pages\npane mode chosen: vis\n");
    CHECK_EQ(told, 0);
}

TEST(theShellMenuIndentsThePaneModes) {
    ShellMenuState state;
    state.hasPane = state.sidebar.there = true;
    for (const MenuItem& item : shellMenu(plan({"spectrum"}, true), state)) {
        CHECK_EQ(item.indent, paneModeOf(static_cast<ShellCommand>(item.id)) ? 1 : 0);
    }
    for (const MenuItem& item : paneMenu(plan({"spectrum"}, true), state)) CHECK_EQ(item.indent, 0);
}
