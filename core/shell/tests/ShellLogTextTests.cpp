//
//  ShellLogTextTests.cpp
//  foo_jl_shell
//

#include "common/tests/Check.h"
#include "shell/ShellLogText.h"

using namespace jl::shell;

namespace {

ShellPlan waveTop() {
    ShellPlan plan;
    plan.look = Look::Solid;
    plan.sidebar = Region{"plorg"};
    plan.sidebarShown = plan.inspectorShown = true;
    plan.pages = {Region{"simplaylist"}, Region{"albumart_ext"}};
    plan.inspector = {Region{"biography"}, Region{"jl_fileinfo"}};
    plan.controls = Region{"playback_controls"};
    plan.controlsEdge = Edge::Bottom;
    plan.seekbar = Region{"waveform-seekbar"};
    plan.seekbarEdge = Edge::Top;
    plan.pane = {"spectrum", "vectorscope"};
    plan.sidebarDrawer = {"queue_manager", "albumlist"};
    return plan;
}

ShellState state() {
    return {.preset = Preset::WaveTop, .controlsPlace = ControlsPlace::Bar, .paneMode = PaneMode::Vis, .look = {.look = Look::Solid}};
}

}  // namespace

TEST(lists) {
    CHECK_EQ(listText({}), "none");
    CHECK_EQ(listText({"a"}), "a");
    CHECK_EQ(regionsText({Region{"a"}, Region{"b"}}), "a,b");
    CHECK_EQ(regionsText({}), "none");
    CHECK(elementsOf({Region{"a"}, Region{"b"}}) == (std::vector<std::string>{"a", "b"}));
}

TEST(whereTheControlsAre) {
    ShellPlan plan = waveTop();
    CHECK_EQ(controlsText(plan, Preset::WaveTop, ControlsPlace::Bar), "playback_controls (bar)");
    CHECK_EQ(controlsText(plan, Preset::WaveTop, ControlsPlace::Middle), "playback_controls (bar)");
    CHECK_EQ(controlsText(plan, Preset::WaveTop, ControlsPlace::Sidebar), "playback_controls (bar; sidebar hidden)");
    CHECK_EQ(controlsText(plan, Preset::WaveTop, ControlsPlace::Inspector), "playback_controls (bar; inspector hidden)");
    CHECK_EQ(controlsText(plan, Preset::BarBottom, ControlsPlace::Sidebar), "playback_controls (bar)");
    plan.sidebar.reset();
    plan.inspector.clear();
    CHECK_EQ(controlsText(plan, Preset::WaveTop, ControlsPlace::Sidebar), "playback_controls (bar; no sidebar)");
    CHECK_EQ(controlsText(plan, Preset::WaveTop, ControlsPlace::Inspector), "playback_controls (bar; no inspector)");
    plan.tabs = true;
    CHECK_EQ(controlsText(plan, Preset::WaveTop, ControlsPlace::Sidebar), "playback_controls (bar)");
    plan.controlsEdge = Edge::Top;
    CHECK_EQ(controlsText(plan, Preset::WaveTop, ControlsPlace::Sidebar), "playback_controls (top)");
    plan.controlsColumn = Column::Middle;
    CHECK_EQ(controlsText(plan, Preset::WaveTop, ControlsPlace::Sidebar), "playback_controls (middle footer)");
    plan.controls.reset();
    CHECK_EQ(controlsText(plan, Preset::WaveTop, ControlsPlace::Sidebar), "none");
}

TEST(theLook) {
    ShellPlan plan;
    plan.look = Look::Glass;
    CHECK_EQ(lookText(plan, {.look = Look::Glass, .liquidGlass = true}), "glass");
    CHECK_EQ(lookText(plan, {.look = Look::Glass}), "glass (no Liquid Glass)");
    CHECK_EQ(lookText(plan, {.look = Look::Solid}), "solid (reduce transparency)");
    plan.glass = GlassStyle::Clear;
    plan.corners = Corners::Large;
    CHECK_EQ(lookText(plan, {.look = Look::Glass, .liquidGlass = true, .clear = true}), "glass, clear, large corners");
    CHECK_EQ(lookText(plan, {.look = Look::Glass, .liquidGlass = true}), "glass, frosted (increase contrast), large corners");
    plan.look = Look::Solid;
    CHECK_EQ(lookText(plan, {.look = Look::Solid}), "solid, large corners");
    CHECK_EQ(accessibilityText(plan, {.look = Look::Solid}), "accessibility: look=solid, large corners");
}

TEST(theStartLine) {
    ShellPlan plan = waveTop();
    CHECK_EQ(startText("JL Shell 0.3.0", plan, state()),
             "JL Shell 0.3.0 starting (window mode, preset=wave_top, look=solid): sidebar=plorg pages=simplaylist,albumart_ext "
             "inspector=biography,jl_fileinfo controls=playback_controls (bar) seekbar=waveform-seekbar (top) "
             "pane=spectrum,vectorscope pane mode=vis drawers sidebar=queue_manager,albumlist inspector=none titlebar=standard meter=off");
    plan.sidebarShown = plan.inspectorShown = false;
    plan.seekbarEdge = Edge::Bottom;
    plan.paneMode = PaneMode::Spectrogram;
    plan.titlebar = Titlebar::FullBleed;
    plan.meter = true;
    CHECK_EQ(startText("v", plan, state()),
             "v starting (window mode, preset=wave_top, look=solid): sidebar=plorg (hidden) pages=simplaylist,albumart_ext "
             "inspector=biography,jl_fileinfo (hidden) controls=playback_controls (bar) seekbar=waveform-seekbar "
             "pane=spectrum,vectorscope pane mode=vis (not installed: spectrogram) drawers sidebar=queue_manager,albumlist inspector=none "
             "titlebar=full_bleed meter=on");
    ShellPlan tabs;
    tabs.tabs = true;
    CHECK_EQ(startText("v", tabs, {}), "v starting (tabs mode): sidebar=none pages=none inspector=none controls=none seekbar=none pane=none "
                                       "pane mode=vis drawers sidebar=none inspector=none titlebar=standard meter=off");
}

TEST(whatElseTheStartSays) {
    CHECK_EQ(layoutParametersText({}), "layout parameters received: none");
    CHECK_EQ(layoutParametersText({"meter=1", "pages=a,b"}), "layout parameters received: meter=1 pages=a,b");
    CHECK_EQ(leftOutText({}), "left out (not installed, or shown elsewhere): none");
    CHECK_EQ(leftOutText({"a", "b"}), "left out (not installed, or shown elsewhere): a, b");
    LayoutParams layout;
    CHECK(ignoredLayoutTexts(layout, Preset::WaveTop).empty());
    layout.sidebar = "plorg";
    layout.chromeGiven = true;
    const auto lines = ignoredLayoutTexts(layout, Preset::WaveTop);
    CHECK_EQ(listText(lines), "chrome= is ignored; the titlebar is in Preferences,layout line region settings ignored: preset is not From the layout line");
    CHECK_EQ(ignoredLayoutTexts(layout, Preset::LayoutLine).size(), 1u);
    layout.tabs = true;
    CHECK(ignoredLayoutTexts(layout, Preset::WaveTop).empty());
}

TEST(theApplyLine) {
    const ShellPlan plan = waveTop();
    CHECK_EQ(applyText(0, plan, state(), std::nullopt),
             "apply: none (preset=wave_top look=solid titlebar=standard controls=playback_controls (bar) pane mode=vis pane=none)");
    CHECK_EQ(applyText(Band | Controls, plan, state(), true),
             "apply: band,controls (preset=wave_top look=solid titlebar=standard controls=playback_controls (bar) pane mode=vis pane=open)");
    CHECK_EQ(paneStateText(false), "closed");
    CHECK(!tabsApplyText(0, plan));
    CHECK_EQ(tabsApplyText(Pages, plan).value(), "apply: pages (tabs mode, pages=simplaylist,albumart_ext)");
    CHECK_EQ(tabsApplyText(Pages, {}).value(), "apply: pages (tabs mode, pages=none)");
}
