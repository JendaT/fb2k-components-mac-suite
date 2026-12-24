//
//  ShellPreviewLayoutTests.cpp
//  foo_simplaylist_mac
//
//  core/simplaylist/ShellPreviewLayout.h (P16): the drawing of JL Shell's default layout. At 1280 x 800 every panel is where the
//  shell puts it (its Core/ShellGeometry.h numbers: kGap 8, kRadius 12, the bar 76 tall, the sidebar 240 and the
//  inspector 280 wide, the header 36, the controls 320 beside the seekbar, the panels under a 52 pt titlebar). At the
//  popover's 600 x 375 the same numbers scaled, no floor applying; at the card's 176 x 110 the floors keep gaps, corners,
//  the header and the window's buttons visible. At those and other sizes: nothing negative or NaN, the panels inside the
//  window, under the titlebar, kGap apart and in their order, the columns level, the pages panel the widest, the sides
//  240 to 280, edges on half points; the header over the body with the switcher and the pane's toggle in it, the bar's
//  slots in it; every piece of decoration inside its own panel or slot with no two overlapping, the playing row and the
//  highlighted playlist behind their lines, the waveform played to about a third; a degenerate size gives empty rects.
//  Which panels are dashed (R2): Playlist Organizer, Biography and Waveform Seekbar by their elements, nothing else; the
//  caption explains dashes only when some are; the description names each panel, "(not installed)" after the dashed
//  ones only. Pure C++, compiled standalone; run by Scripts/build.sh.
//

#include "simplaylist/ShellPreviewLayout.h"
#include "TestHarness.h"

#include <cmath>
#include <string>
#include <vector>

using namespace jl::simplaylist;

using namespace jl::simplaylist::shell_preview;

namespace {

constexpr double kSlack = 1e-9;

bool finiteRect(const Rect &r) {
    return std::isfinite(r.x) && std::isfinite(r.y) && std::isfinite(r.width) && std::isfinite(r.height) &&
           r.width >= 0 && r.height >= 0;
}

bool inside(const Rect &outer, const Rect &inner) {
    return inner.x >= outer.x - kSlack && inner.y >= outer.y - kSlack && inner.maxX() <= outer.maxX() + kSlack &&
           inner.maxY() <= outer.maxY() + kSlack;
}

// Overlapping with some area: touching edges don't count.
bool overlap(const Rect &a, const Rect &b) {
    return a.x < b.maxX() - kSlack && b.x < a.maxX() - kSlack && a.y < b.maxY() - kSlack && b.y < a.maxY() - kSlack;
}

bool halfPoint(double value) {
    return std::fabs(value * 2 - std::round(value * 2)) < kSlack;
}

bool onHalfPoints(const Rect &r) {
    return halfPoint(r.x) && halfPoint(r.y) && halfPoint(r.maxX()) && halfPoint(r.maxY());
}

bool sameRect(const Rect &a, double x, double y, double width, double height) {
    return std::fabs(a.x - x) < kSlack && std::fabs(a.y - y) < kSlack && std::fabs(a.width - width) < kSlack &&
           std::fabs(a.height - height) < kSlack;
}

bool allInsideDisjoint(const std::vector<Rect> &rects, const Rect &outer) {
    for (size_t i = 0; i < rects.size(); i++) {
        if (!finiteRect(rects[i]) || !inside(outer, rects[i])) return false;
        for (size_t j = i + 1; j < rects.size(); j++) {
            if (overlap(rects[i], rects[j])) return false;
        }
    }
    return true;
}

std::vector<Rect> everyRect(const Layout &l) {
    std::vector<Rect> all = {l.window, l.titlebar, l.lights[0], l.lights[1], l.lights[2], l.sidebar, l.pages,
                             l.inspector, l.bar, l.header, l.body, l.tabs[0], l.tabs[1], l.paneToggle, l.controls,
                             l.seekbar, l.selectedPlaylist, l.playingRow, l.transport[0], l.transport[1],
                             l.transport[2]};
    for (const auto *list : {&l.sidebarLines, &l.rowTitles, &l.rowTimes, &l.inspectorLines, &l.wave}) {
        all.insert(all.end(), list->begin(), list->end());
    }
    return all;
}

// What holds at every size the drawing can be.
void checkInvariants(double width, double height) {
    g_context = "at " + std::to_string((int)width) + " x " + std::to_string((int)height);
    const Layout l = shellPreviewLayout(width, height);
    const double s = std::min(width / kReferenceWidth, height / kReferenceHeight);
    CHECK_FLOAT_EQ(l.scale, s, "scaled by the smaller of width / 1280 and height / 800");
    bool finite = true;
    for (const Rect &r : everyRect(l)) finite = finite && finiteRect(r);
    CHECK(finite, "nothing negative or NaN");
    CHECK(sameRect(l.window, 0, 0, width, height), "the window fills the drawing");
    CHECK(l.gap >= kMinGap && l.radius >= kMinRadius && l.windowRadius >= kMinWindowRadius, "the floors hold");
    CHECK(l.gap >= kGap * s - 0.25 && l.radius >= kRadius * s, "never less than the shell's own, scaled");

    // The panels.
    const Rect panels[] = {l.sidebar, l.pages, l.inspector, l.bar};
    bool panelsOk = true;
    for (size_t i = 0; i < std::size(panels); i++) {
        panelsOk = panelsOk && inside(l.window, panels[i]) && onHalfPoints(panels[i]);
        for (size_t j = i + 1; j < std::size(panels); j++) panelsOk = panelsOk && !overlap(panels[i], panels[j]);
    }
    CHECK(panelsOk, "the panels and the bar inside the window, on half points, none on another");
    CHECK(l.sidebar.y == l.pages.y && l.pages.y == l.inspector.y && l.sidebar.maxY() == l.pages.maxY() &&
              l.pages.maxY() == l.inspector.maxY(),
          "the three columns level, top and bottom");
    CHECK(l.sidebar.y >= l.titlebar.maxY() - kSlack && l.sidebar.y >= l.gap, "under the titlebar, kGap at least from the top");
    CHECK_DOUBLE_EQ(l.sidebar.x, l.gap, "the sidebar kGap from the left");
    CHECK_DOUBLE_EQ(l.pages.x - l.sidebar.maxX(), l.gap, "the pages kGap right of it");
    CHECK_DOUBLE_EQ(l.inspector.x - l.pages.maxX(), l.gap, "the inspector kGap right of them");
    CHECK_DOUBLE_EQ(width - l.inspector.maxX(), l.gap, "and kGap from the right");
    CHECK(l.bar.x == l.gap && width - l.bar.maxX() == l.gap && height - l.bar.maxY() == l.gap,
          "the bar kGap from the window's sides and bottom");
    CHECK_DOUBLE_EQ(l.bar.y - l.sidebar.maxY(), l.gap, "kGap under the columns");
    CHECK(l.pages.width > l.sidebar.width && l.pages.width > l.inspector.width, "the pages panel the widest");
    CHECK(std::fabs(l.sidebar.width - kSidebarWidth * s) <= 0.25 && std::fabs(l.inspector.width - kInspectorWidth * s) <= 0.25,
          "the sides 240 and 280, scaled");
    CHECK(std::fabs(l.bar.height - kBarHeight * s) <= 0.25, "the bar 76, scaled");

    // The window's buttons, in the titlebar, left of the pages.
    bool lightsOk = true;
    for (int i = 0; i < 3; i++) {
        lightsOk = lightsOk && inside(l.titlebar, l.lights[i]) && l.lights[i].width == l.lights[i].height &&
                   l.lights[i].x >= 0 && l.lights[i].maxX() < l.pages.x;
        if (i > 0) lightsOk = lightsOk && l.lights[i].x > l.lights[i - 1].maxX();
    }
    CHECK(lightsOk, "three round buttons in the titlebar, left to right, none on another");

    // The pages panel.
    CHECK(inside(l.pages, l.header) && inside(l.pages, l.body) && l.header.y == l.pages.y && l.body.y == l.header.maxY() &&
              l.body.maxY() == l.pages.maxY() && l.header.width == l.pages.width && l.body.width == l.pages.width,
          "the header over the body, filling the pages panel");
    CHECK(inside(l.header, l.tabs[0]) && inside(l.header, l.tabs[1]) && !overlap(l.tabs[0], l.tabs[1]) &&
              l.tabs[1].x >= l.tabs[0].maxX() - kSlack,
          "the switcher's two segments in the header, side by side");
    CHECK(std::fabs((l.tabs[0].x + l.tabs[1].maxX()) / 2 - l.header.midX()) < kSlack, "centred");
    CHECK(inside(l.header, l.paneToggle) && l.paneToggle.x >= l.tabs[1].maxX(), "the pane's toggle after it");
    CHECK(std::fabs(l.header.maxX() - l.paneToggle.maxX() - l.gap) < kSlack, "kGap from the header's trailing edge");

    // The bar.
    CHECK(inside(l.bar, l.controls) && inside(l.bar, l.seekbar) && !overlap(l.controls, l.seekbar) &&
              l.seekbar.x > l.controls.maxX() && l.controls.y == l.seekbar.y && l.controls.height == l.seekbar.height,
          "the controls, then the seekbar, level, in the bar");
    CHECK(std::fabs(l.controls.width - kControlsWidth * s) < kSlack, "the controls 320, scaled");

    // The decoration.
    CHECK(allInsideDisjoint(l.sidebarLines, l.sidebar), "the playlists' names inside the sidebar, none on another");
    std::vector<Rect> rows = l.rowTitles;
    rows.insert(rows.end(), l.rowTimes.begin(), l.rowTimes.end());
    CHECK(allInsideDisjoint(rows, l.body), "the rows inside the body, none on another");
    CHECK(l.rowTitles.size() == l.rowTimes.size(), "a duration per row");
    bool timesRight = true;
    for (size_t i = 0; i < l.rowTitles.size(); i++) timesRight = timesRight && l.rowTimes[i].x > l.rowTitles[i].maxX();
    CHECK(timesRight, "each duration right of its title");
    CHECK(allInsideDisjoint(l.inspectorLines, l.inspector), "the biography's lines inside the inspector");
    CHECK(allInsideDisjoint({l.transport[0], l.transport[1], l.transport[2]}, l.controls),
          "the transport inside the controls, none on another");
    CHECK(l.transport[1].width > l.transport[0].width && l.transport[0].width == l.transport[2].width, "play the largest");
    CHECK(allInsideDisjoint(l.wave, l.seekbar), "the waveform inside the seekbar, no bar on another");
    if (!l.wave.empty()) {
        CHECK(l.played > 0 && l.played < l.wave.size() &&
                  std::fabs((double)l.played / (double)l.wave.size() - kPlayedShare) < 0.05,
              "played to about a third");
    }
    if (l.rowTitles.size() > (size_t)kPlayingRow + 1) {
        CHECK(inside(l.playingRow, l.rowTitles[kPlayingRow]) && inside(l.playingRow, l.rowTimes[kPlayingRow]) &&
                  inside(l.body, l.playingRow),
              "the playing row behind the third row, in the body");
        CHECK(!overlap(l.playingRow, l.rowTitles[kPlayingRow - 1]) && !overlap(l.playingRow, l.rowTitles[kPlayingRow + 1]),
              "and only it");
    }
    if (l.sidebarLines.size() > 1) {
        CHECK(inside(l.selectedPlaylist, l.sidebarLines[0]) && inside(l.sidebar, l.selectedPlaylist) &&
                  !overlap(l.selectedPlaylist, l.sidebarLines[1]),
              "the highlight behind the first playlist only");
    }
}

void checkReference() {
    g_context = "at the shell's own 1280 x 800";
    const Layout l = shellPreviewLayout(1280, 800);
    CHECK_DOUBLE_EQ(l.scale, 1.0, "scale 1");
    CHECK(l.gap == 8 && l.radius == 12 && l.windowRadius == 16, "kGap 8, kRadius 12");
    CHECK(sameRect(l.titlebar, 0, 0, 1280, 52), "a 52 pt titlebar");
    CHECK(sameRect(l.lights[0], 14, 20, 12, 12) && sameRect(l.lights[1], 34, 20, 12, 12) &&
              sameRect(l.lights[2], 54, 20, 12, 12),
          "the buttons 12 across, 20 apart, centred in it");
    CHECK(sameRect(l.sidebar, 8, 52, 240, 656), "the sidebar 240 wide, from under the titlebar to kGap above the bar");
    CHECK(sameRect(l.pages, 256, 52, 728, 656), "the pages panel takes the rest");
    CHECK(sameRect(l.inspector, 992, 52, 280, 656), "the inspector 280 wide");
    CHECK(sameRect(l.header, 256, 52, 728, 36) && sameRect(l.body, 256, 88, 728, 620), "the header 36 tall");
    CHECK(sameRect(l.bar, 8, 716, 1264, 76), "the bar 76 tall, kGap from the window's edges");
    CHECK(sameRect(l.controls, 20, 724, 320, 60), "the controls 320 x 60 inside the bar's padding");
    CHECK(sameRect(l.seekbar, 352, 724, 908, 60), "the seekbar kSlotGap after them, to the padding");
    CHECK(sameRect(l.tabs[0], 500, 59.25, 120, 21.5) && sameRect(l.tabs[1], 620, 59.25, 120, 21.5),
          "the switcher's segments centred in the header");
    CHECK(sameRect(l.paneToggle, 948, 59.25, 28, 21.5), "the toggle 28 wide, kGap from the header's end");
    CHECK_DOUBLE_EQ(l.line, 22 * 0.3, "lines a third of a 22 pt row");
}

void checkCardAndPopover() {
    g_context = "the popover's 600 x 375";
    {
        const Layout l = shellPreviewLayout(600, 375);
        CHECK_DOUBLE_EQ(l.scale, 0.46875, "scale 600 / 1280");
        CHECK(l.gap == 4 && l.radius == 12 * 0.46875 && l.windowRadius == 16 * 0.46875, "the shell's numbers scaled");
        CHECK(l.sidebar.width == 112.5 && l.inspector.width == 131.5 && l.bar.height == 35.5 && l.header.height == 17,
              "the sides, the bar and the header scaled, on half points");
        CHECK(l.sidebarLines.size() == 7 && l.rowTitles.size() >= 20 && l.inspectorLines.size() == 10 && l.wave.size() >= 100,
              "every piece of decoration");
    }
    g_context = "the card's 176 x 110";
    {
        const Layout l = shellPreviewLayout(176, 110);
        CHECK_DOUBLE_EQ(l.scale, 0.1375, "scale 176 / 1280");
        CHECK(l.gap == kMinGap && l.radius == kMinRadius && l.windowRadius == kMinWindowRadius && l.header.height == kMinHeader,
              "gaps, corners and the header at their floors");
        CHECK(l.lights[0].width == kMinLight && l.titlebar.height == 7, "the buttons at theirs, the titlebar holding them");
        CHECK(l.sidebar.width == 33 && l.inspector.width == 38.5 && l.pages.width == 94.5, "the columns");
        CHECK(l.sidebarLines.size() == 7 && l.rowTitles.size() >= 12 && l.inspectorLines.size() >= 8 && l.wave.size() >= 40,
              "still every piece of decoration");
    }
}

void checkDegenerate() {
    g_context = "degenerate sizes";
    for (const auto &size : std::vector<std::pair<double, double>>{{0, 0}, {20, 10}, {-5, 40}, {NAN, 100}, {100, INFINITY}}) {
        const Layout l = shellPreviewLayout(size.first, size.second);
        bool finite = true;
        for (const Rect &r : everyRect(l)) finite = finite && finiteRect(r);
        CHECK(finite, "nothing negative or NaN");
    }
}

void checkInstalled() {
    g_context = "which panels are dashed (R2)";
    ShellElements none;
    CHECK(installedFrom(none) == (Installed{false, false, false}), "with nothing resolving, the three dashed");
    ShellElements companions;
    companions.albumArt = companions.playbackControls = companions.spectrum = true;
    CHECK(installedFrom(companions) == (Installed{false, false, false}),
          "Album Art, Playback Controls and Spectrum change nothing: Install brings the first two, the pane is folded");
    ShellElements each;
    each.plorg = true;
    CHECK(installedFrom(each) == (Installed{true, false, false}), "Playlist Organizer: the sidebar");
    each = {};
    each.biography = true;
    CHECK(installedFrom(each) == (Installed{false, true, false}), "Biography: the inspector");
    each = {};
    each.waveformSeekbar = true;
    CHECK(installedFrom(each) == (Installed{false, false, true}), "Waveform Seekbar: the seekbar");
    CHECK(!anyMissing(Installed{}) && anyMissing(Installed{true, true, false}), "anyMissing");

    g_context = "the caption";
    CHECK(caption(Installed{}) == "JL Shell's default layout.", "all installed: the layout only");
    CHECK(caption(Installed{true, false, true}) ==
              "JL Shell's default layout. Dashed panels belong to components that aren't installed; the shell leaves "
              "them out.",
          "some dashed: R2's line");

    g_context = "the description";
    CHECK(description(Installed{}) ==
              "JL Shell's default layout. Playlist Organizer, SimPlaylist, Album Art on the Now Playing page, Biography, "
              "Playback Controls, Waveform Seekbar.",
          "every panel by name");
    const std::string some = description(Installed{false, true, false});
    CHECK(some.find("Playlist Organizer (not installed),") != std::string::npos &&
              some.find("Waveform Seekbar (not installed).") != std::string::npos &&
              some.find("Biography (not installed)") == std::string::npos &&
              some.find("SimPlaylist (not installed)") == std::string::npos,
          "\"(not installed)\" after the dashed ones only");
    CHECK(panelName("X", false) == "X (not installed)" && panelName("X", true) == "X", "panelName");
}

}  // namespace

int main() {
    checkReference();
    checkCardAndPopover();
    for (const auto &size : std::vector<std::pair<double, double>>{
             {176, 110}, {600, 375}, {1280, 800}, {320, 200}, {440, 275}, {900, 500}, {500, 700}, {2560, 1600}}) {
        checkInvariants(size.first, size.second);
    }
    checkDegenerate();
    checkInstalled();
    TEST_MAIN_END();
}
