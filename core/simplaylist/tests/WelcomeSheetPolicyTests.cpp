//
//  WelcomeSheetPolicyTests.cpp
//  foo_simplaylist_mac
//
//  The welcome sheet's rules (core/simplaylist/WelcomeSheetPolicy.h, p8-design Z3, 4.1-4.7, with L1 and L8; p9-design P9-2: the look
//  only). The step: each reason to wait, in its order, the panel chosen (the key window's first, else the first visible),
//  and one sheet at a time, again after a Closed this session. The preselection, the same for every install (L1): the
//  style, row size and tile size as the panels read them. The writes: Skip, Done unchanged, each single change, all
//  changes, Closed, reopened from Preferences (welcome_seen already 1, or a later 2); welcome_seen last and at most once;
//  only the size key the chosen style shows; against the show-time snapshot (L8). With the Browsing switch stored at 1
//  (or 0, 7, absent), no answer writes it or any other key the sheet has no control for (P9-2). Then a sweep over
//  snapshots, choices, answers and welcome_seen: what Done writes, applied to the snapshot, preselects the choice, and
//  nothing is written that wasn't changed. The size pop-up per style, with Preferences' titles and values, and the texts
//  of 4.2, one wording, with nothing left of the Double-click choice. From Z5, what Done says in the console: each write's
//  words, "kept as it was", and a word for every choice a Done can write. The live preview (D310): the look for each choice
//  (Done's display writes, each as the loader reads it), equal over every snapshot, choice and value changed elsewhere to
//  what a panel loads once Done's writes are stored; which panels preview (in view, the global style, no menu's session;
//  previewing already); the coordinator's session (a change with nothing new shows nothing, Done keeps, anything else
//  reverts); and a sheet's life over panels run as the controller runs them: Done draws nothing again and reverts nothing,
//  Skip and the quit put each previewing panel back at its pin exactly, a panel that lands or comes into view joins at the
//  next change, jl_style and a menu's session are left alone; a panel scrolled or showing another playlist between changes
//  keeps what it shows through the next change, Skip and Done, which holds the pin read where the panel is as the switch
//  pin; a panel whose rows reload with nothing moving on screen keeps the pin the session began with through the next
//  change, Skip (exactly where it began) and Done (that pin as the switch pin), D313. A panel that goes while the sheet is up
//  isn't tested: the coordinator's walk and the controller's lifetime are SDK-side (see "a sheet's life: Done"). Which
//  panels preview by their playlist's kind (display-profiles design A.5): a kind in a style of its own is left alone as
//  jl_style is, one at Same as Playlists begins, and a session under way ends when the pin goes off Main (I2). Compiled
//  standalone (no SDK); gating phase of Scripts/build.sh.
//
// TEST_DEPS: core/simplaylist/SimPlaylistSettings.cpp

#include "simplaylist/KindStyle.h"
#include "simplaylist/WelcomeSheetPolicy.h"
#include "TestHarness.h"

#include <climits>
#include <cstdint>
#include <cstring>
#include <map>
#include <optional>
#include <string>
#include <vector>

using namespace jl::simplaylist;

namespace {

#define CHECK_STR(actual, expected, what)                                        \
    do {                                                                         \
        g_checks++;                                                              \
        const std::string chk_a = (actual), chk_e = (expected);                  \
        if (chk_a != chk_e) {                                                    \
            FAIL_AT(__FILE__, __LINE__, "%s: got \"%s\", expected \"%s\"", what, \
                    chk_a.c_str(), chk_e.c_str());                               \
        }                                                                        \
    } while (0)

// The config key each write goes to, as the coordinator's configKeyOf names it.
const char *keyName(WelcomeKey key) {
    switch (key) {
        case WelcomeKey::DisplayStyle:
            return "display_style";
        case WelcomeKey::DisplaySize:
            return "display_size";
        case WelcomeKey::GridTileSize:
            return "grid_tile_size";
        case WelcomeKey::WelcomeSeen:
            return "welcome_seen";
    }
    return "?";
}

// "key=value key=value", in the plan's order; "" for none.
std::string describe(const WelcomeWritePlan &plan) {
    std::string out;
    for (const WelcomeWrite &write : plan.writes) {
        if (!out.empty()) out += " ";
        out += keyName(write.key);
        out += "=" + std::to_string(write.value);
    }
    return out;
}

const char *stepName(WelcomeStep step) {
    switch (step) {
        case WelcomeStep::Quitting:
            return "quitting";
        case WelcomeStep::Answered:
            return "answered";
        case WelcomeStep::Showing:
            return "showing";
        case WelcomeStep::NoPanel:
            return "no_panel";
        case WelcomeStep::Hidden:
            return "hidden";
        case WelcomeStep::Busy:
            return "busy";
        case WelcomeStep::Show:
            return "show";
    }
    return "?";
}

// "show@1", "busy@0", "hidden": the step and, when set, the panel chosen.
std::string describe(const WelcomeStepResult &result) {
    std::string out = stepName(result.step);
    if (result.panel) out += "@" + std::to_string(*result.panel);
    return out;
}

WelcomePanel visible(bool key = false) {
    WelcomePanel panel;
    panel.keyWindow = key;
    return panel;
}

WelcomePanel hiddenView() {
    WelcomePanel panel;
    panel.viewHidden = true;
    return panel;
}

WelcomePanel offScreen() {
    WelcomePanel panel;
    panel.windowVisible = false;
    return panel;
}

WelcomePanel inDock() {
    WelcomePanel panel;
    panel.windowMiniaturized = true;
    return panel;
}

WelcomeSituation situation(std::vector<WelcomePanel> panels) {
    WelcomeSituation s;
    s.panels = std::move(panels);
    return s;
}

WelcomeStored stored(int64_t style, int64_t size, int64_t tile) {
    WelcomeStored s;
    s.displayStyle = style;
    s.displaySize = size;
    s.gridTileSize = tile;
    return s;
}

WelcomeValues values(int64_t style, int64_t rowSize, int64_t tileSize) {
    WelcomeValues v;
    v.style = style;
    v.rowSize = rowSize;
    v.tileSize = tileSize;
    return v;
}

// The snapshot after the plan's writes, as the store would hold them.
WelcomeStored applied(WelcomeStored s, const WelcomeWritePlan &plan, int64_t *welcomeSeen) {
    for (const WelcomeWrite &write : plan.writes) {
        switch (write.key) {
            case WelcomeKey::DisplayStyle:
                s.displayStyle = write.value;
                break;
            case WelcomeKey::DisplaySize:
                s.displaySize = write.value;
                break;
            case WelcomeKey::GridTileSize:
                s.gridTileSize = write.value;
                break;
            case WelcomeKey::WelcomeSeen:
                *welcomeSeen = write.value;
                break;
        }
    }
    return s;
}

int countKey(const WelcomeWritePlan &plan, WelcomeKey key) {
    int n = 0;
    for (const WelcomeWrite &write : plan.writes) n += write.key == key;
    return n;
}

// --- The live preview (D310) ---

// A row size's row height, as shared/UIStyles.h's rowHeight gives it: 19, 22, 26, and Normal's for anything else.
double rowHeightOf(int64_t size) {
    return size == 0 ? 19 : size == 2 ? 26 : 22;
}

// The settings a panel loads from these stored values, as the loader reads the three keys; the rest at their defaults.
SimPlaylistSettings loaded(const WelcomeStored &s) {
    SimPlaylistSettings settings;
    settings.displaySize = (int64_t)s.displaySize;
    settings.rowHeight = rowHeightOf(settings.displaySize);
    settings.headerHeight = groupHeaderHeight(settings.rowHeight, settings.headerStyle, settings.groupHeaderSpacing);
    settings.displayStyle = acceptedDisplayStyle(s.displayStyle);
    settings.gridTileSize = acceptedGridTileSize(s.gridTileSize);
    return settings;
}

// The column header above the list in List only, at its normal height, as the controller's showsColumnHeaderFor: has it.
double headerTop(const SimPlaylistSettings &settings) {
    return styleShowsColumnHeader(settings.displayStyle) ? 28 : 0;
}

// "style=1 size=2/26 tile=0", "" for an empty look.
std::string describe(const PreviewLook &look) {
    std::string out;
    auto add = [&out](const std::string &word) { out += (out.empty() ? "" : " ") + word; };
    if (look.displayStyle) add("style=" + std::to_string(*look.displayStyle));
    if (look.displaySize) add("size=" + std::to_string(*look.displaySize) + "/" + std::to_string((int)look.rowHeight));
    if (look.gridTileSize) add("tile=" + std::to_string(*look.gridTileSize));
    return out;
}

// A panel as the controller runs the welcome sheet's preview on it (SimPlaylistController+Styles.mm's welcomePreviewShow:
// and welcomePreviewEndKeeping:), its session the menu's StylePreview, its draws counted. The panel stays in use while the
// sheet is up: it can scroll or show another playlist between two changes, and its pin is read again then
// (welcomePreviewFollow); its rows can reload with nothing moving on screen, and the pin holds through that (D313). Done's
// keep holds the session's pin as D190's switch pin.
struct PreviewPanel {
    std::optional<DisplayStyle> layoutStyle;  // jl_style
    bool visible = true;
    StylePreview session;
    StyleSwitchPin switchPin;
    SimPlaylistSettings shown;
    ScrollAnchor at{10, -40};
    int playlist = 0;     // the playlist on screen
    int pinPlaylist = 0;  // the one the session's pin was read in
    ViewportMark mark;    // where the viewport stands: a push moves its generation, a scroll its top
    static constexpr double kRowPitch = 22;  // the rows' pitch, for where a track is on screen
    int applies = 0;
    int reverts = 0;
    int anchorless = 0;   // steps applied with no anchor, the pin read in another playlist: they land on other tracks

    explicit PreviewPanel(const SimPlaylistSettings &stored, bool inView = true,
                          std::optional<DisplayStyle> layout = std::nullopt)
        : layoutStyle(layout), visible(inView), shown(withLayoutStyle(stored, layout)) {}

    WelcomePreviewPanel state() const {
        WelcomePreviewPanel panel;
        panel.previewing = session.active() && session.owner() == StylePreviewOwner::Welcome;
        panel.otherPreview = session.active() && session.owner() != StylePreviewOwner::Welcome;
        panel.layoutStyle = layoutStyle.has_value();
        panel.visible = visible;
        return panel;
    }
    // A step through the settings path with the pin's anchor, none in another playlist than the pin's.
    void apply(const StylePreviewStep &step) {
        if (diffSettings(shown, step.settings) == 0) return;
        applies++;
        shown = step.settings;
        mark.generation++;
        if (playlist != pinPlaylist) {
            anchorless++;
            return;
        }
        at = step.anchor;
    }
    // A SettingsChanged: the load through the session's overlay, folded through jl_style, at the capture.
    void load(const SimPlaylistSettings &stored) {
        const SimPlaylistSettings next = withLayoutStyle(session.overlay(stored), layoutStyle);
        if (diffSettings(shown, next) == 0) return;
        applies++;
        shown = next;
        mark.generation++;
    }
    // Where a track is on screen, as -offsetOfPlaylistIndex:offset: reads it: the rows kRowPitch apart from the one at.
    std::optional<double> offsetOfTrack(size_t index) const {
        return at.offset - ((double)index - (double)at.index) * kRowPitch;
    }
    auto offsetOf() const {
        return [this](size_t index) { return offsetOfTrack(index); };
    }
    // The rows reloaded with nothing moved on screen: a regroup that found the same groups (playback statistics noting
    // the playing track), which moves only the layout's generation; or one above the view, which the session holds the
    // viewport's top track through to the pixel, so the clip's top and the document's height move too.
    void reload(bool regroupAbove) {
        mark.generation++;
        if (regroupAbove) {
            mark.top += 28;
            mark.documentHeight += 28;
        }
    }
    // The user scrolls the panel, or shows another playlist on it, which opens where it was left.
    void scroll(const ScrollAnchor &to) {
        at = to;
        mark.top += 1000;
    }
    void showPlaylist(int list, const ScrollAnchor &restored) {
        playlist = list;
        at = restored;
        mark.generation++;
    }
    // The pin where the panel is, in the playlist on screen.
    StylePin readPin() {
        pinPlaylist = playlist;
        return pinOfItem(at, shown.displayStyle, headerTop(shown));
    }
    void repinIfMoved() {
        if (!session.pinHolds(mark, playlist == pinPlaylist, offsetOf())) session.repin(readPin());
    }
    void show(const PreviewLook &look, const SimPlaylistSettings &stored) {
        switch (welcomePreviewStep(state())) {
            case WelcomePreviewStep::None:
                return;
            case WelcomePreviewStep::Begin:
                if (look == PreviewLook{}) return;
                session.begin(readPin(), StylePreviewOwner::Welcome);
                break;
            case WelcomePreviewStep::Show:
                if (session.look() && *session.look() == look) return;
                repinIfMoved();
                break;
        }
        apply(session.previewLook(stored, look, headerTop));
        session.landed(mark, offsetOf());
    }
    void end(bool keep, const SimPlaylistSettings &stored) {
        if (!state().previewing) return;
        repinIfMoved();
        if (keep) {
            if (const std::optional<StylePreviewStep> step = session.keep(stored, headerTop)) apply(*step);
            switchPin.holdCommitted(session.pin(), mark, playlist == pinPlaylist);
            session.end(StylePreviewOwner::Welcome);
            return;
        }
        if (const std::optional<StylePreviewStep> step = session.revert(stored, headerTop, StylePreviewOwner::Welcome)) {
            reverts++;
            apply(*step);
        }
    }
};

// The coordinator's side: a change of the controls to every panel, if the session has something new.
void change(WelcomePreview &preview, std::vector<PreviewPanel *> &panels, const WelcomeValues &chosen,
            const WelcomeStored &snapshot, const SimPlaylistSettings &stored) {
    const PreviewLook look = welcomePreviewLook(chosen, snapshot, rowHeightOf);
    if (!preview.change(look)) return;
    for (PreviewPanel *panel : panels) panel->show(look, stored);
}

}  // namespace

int main() {
    g_context = "the version";
    CHECK_EQ(kWelcomeSheetVersion, 1, "2.0's sheet is version 1");
    CHECK(!welcomeAnswered(0), "absent (0): not answered");
    CHECK(!welcomeAnswered(-1), "a negative value: not answered");
    CHECK(!welcomeAnswered(INT64_MIN), "the lowest value: not answered");
    CHECK(welcomeAnswered(1), "1: answered");
    CHECK(welcomeAnswered(2), "a later sheet's answer: answered here too");
    CHECK(welcomeAnswered(INT64_MAX), "the highest value: answered");

    // --- The step (4.1) ---

    g_context = "the step: each reason";
    {
        struct Row {
            WelcomeSituation situation;
            const char *expected;
            const char *what;
        };
        WelcomeSituation quitting = situation({visible()});
        quitting.quitting = true;
        WelcomeSituation quittingAnswered = quitting;
        quittingAnswered.welcomeSeen = 1;
        WelcomeSituation answered = situation({visible()});
        answered.welcomeSeen = 1;
        WelcomeSituation answeredLater = answered;
        answeredLater.welcomeSeen = 2;
        WelcomeSituation answeredUp = answered;
        answeredUp.sheetUp = true;
        WelcomeSituation up = situation({visible()});
        up.sheetUp = true;
        WelcomeSituation upNoPanel = situation({});
        upNoPanel.sheetUp = true;
        WelcomeSituation modal = situation({visible()});
        modal.appModal = true;
        WelcomeSituation modalHidden = situation({hiddenView()});
        modalHidden.appModal = true;
        WelcomePanel withSheet = visible();
        withSheet.windowHasSheet = true;
        WelcomePanel inTransition = visible();
        inTransition.windowInFullScreenTransition = true;
        WelcomeSituation negative = situation({visible()});
        negative.welcomeSeen = -3;

        const Row rows[] = {
            {quitting, "quitting", "quitting: never"},
            {quittingAnswered, "quitting", "quitting comes first, answered or not"},
            {answered, "answered", "welcome_seen 1: never"},
            {answeredLater, "answered", "a later sheet's answer: never"},
            {answeredUp, "answered", "answered, with the sheet reopened from Preferences: the automatic one never"},
            {up, "showing", "the sheet is up: no second one"},
            {upNoPanel, "showing", "the sheet is up (Preferences'), no panel: no second one"},
            {situation({}), "no_panel", "nothing landed yet: wait"},
            {situation({hiddenView()}), "hidden", "a panel in a hidden tab doesn't count"},
            {situation({offScreen()}), "hidden", "a window off screen doesn't count"},
            {situation({inDock()}), "hidden", "a window in the Dock doesn't count"},
            {situation({hiddenView(), offScreen(), inDock()}), "hidden", "none of three visible: wait"},
            {modalHidden, "hidden", "no visible panel comes before the modal session"},
            {situation({withSheet}), "busy@0", "the window has a sheet already: wait"},
            {situation({inTransition}), "busy@0", "the window is entering or leaving full screen: wait"},
            {modal, "busy@0", "an app-modal session: wait"},
            {situation({visible()}), "show@0", "one visible panel: show on it"},
            {negative, "show@0", "a negative welcome_seen isn't an answer"},
        };
        for (const Row &row : rows) CHECK_STR(describe(welcomeStep(row.situation)), row.expected, row.what);
    }

    g_context = "the step: the panel chosen";
    {
        struct Row {
            std::vector<WelcomePanel> panels;
            const char *expected;
            const char *what;
        };
        WelcomePanel keyHidden = hiddenView();
        keyHidden.keyWindow = true;
        WelcomePanel keyInDock = inDock();
        keyInDock.keyWindow = true;
        WelcomePanel keyWithSheet = visible(true);
        keyWithSheet.windowHasSheet = true;
        WelcomePanel otherWithSheet = visible();
        otherWithSheet.windowHasSheet = true;
        const Row rows[] = {
            {{visible(), visible()}, "show@0", "two visible, neither in the key window: the first seen"},
            {{visible(), visible(true)}, "show@1", "the key window's panel before the first seen"},
            {{visible(true), visible(true)}, "show@0", "two in the key window: the first of them"},
            {{hiddenView(), visible()}, "show@1", "a hidden first panel is passed over"},
            {{keyHidden, visible()}, "show@1", "a hidden panel in the key window isn't chosen"},
            {{keyInDock, visible()}, "show@1", "nor one whose window is in the Dock"},
            {{offScreen(), inDock(), visible(), visible(true)}, "show@3", "the key window's panel among four"},
            {{keyWithSheet, visible()}, "busy@0", "the key window's panel, its window busy: wait, not another window"},
            {{otherWithSheet, visible(true)}, "show@1", "a sheet on a window not chosen doesn't matter"},
        };
        for (const Row &row : rows) CHECK_STR(describe(welcomeStep(situation(row.panels))), row.expected, row.what);
        for (const Row &row : rows) {
            const std::optional<std::size_t> chosen = welcomeChosenPanel(row.panels);
            CHECK(chosen.has_value(), "a visible panel is always chosen");
            if (chosen) CHECK(welcomePanelVisible(row.panels[*chosen]), "the panel chosen is visible");
        }
        CHECK(!welcomeChosenPanel({}).has_value(), "none of none");
        CHECK(!welcomeChosenPanel({hiddenView(), offScreen(), inDock()}).has_value(), "none of the hidden");
        CHECK(welcomePanelVisible(WelcomePanel{}), "a panel as defaulted is visible");
    }

    g_context = "the step: shown once";
    {
        // The first landed() of a visible panel: show. While the sheet is up, nothing else shows it.
        WelcomeSituation s = situation({visible()});
        CHECK_STR(describe(welcomeStep(s)), "show@0", "first check: show");
        s.sheetUp = true;
        CHECK_STR(describe(welcomeStep(s)), "showing", "the sheet up: no second");
        s.panels.push_back(visible(true));
        CHECK_STR(describe(welcomeStep(s)), "showing", "a second panel landing while it's up: no second");
        s.appModal = true;
        CHECK_STR(describe(welcomeStep(s)), "showing", "nor while a modal session runs");
        s.appModal = false;
        // Done or Skip: welcome_seen written, the sheet down. Never again this process.
        WelcomeSituation answered = s;
        answered.sheetUp = false;
        answered.welcomeSeen = kWelcomeSheetVersion;
        CHECK_STR(describe(welcomeStep(answered)), "answered", "answered: never again");
        // Closed (the window went, L8): nothing written, the sheet down. The next check this session may show it.
        WelcomeSituation closed = s;
        closed.sheetUp = false;
        CHECK_STR(describe(welcomeStep(closed)), "show@1",
                  "after Closed: again this session, on the key window's panel");
        closed.panels = {};
        CHECK_STR(describe(welcomeStep(closed)), "no_panel", "after Closed with every panel gone: wait for one");
    }

    g_context = "the step: order";
    // Every combination of the flags, with and without a visible panel: the first reason in the enum's order wins.
    for (int bits = 0; bits < 64; bits++) {
        WelcomeSituation s;
        s.quitting = bits & 1;
        s.welcomeSeen = (bits & 2) ? 1 : 0;
        s.sheetUp = bits & 4;
        s.appModal = bits & 8;
        if (bits & 16) s.panels.push_back((bits & 32) ? visible() : hiddenView());
        WelcomeStep expected = WelcomeStep::Show;
        if (s.quitting) {
            expected = WelcomeStep::Quitting;
        } else if (s.welcomeSeen >= 1) {
            expected = WelcomeStep::Answered;
        } else if (s.sheetUp) {
            expected = WelcomeStep::Showing;
        } else if (s.panels.empty()) {
            expected = WelcomeStep::NoPanel;
        } else if (!(bits & 32)) {
            expected = WelcomeStep::Hidden;
        } else if (s.appModal) {
            expected = WelcomeStep::Busy;
        }
        const WelcomeStepResult result = welcomeStep(s);
        CHECK(result.step == expected, "the first reason wins");
        const bool hasPanel = expected == WelcomeStep::Show || expected == WelcomeStep::Busy;
        CHECK(result.panel.has_value() == hasPanel, "a panel for Show and Busy only");
    }

    // --- The preselection (P8-5, L1) ---

    g_context = "preselection: the look";
    {
        CHECK(welcomePreselection(WelcomeStored{}) == values(kDisplayStyleList, 1, 1),
              "nothing stored: List, Normal rows, Medium tiles");
        struct Row {
            int64_t style, size, tile;
            int64_t expectedStyle, expectedSize, expectedTile;
            const char *what;
        };
        const Row rows[] = {
            {0, 0, 0, kDisplayStyleList, 0, 0, "List, Compact, Small"},
            {1, 1, 1, kDisplayStyleRows, 1, 1, "Rows, Normal, Medium"},
            {2, 2, 2, kDisplayStyleGrid, 2, 2, "Grid, Large, Large"},
            {3, 3, 3, kDisplayStyleList, 1, 2, "out of range: List (the loader), Normal (as drawn), Large (clamped)"},
            {-1, -1, -1, kDisplayStyleList, 1, 0, "negative: List, Normal, Small"},
            {99, 99, 99, kDisplayStyleList, 1, 2, "far out: List, Normal, Large"},
            {INT64_MIN, INT64_MAX, INT64_MIN, kDisplayStyleList, 1, 0, "the extremes"},
        };
        for (const Row &row : rows) {
            const WelcomeValues v = welcomePreselection(stored(row.style, row.size, row.tile));
            CHECK_EQ(v.style, row.expectedStyle, row.what);
            CHECK_EQ(v.rowSize, row.expectedSize, row.what);
            CHECK_EQ(v.tileSize, row.expectedTile, row.what);
            CHECK_EQ(v.style, acceptedDisplayStyle(row.style), "the style as the loader reads it");
            CHECK_EQ(v.tileSize, acceptedGridTileSize(row.tile), "the tile size as the loader reads it");
        }
        // The row size as the panels draw it: the row height the loader computes for the stored value is the one the
        // preselected item gives.
        for (int64_t size : {int64_t(-5), int64_t(-1), int64_t(0), int64_t(1), int64_t(2), int64_t(3), int64_t(40)}) {
            const int64_t item = welcomeRowSize(size);
            CHECK(item >= 0 && item <= 2, "an item of the pop-up");
            CHECK_DOUBLE_EQ(rowsTrackHeight(item), rowsTrackHeight((int64_t)size), "drawn the same in Rows");
        }
    }

    // --- The size pop-up (4.2) ---

    g_context = "the size pop-up per style";
    {
        for (int64_t style : {int64_t(kDisplayStyleList), int64_t(kDisplayStyleRows), int64_t(-1), int64_t(3)}) {
            const WelcomeSizeControl c = welcomeSizeControl(style);
            CHECK_STR(c.label, "Row size:", "List, Rows and anything read as List: Row size");
            CHECK_STR(c.titles[0], "Compact", "Preferences' Row Size titles");
            CHECK_STR(c.titles[1], "Normal", "Preferences' Row Size titles");
            CHECK_STR(c.titles[2], "Large", "Preferences' Row Size titles");
            CHECK(c.key == WelcomeKey::DisplaySize, "writes display_size");
        }
        const WelcomeSizeControl grid = welcomeSizeControl(kDisplayStyleGrid);
        CHECK_STR(grid.label, "Tile size:", "Grid: Tile size");
        CHECK_STR(grid.titles[0], "Small Tiles", "Grid's titles");
        CHECK_STR(grid.titles[1], "Medium Tiles", "Grid's titles");
        CHECK_STR(grid.titles[2], "Large Tiles", "Grid's titles");
        CHECK(grid.key == WelcomeKey::GridTileSize, "writes grid_tile_size");
        CHECK_EQ(prefsItemCount(DisplayStylePrefsControl::GridTileSize), 3, "Preferences' Grid pop-up has three items");
        for (int64_t item = 0; item < 3; item++) {
            CHECK_STR(grid.titles[item], prefsItemTitle(DisplayStylePrefsControl::GridTileSize, item),
                      "the titles of Preferences' Grid pop-up");
            const std::optional<DisplayStyleKeyWrite> write =
                prefsItemKeyWrite(DisplayStylePrefsControl::GridTileSize, item);
            CHECK(write && write->key == DisplayStyleKey::GridTileSize && write->value == item,
                  "item i stores grid_tile_size i, as Preferences' Grid pop-up does");
        }
        CHECK_EQ(welcomeSizeValue(values(kDisplayStyleList, 0, 2)), 0, "List shows the row size");
        CHECK_EQ(welcomeSizeValue(values(kDisplayStyleRows, 2, 0)), 2, "Rows shows the row size");
        CHECK_EQ(welcomeSizeValue(values(kDisplayStyleGrid, 0, 2)), 2, "Grid shows the tile size");
        CHECK(welcomeDisplayStyleKey(WelcomeKey::DisplayStyle) == DisplayStyleKey::DisplayStyle,
              "display_style through storeDisplayStyleKeyWrite");
        CHECK(welcomeDisplayStyleKey(WelcomeKey::GridTileSize) == DisplayStyleKey::GridTileSize,
              "grid_tile_size through storeDisplayStyleKeyWrite");
        CHECK(!welcomeDisplayStyleKey(WelcomeKey::DisplaySize), "display_size not");
        CHECK(!welcomeDisplayStyleKey(WelcomeKey::WelcomeSeen), "welcome_seen not");
        // The Style pop-up is Preferences': three items, item i being style i.
        CHECK_EQ(prefsItemCount(DisplayStylePrefsControl::Style), 3, "three styles");
        for (int64_t item = 0; item < 3; item++) {
            const std::optional<DisplayStyleKeyWrite> write = prefsItemKeyWrite(DisplayStylePrefsControl::Style, item);
            CHECK(write && write->key == DisplayStyleKey::DisplayStyle && write->value == item,
                  "Style item i stores display_style i");
        }
    }

    // --- What each answer writes (4.3, L8) ---

    g_context = "writes: the table";
    {
        const WelcomeStored base = stored(kDisplayStyleList, 1, 1);
        const WelcomeValues unchanged = welcomePreselection(base);
        struct Row {
            WelcomeOutcome outcome;
            WelcomeValues chosen;
            WelcomeStored snapshot;
            int64_t welcomeSeen;
            const char *expected;
            bool postSettingsChanged;
            const char *what;
        };
        const WelcomeOutcome done = WelcomeOutcome::Done, skip = WelcomeOutcome::Skip, closed = WelcomeOutcome::Closed;
        const int64_t list = kDisplayStyleList, rowsStyle = kDisplayStyleRows, grid = kDisplayStyleGrid;
        const Row rows[] = {
            {skip, unchanged, base, 0, "welcome_seen=1", false, "Skip"},
            {skip, values(grid, 2, 2), base, 0, "welcome_seen=1", false, "Skip after moving every control: only welcome_seen"},
            {done, unchanged, base, 0, "welcome_seen=1", false, "Done, nothing changed"},
            {done, values(rowsStyle, 1, 1), base, 0, "display_style=1 welcome_seen=1", true, "Done, style changed"},
            {done, values(list, 2, 1), base, 0, "display_size=2 welcome_seen=1", true, "Done, row size changed"},
            {done, values(rowsStyle, 2, 1), stored(1, 1, 1), 0, "display_size=2 welcome_seen=1", true,
             "Done, row size changed in Rows"},
            {done, values(grid, 1, 0), stored(2, 1, 1), 0, "grid_tile_size=0 welcome_seen=1", true,
             "Done, tile size changed in Grid"},
            {done, values(rowsStyle, 0, 1), base, 0, "display_style=1 display_size=0 welcome_seen=1", true,
             "Done, all changes (Rows)"},
            {done, values(grid, 1, 2), base, 0, "display_style=2 grid_tile_size=2 welcome_seen=1", true,
             "Done, all changes (Grid)"},
            {done, values(list, 0, 2), stored(2, 1, 1), 0, "display_style=0 display_size=0 welcome_seen=1", true,
             "Done, all changes back to List"},
            // Only the size key the chosen style shows.
            {done, values(grid, 2, 1), base, 0, "display_style=2 welcome_seen=1", true,
             "Grid chosen with the row size moved first: the row size hidden, not written"},
            {done, values(list, 1, 0), stored(2, 1, 1), 0, "display_style=0 welcome_seen=1", true,
             "List chosen with the tile size moved first: not written"},
            {done, values(grid, 1, 1), base, 0, "display_style=2 welcome_seen=1", true,
             "Grid chosen, tile size as stored: only the style"},
            // Closed writes nothing, whatever was chosen.
            {closed, unchanged, base, 0, "", false, "Closed"},
            {closed, values(grid, 2, 2), base, 0, "", false, "Closed after moving every control"},
            // Reopened from Preferences: welcome_seen is already 1.
            {skip, unchanged, base, 1, "", false, "reopened, Skip: nothing"},
            {done, unchanged, base, 1, "", false, "reopened, Done unchanged: nothing"},
            {done, values(rowsStyle, 2, 1), base, 1, "display_style=1 display_size=2", true,
             "reopened, look changed: only the differences"},
            {closed, values(rowsStyle, 2, 1), base, 1, "", false, "reopened, Closed"},
            {skip, unchanged, base, 2, "", false, "a later sheet's answer: never lowered"},
            {done, values(list, 2, 1), base, 2, "display_size=2", true, "a later sheet's answer, Done: not lowered"},
            {skip, unchanged, base, -4, "welcome_seen=1", false, "a negative welcome_seen: answered now"},
        };
        for (const Row &row : rows) {
            const WelcomeWritePlan plan = welcomeWrites(row.outcome, row.chosen, row.snapshot, row.welcomeSeen);
            CHECK_STR(describe(plan), row.expected, row.what);
            CHECK(plan.postSettingsChanged == row.postSettingsChanged, row.what);
        }
    }

    g_context = "writes: the Browsing switch stored at 1 (P9-2)";
    {
        // A profile from testing holds jl.browsing.enabled at 1 (D250). The sheet has no control for it and reads none, so
        // neither Skip nor Done writes it. A store holding the switch at 1 (and, as other profiles may, at 0 or a stray 7)
        // beside the look's keys gets each plan's writes by their config keys, as the coordinator makes them: every write
        // goes to one of the sheet's four keys, and the switch reads as it was after each answer.
        using Store = std::map<std::string, int64_t>;
        auto answered = [](Store store, const WelcomeWritePlan &plan, bool *foreign) {
            for (const WelcomeWrite &write : plan.writes) {
                const std::string name = keyName(write.key);
                if (name != "display_style" && name != "display_size" && name != "grid_tile_size" &&
                    name != "welcome_seen") {
                    *foreign = true;
                }
                store[name] = write.value;
            }
            return store;
        };
        const Store daily = {{"jl.browsing.enabled", 1}, {"display_style", 0}, {"display_size", 1}, {"grid_tile_size", 1}};
        bool foreign = false;
        Store after = answered(daily, welcomeWrites(WelcomeOutcome::Skip, values(kDisplayStyleRows, 2, 1),
                                                    stored(kDisplayStyleList, 1, 1), 0),
                               &foreign);
        CHECK(!foreign && after == Store({{"jl.browsing.enabled", 1}, {"display_style", 0}, {"display_size", 1},
                                          {"grid_tile_size", 1}, {"welcome_seen", 1}}),
              "stored mode 1, Skip with the look moved: welcome_seen only, the switch still 1");
        after = answered(daily, welcomeWrites(WelcomeOutcome::Done, values(kDisplayStyleRows, 1, 1),
                                              stored(kDisplayStyleList, 1, 1), 0),
                         &foreign);
        CHECK(!foreign && after == Store({{"jl.browsing.enabled", 1}, {"display_style", 1}, {"display_size", 1},
                                          {"grid_tile_size", 1}, {"welcome_seen", 1}}),
              "stored mode 1, Done with a style change: display_style and welcome_seen, the switch still 1");
        int64_t answers = 0;
        bool switchOk = true;
        for (int64_t mode : {int64_t(1), int64_t(0), int64_t(7)})
        for (WelcomeOutcome outcome : {WelcomeOutcome::Skip, WelcomeOutcome::Done})
        for (int64_t style : {int64_t(0), int64_t(1), int64_t(2)})
        for (int64_t cs = 0; cs < 3; cs++)
        for (int64_t cr = 0; cr < 3; cr++)
        for (int64_t ct = 0; ct < 3; ct++)
        for (int64_t seen : {int64_t(0), int64_t(1)}) {
            const Store before = {
                {"jl.browsing.enabled", mode}, {"display_style", style}, {"display_size", 1}, {"grid_tile_size", 1}};
            const Store result =
                answered(before, welcomeWrites(outcome, values(cs, cr, ct), stored(style, 1, 1), seen), &foreign);
            if (result.at("jl.browsing.enabled") != mode) switchOk = false;
            answers++;
        }
        CHECK(answers == (int64_t)3 * 2 * 3 * 3 * 3 * 3 * 2, "every combination ran");
        CHECK(!foreign, "every write is display_style, a size key or welcome_seen");
        CHECK(switchOk, "the switch reads as it was stored after every Skip and Done");
    }

    g_context = "writes: against the snapshot (L8)";
    {
        // A stored value no control offers stays as it is while its control is left alone, and reads as what's shown.
        struct Row {
            WelcomeStored snapshot;
            const char *what;
        };
        const Row rows[] = {
            {stored(5, 1, 1), "a later build's style, shown as List"},
            {stored(0, 9, 1), "a display_size no build wrote, shown as Normal"},
            {stored(1, -2, 1), "a negative display_size in Rows, shown as Normal"},
            {stored(2, 1, 5), "a tile size above Large, shown as Large"},
            {stored(2, 1, -1), "a negative tile size, shown as Small"},
            {stored(7, 9, 9), "all of them at once"},
        };
        for (const Row &row : rows) {
            const WelcomeValues shown = welcomePreselection(row.snapshot);
            CHECK_STR(describe(welcomeWrites(WelcomeOutcome::Done, shown, row.snapshot, 0)), "welcome_seen=1",
                      row.what);
        }
        // The snapshot is what the sheet showed: a value changed elsewhere while the sheet was up (the store now holds
        // Grid) isn't undone by a Done that left its control alone.
        const WelcomeStored atShow = stored(kDisplayStyleList, 1, 1);
        const WelcomeValues chosen = values(kDisplayStyleList, 2, 1);
        CHECK_STR(describe(welcomeWrites(WelcomeOutcome::Done, chosen, atShow, 0)), "display_size=2 welcome_seen=1",
                  "only the row size the user moved, not the style, which the store may hold differently by now");
        // A choice the controls can't hold (a caller's mistake) reads as the nearest they can.
        CHECK_STR(describe(welcomeWrites(WelcomeOutcome::Done, values(9, 7, 1), atShow, 0)), "welcome_seen=1",
                  "a style read as List, a row size read as Normal: nothing changed");
        CHECK_STR(describe(welcomeWrites(WelcomeOutcome::Done, values(kDisplayStyleGrid, 1, 8), atShow, 0)),
                  "display_style=2 grid_tile_size=2 welcome_seen=1",
                  "a tile size clamped to Large, as the loader reads it");
    }

    g_context = "writes: the sweep";
    {
        // Snapshots: the style, row size and tile size over valid and stray values. Choices: every value the controls
        // hold. Answers and welcome_seen: all of them.
        const int64_t styles[] = {0, 1, 2, 5};
        const int64_t sizes[] = {0, 1, 2, 9};
        const int64_t tiles[] = {0, 1, 2, -1};
        const WelcomeOutcome outcomes[] = {WelcomeOutcome::Done, WelcomeOutcome::Skip, WelcomeOutcome::Closed};
        const int64_t seens[] = {0, 1, 2};
        int64_t plans = 0;
        bool orderOk = true, onceOk = true, seenOk = true, flagsOk = true, roundTripOk = true;
        bool hiddenOk = true, valuesOk = true, closedOk = true, skipOk = true, unchangedOk = true;
        for (int64_t style : styles)
        for (int64_t size : sizes)
        for (int64_t tile : tiles) {
            const WelcomeStored snapshot = stored(style, size, tile);
            const WelcomeValues shown = welcomePreselection(snapshot);
            for (int64_t cs = 0; cs < 3; cs++)
            for (int64_t cr = 0; cr < 3; cr++)
            for (int64_t ct = 0; ct < 3; ct++)
            for (WelcomeOutcome outcome : outcomes)
            for (int64_t seen : seens) {
                const WelcomeValues chosen = values(cs, cr, ct);
                const WelcomeWritePlan plan = welcomeWrites(outcome, chosen, snapshot, seen);
                plans++;

                // Each key at most once, in the order display_style, size key, welcome_seen.
                int lastRank = -1;
                for (const WelcomeWrite &write : plan.writes) {
                    const int rank = write.key == WelcomeKey::DisplayStyle  ? 1
                                     : write.key == WelcomeKey::WelcomeSeen ? 3
                                                                            : 2;
                    if (rank <= lastRank) orderOk = false;
                    lastRank = rank;
                }
                for (WelcomeKey key : {WelcomeKey::DisplayStyle, WelcomeKey::DisplaySize, WelcomeKey::GridTileSize,
                                       WelcomeKey::WelcomeSeen}) {
                    if (countKey(plan, key) > 1) onceOk = false;
                }
                const int sizeKeys = countKey(plan, WelcomeKey::DisplaySize) + countKey(plan, WelcomeKey::GridTileSize);
                if (sizeKeys > 1) onceOk = false;

                // welcome_seen: last, set to this version, exactly when answered now and not before.
                const bool wantSeen = outcome != WelcomeOutcome::Closed && !welcomeAnswered(seen);
                if (countKey(plan, WelcomeKey::WelcomeSeen) != (wantSeen ? 1 : 0)) seenOk = false;
                if (wantSeen && (plan.writes.back().key != WelcomeKey::WelcomeSeen ||
                                 plan.writes.back().value != kWelcomeSheetVersion)) {
                    seenOk = false;
                }

                if (outcome == WelcomeOutcome::Closed && !plan.writes.empty()) closedOk = false;
                if (outcome != WelcomeOutcome::Done && plan.writes.size() != (wantSeen ? 1u : 0u)) skipOk = false;

                for (const WelcomeWrite &write : plan.writes) {
                    if (write.key != WelcomeKey::WelcomeSeen && (write.value < 0 || write.value > 2)) valuesOk = false;
                }

                // The flag says whether a display key is among the writes.
                const bool display = countKey(plan, WelcomeKey::DisplayStyle) + sizeKeys > 0;
                if (plan.postSettingsChanged != display) flagsOk = false;

                // The size key the chosen style hides is never written.
                if (cs == kDisplayStyleGrid ? countKey(plan, WelcomeKey::DisplaySize) != 0
                                            : countKey(plan, WelcomeKey::GridTileSize) != 0) {
                    hiddenOk = false;
                }

                // Done unchanged writes at most welcome_seen.
                if (outcome == WelcomeOutcome::Done && chosen == shown && plan.writes.size() != (wantSeen ? 1u : 0u)) {
                    unchangedOk = false;
                }

                // What Done writes, applied to the snapshot, preselects the choice: the style and the size the pop-up
                // showed; the hidden size stays as it showed.
                if (outcome == WelcomeOutcome::Done) {
                    int64_t seenAfter = seen;
                    const WelcomeValues after = welcomePreselection(applied(snapshot, plan, &seenAfter));
                    if (after.style != chosen.style || welcomeSizeValue(after) != welcomeSizeValue(chosen)) {
                        roundTripOk = false;
                    }
                    const bool tiles = cs == kDisplayStyleGrid;
                    if (tiles ? after.rowSize != shown.rowSize : after.tileSize != shown.tileSize) {
                        roundTripOk = false;
                    }
                    if (!welcomeAnswered(seenAfter)) roundTripOk = false;
                    // A store already holding the result: a second Done of the same choice writes nothing but
                    // welcome_seen, and nothing once answered.
                    int64_t ignored = 0;
                    const WelcomeStored again = applied(snapshot, plan, &ignored);
                    if (!welcomeWrites(WelcomeOutcome::Done, chosen, again, seenAfter).writes.empty()) {
                        roundTripOk = false;
                    }
                }
            }
        }
        CHECK(plans == (int64_t)4 * 4 * 4 * 3 * 3 * 3 * 3 * 3, "every combination ran");
        CHECK(orderOk, "the order: display_style, the size key, welcome_seen");
        CHECK(onceOk, "each key at most once, one size key at most");
        CHECK(seenOk, "welcome_seen last and only when answered now");
        CHECK(closedOk, "Closed writes nothing");
        CHECK(skipOk, "Skip writes welcome_seen alone, or nothing when answered");
        CHECK(valuesOk, "display values the controls hold");
        CHECK(flagsOk, "the flag matches the writes");
        CHECK(hiddenOk, "a hidden size key never written");
        CHECK(unchangedOk, "Done unchanged writes at most welcome_seen");
        CHECK(roundTripOk, "Done's writes read back as the choice, and again write nothing more");
    }

    // --- The live preview (D310) ---

    g_context = "the preview's look";
    {
        const WelcomeStored base = stored(kDisplayStyleList, 1, 1);
        CHECK_STR(describe(welcomePreviewLook(welcomePreselection(base), base, rowHeightOf)), "",
                  "the preselection shows nothing over the stored settings");
        CHECK_STR(describe(welcomePreviewLook(values(kDisplayStyleRows, 1, 1), base, rowHeightOf)), "style=1", "Rows alone");
        CHECK_STR(describe(welcomePreviewLook(values(kDisplayStyleRows, 2, 1), base, rowHeightOf)), "style=1 size=2/26",
                  "Rows and Large rows, with Large's row height");
        CHECK_STR(describe(welcomePreviewLook(values(kDisplayStyleList, 0, 1), base, rowHeightOf)), "size=0/19",
                  "Compact rows alone");
        CHECK_STR(describe(welcomePreviewLook(values(kDisplayStyleGrid, 1, 0), base, rowHeightOf)), "style=2 tile=0",
                  "Grid with small tiles");
        CHECK_STR(describe(welcomePreviewLook(values(kDisplayStyleGrid, 2, 1), base, rowHeightOf)), "style=2",
                  "a row size hidden by the switch to Grid shows as stored, as Done leaves it");
        const WelcomeStored odd = stored(9, 7, 5);
        CHECK_STR(describe(welcomePreviewLook(welcomePreselection(odd), odd, rowHeightOf)), "",
                  "values no control holds: nothing over them until a control moves");
        CHECK_STR(describe(welcomePreviewLook(values(kDisplayStyleList, 2, 2), odd, rowHeightOf)), "size=2/26",
                  "then only what moved");
        // Whatever the snapshot and the choice, the stored settings with the look taken are what a panel loads once Done's
        // writes are stored: Done draws nothing again. The same with a value changed elsewhere while the sheet was up.
        bool sameOk = true;
        bool emptyOk = true;
        int64_t cases = 0;
        for (int64_t style : {-1, 0, 1, 2, 7}) {
            for (int64_t size : {-1, 0, 1, 2}) {
                for (int64_t tile : {-1, 0, 1, 3}) {
                    const WelcomeStored snapshot = stored(style, size, tile);
                    for (int64_t cs = 0; cs < 3; cs++) {
                        for (int64_t cr = 0; cr < 3; cr++) {
                            for (int64_t ct = 0; ct < 3; ct++) {
                                const WelcomeValues chosen = values(cs, cr, ct);
                                const PreviewLook look = welcomePreviewLook(chosen, snapshot, rowHeightOf);
                                const WelcomeWritePlan plan = welcomeWrites(WelcomeOutcome::Done, chosen, snapshot, 0);
                                for (int64_t elsewhere : {(int64_t)-2, (int64_t)0, (int64_t)2}) {
                                    cases++;
                                    WelcomeStored now = snapshot;
                                    if (elsewhere != -2) now.displaySize = elsewhere;
                                    int64_t seen = 0;
                                    const SimPlaylistSettings previewed = applyLook(loaded(now), look);
                                    const SimPlaylistSettings written = loaded(applied(now, plan, &seen));
                                    if (diffSettings(previewed, written) != 0) sameOk = false;
                                }
                                if ((look == PreviewLook{}) != (plan.writes.size() == 1)) emptyOk = false;
                            }
                        }
                    }
                }
            }
        }
        CHECK(cases == (int64_t)5 * 4 * 4 * 27 * 3, "every combination ran");
        CHECK(sameOk, "the look over the stored settings is what Done's writes load as");
        CHECK(emptyOk, "a look shows nothing exactly when Done would write nothing but welcome_seen");
    }

    g_context = "which panels preview";
    {
        const struct {
            bool previewing, otherPreview, layoutStyle, visible;
            WelcomePreviewStep step;
            const char *what;
        } rows[] = {
            {false, false, false, true, WelcomePreviewStep::Begin, "in view, the global style, no session: begins"},
            {false, false, false, false, WelcomePreviewStep::None, "not in view: nothing, until it is at a change"},
            {false, false, true, true, WelcomePreviewStep::None, "jl_style: keeps its own style (W8)"},
            {false, true, false, true, WelcomePreviewStep::None, "a menu's session under way: left alone"},
            {true, false, false, true, WelcomePreviewStep::Show, "previewing: shows the change"},
            {true, false, false, false, WelcomePreviewStep::Show, "previewing, gone out of view: still, so it ends with the rest"},
        };
        for (const auto &row : rows) {
            WelcomePreviewPanel panel;
            panel.previewing = row.previewing;
            panel.otherPreview = row.otherPreview;
            panel.layoutStyle = row.layoutStyle;
            panel.visible = row.visible;
            CHECK(welcomePreviewStep(panel) == row.step, row.what);
        }
    }

    g_context = "which panels preview: by the playlist's kind (display-profiles design A.5)";
    {
        // The widened Begin rule: layoutStyle is set, as the controller's -welcomePreviewPanel sets it, for jl_style or a
        // kind whose style isn't Main's (core/simplaylist/KindStyle.h's welcomeLeavesPanel); a session under way ends separately,
        // when the pin goes off Main (welcomeLookEnds).
        const struct {
            PlaylistKind kind;
            std::optional<DisplayStyle> style;
            StylePinFrom from;
            bool previewing;
            WelcomePreviewStep step;
            bool ends;
            const char *what;
        } rows[] = {
            {PlaylistKind::Main, std::nullopt, StylePinFrom::None, false, WelcomePreviewStep::Begin, false, "Main: begins"},
            {PlaylistKind::Linked, kDisplayStyleRows, StylePinFrom::Kind, false, WelcomePreviewStep::None, false,
             "a linked playlist in Rows: keeps its own style"},
            {PlaylistKind::Linked, std::nullopt, StylePinFrom::None, false, WelcomePreviewStep::Begin, false,
             "a linked playlist at Same as Playlists: begins"},
            {PlaylistKind::Search, std::nullopt, StylePinFrom::None, false, WelcomePreviewStep::Begin, false,
             "the search view at Same as Playlists (its default): begins"},
            {PlaylistKind::Search, kDisplayStyleGrid, StylePinFrom::Kind, false, WelcomePreviewStep::None, false,
             "the search view in Grid: keeps it"},
            {PlaylistKind::Search, kDisplayStyleList, StylePinFrom::Layout, false, WelcomePreviewStep::None, false,
             "jl_style on the search view: keeps it (W8)"},
            {PlaylistKind::Search, kDisplayStyleGrid, StylePinFrom::Kind, true, WelcomePreviewStep::Show, true,
             "previewing when Browsing on took the Browser to the search view's Grid: the session ends (I2)"},
            {PlaylistKind::Search, std::nullopt, StylePinFrom::None, true, WelcomePreviewStep::Show, false,
             "previewing, the search view following: shows the change"},
        };
        for (const auto &row : rows) {
            KindPin pin;
            pin.kind = row.kind;
            pin.style = row.style;
            pin.from = row.from;
            WelcomePreviewPanel panel;
            panel.previewing = row.previewing;
            panel.layoutStyle = welcomeLeavesPanel(row.from == StylePinFrom::Layout, pin);
            panel.visible = true;
            CHECK(welcomePreviewStep(panel) == row.step, row.what);
            CHECK(welcomeLookEnds(pin, row.previewing) == row.ends, row.what);
        }
    }

    g_context = "the coordinator's session";
    {
        WelcomePreview preview;
        PreviewLook rows;
        rows.displayStyle = kDisplayStyleRows;
        CHECK(!preview.active(), "nothing before a change");
        CHECK(!preview.change(PreviewLook{}), "a change that shows nothing doesn't start it");
        CHECK(!preview.end(WelcomeOutcome::Skip, false).has_value(), "an end with nothing previewed: nothing to end");
        CHECK(preview.change(rows), "the first look starts it");
        CHECK(!preview.change(rows), "the same look again: nothing new");
        CHECK(preview.change(PreviewLook{}), "back on the preselection: shown");
        CHECK(preview.active(), "still under way");
        CHECK(preview.end(WelcomeOutcome::Done, false) == WelcomePreviewEnd::Keep, "Done keeps");
        CHECK(!preview.active() && preview.look() == PreviewLook{}, "over");
        preview.change(rows);
        CHECK(preview.end(WelcomeOutcome::Skip, false) == WelcomePreviewEnd::Revert, "Skip reverts");
        preview.change(rows);
        CHECK(preview.end(WelcomeOutcome::Closed, false) == WelcomePreviewEnd::Revert, "closing reverts");
        preview.change(rows);
        CHECK(preview.end(WelcomeOutcome::Closed, true) == WelcomePreviewEnd::Revert, "the quit reverts");
        preview.change(rows);
        CHECK(preview.end(WelcomeOutcome::Done, true) == WelcomePreviewEnd::Revert,
              "anything once quitting reverts: nothing is written then");
    }

    g_context = "a sheet's life: Done";
    {
        const WelcomeStored snapshot = stored(kDisplayStyleList, 1, 1);
        const SimPlaylistSettings before = loaded(snapshot);
        PreviewPanel a(before), b(before), hidden(before, false), pinned(before, true, kDisplayStyleGrid), menu(before);
        menu.session.begin(pinOfItem(menu.at, kDisplayStyleList, 28));
        menu.apply(menu.session.preview(before, 7, headerTop));  // Medium Tiles, from its menu
        std::vector<PreviewPanel *> panels{&a, &b, &hidden, &pinned, &menu};
        WelcomePreview preview;

        change(preview, panels, welcomePreselection(snapshot), snapshot, before);
        CHECK(!a.session.active() && a.applies == 0, "the controls set to what they held: nothing begins");
        change(preview, panels, values(kDisplayStyleRows, 1, 1), snapshot, before);
        CHECK(a.state().previewing && b.state().previewing, "the panels in view begin");
        CHECK_EQ(a.shown.displayStyle, kDisplayStyleRows, "and show Rows");
        CHECK_DOUBLE_EQ(a.at.offset, -68.0, "at the pin, the header gone above it");
        CHECK(!hidden.session.active() && hidden.shown.displayStyle == kDisplayStyleList, "a panel out of view: as stored");
        CHECK(!pinned.session.active() && pinned.shown.displayStyle == kDisplayStyleGrid, "jl_style: its own style");
        CHECK(menu.state().otherPreview && menu.shown.displayStyle == kDisplayStyleGrid, "the menu's session left alone");

        // A panel lands while the sheet is up. One that goes isn't tested here: the coordinator walks the live registry,
        // SimPlaylistCallbackManager_controllers() (Integration/PlaylistCallbacks.mm, a weak NSHashTable that a controller's
        // dealloc leaves), and the panel's StylePreview is a member that goes with its controller. Both are SDK-side, with
        // no unit tests, and nothing here keeps a record per panel that a removal would have to clear: the coordinator's
        // WelcomePreview holds only the look. Taking the panel out of this vector would only show this loop skips it.
        PreviewPanel late(before);
        panels.push_back(&late);
        change(preview, panels, values(kDisplayStyleRows, 2, 1), snapshot, before);
        CHECK_EQ(a.shown.displaySize, 2, "Large rows shown");
        CHECK_EQ(a.applies, 2, "one draw a change");
        CHECK(late.state().previewing && late.shown.displayStyle == kDisplayStyleRows && late.shown.displaySize == 2,
              "the panel that landed joins at the next change");

        // Done: the writes, their SettingsChanged load in every panel, then the keep.
        const WelcomeWritePlan plan = welcomeWrites(WelcomeOutcome::Done, values(kDisplayStyleRows, 2, 1), snapshot, 0);
        CHECK_STR(describe(plan), "display_style=1 display_size=2 welcome_seen=1", "Done's writes, once, as today");
        int64_t seen = 0;
        const SimPlaylistSettings after = loaded(applied(snapshot, plan, &seen));
        const int drawnA = a.applies, drawnLate = late.applies;
        const std::optional<WelcomePreviewEnd> end = preview.end(WelcomeOutcome::Done, false);
        CHECK(end == WelcomePreviewEnd::Keep, "kept");
        for (PreviewPanel *panel : panels) panel->load(after);
        for (PreviewPanel *panel : panels) panel->end(end == WelcomePreviewEnd::Keep, after);
        CHECK_EQ(a.applies, drawnA, "a previewing panel draws nothing at Done: no revert, no second draw");
        CHECK_EQ(late.applies, drawnLate, "nor the one that joined");
        CHECK(a.reverts == 0 && late.reverts == 0, "no revert");
        CHECK(diffSettings(a.shown, after) == 0 && diffSettings(late.shown, after) == 0, "they show what's stored");
        CHECK(!a.session.active() && !late.session.active(), "their sessions over");
        CHECK(diffSettings(hidden.shown, after) == 0 && hidden.applies == 1, "the hidden panel applies the writes as any change");
        CHECK(pinned.shown.displayStyle == kDisplayStyleGrid && pinned.shown.displaySize == 2,
              "jl_style: its own style, the global row size");
        CHECK(menu.session.active() && menu.shown.displayStyle == kDisplayStyleGrid, "the menu's session still its own");
        CHECK(diffSettings(b.shown, after) == 0 && !b.session.active() && b.reverts == 0,
              "the other panel in view ends as the first: kept, nothing drawn again");
    }

    g_context = "a sheet's life: back on the preselection, then Done";
    {
        const WelcomeStored snapshot = stored(kDisplayStyleList, 1, 1);
        const SimPlaylistSettings before = loaded(snapshot);
        PreviewPanel a(before);
        std::vector<PreviewPanel *> panels{&a};
        WelcomePreview preview;
        change(preview, panels, values(kDisplayStyleGrid, 1, 2), snapshot, before);
        change(preview, panels, welcomePreselection(snapshot), snapshot, before);
        CHECK(diffSettings(a.shown, before) == 0, "back as stored");
        CHECK_DOUBLE_EQ(a.at.offset, -40.0, "at the pin exactly");
        const WelcomeWritePlan plan = welcomeWrites(WelcomeOutcome::Done, welcomePreselection(snapshot), snapshot, 0);
        CHECK_STR(describe(plan), "welcome_seen=1", "Done writes only the answer");
        const int drawn = a.applies;
        const std::optional<WelcomePreviewEnd> end = preview.end(WelcomeOutcome::Done, false);
        a.end(end == WelcomePreviewEnd::Keep, before);
        CHECK_EQ(a.applies, drawn, "nothing drawn");
        CHECK(!a.session.active(), "over");
    }

    for (const bool quit : {false, true}) {
        g_context = quit ? "a sheet's life: the quit" : "a sheet's life: Skip";
        const WelcomeStored snapshot = stored(kDisplayStyleRows, 0, 1);
        const SimPlaylistSettings before = loaded(snapshot);
        PreviewPanel a(before), hidden(before, false), pinned(before, true, kDisplayStyleList);
        std::vector<PreviewPanel *> panels{&a, &hidden, &pinned};
        WelcomePreview preview;
        change(preview, panels, values(kDisplayStyleGrid, 0, 0), snapshot, before);
        hidden.visible = true;  // comes into view meanwhile: joins at the next change
        change(preview, panels, values(kDisplayStyleList, 2, 0), snapshot, before);
        CHECK(a.shown.displayStyle == kDisplayStyleList && a.shown.displaySize == 2, "the last look shown");
        CHECK(hidden.state().previewing, "the panel that came into view joined");
        CHECK(!pinned.session.active(), "jl_style never previews");
        const WelcomeWritePlan plan =
            welcomeWrites(quit ? WelcomeOutcome::Closed : WelcomeOutcome::Skip, values(kDisplayStyleList, 2, 0), snapshot, 0);
        CHECK_STR(describe(plan), quit ? "" : "welcome_seen=1", quit ? "the quit writes nothing" : "Skip writes only the answer");
        const std::optional<WelcomePreviewEnd> end =
            preview.end(quit ? WelcomeOutcome::Closed : WelcomeOutcome::Skip, quit);
        CHECK(end == WelcomePreviewEnd::Revert, "reverted");
        for (PreviewPanel *panel : panels) panel->end(end == WelcomePreviewEnd::Keep, before);
        CHECK(diffSettings(a.shown, before) == 0 && diffSettings(hidden.shown, before) == 0, "each back on the stored settings");
        CHECK_EQ(a.at.index, 10, "at its pin");
        CHECK_DOUBLE_EQ(a.at.offset, -40.0, "exactly");
        CHECK(a.reverts == 1 && hidden.reverts == 1 && pinned.reverts == 0, "one revert each, none where nothing previewed");
        CHECK(!a.session.active() && !hidden.session.active(), "nothing left under way");
        CHECK_EQ(pinned.applies, 0, "the pinned panel never moved");
    }

    // The panels stay in use while the sheet is up (Preferences' sheet sits on its own window; panels in other windows never
    // wait for a sheet): a scroll or another playlist between two changes, and the pin read again where the panel is.
    for (const bool done : {false, true}) {
        g_context = done ? "a sheet's life: scrolled while it's up, then Done" : "a sheet's life: scrolled while it's up, then Skip";
        const WelcomeStored snapshot = stored(kDisplayStyleList, 1, 1);
        const SimPlaylistSettings before = loaded(snapshot);
        PreviewPanel a(before);
        std::vector<PreviewPanel *> panels{&a};
        WelcomePreview preview;
        change(preview, panels, values(kDisplayStyleRows, 1, 1), snapshot, before);
        CHECK_EQ(a.at.index, 10, "Rows at the pin the session began with");
        a.scroll(ScrollAnchor{500, -12});
        change(preview, panels, values(kDisplayStyleRows, 2, 1), snapshot, before);
        CHECK_EQ(a.shown.displaySize, 2, "Large rows shown");
        CHECK_EQ(a.at.index, 500, "where the panel was scrolled to, not back at track 10");
        CHECK_DOUBLE_EQ(a.at.offset, -12.0, "at its offset: Rows to Rows applies the pin as read");
        a.scroll(ScrollAnchor{800, -60});
        const WelcomeOutcome outcome = done ? WelcomeOutcome::Done : WelcomeOutcome::Skip;
        const WelcomeWritePlan plan = welcomeWrites(outcome, values(kDisplayStyleRows, 2, 1), snapshot, 0);
        int64_t seen = 0;
        const SimPlaylistSettings after = loaded(applied(snapshot, plan, &seen));
        const std::optional<WelcomePreviewEnd> end = preview.end(outcome, false);
        a.load(after);
        const int drawn = a.applies;
        a.end(end == WelcomePreviewEnd::Keep, after);
        CHECK(!a.session.active(), "over");
        if (done) {
            CHECK_EQ(a.applies, drawn, "Done draws nothing again");
            CHECK(a.at.index == 800 && a.at.offset == -60, "the panel stays where it was scrolled to");
            CHECK(a.switchPin.pin() && a.switchPin.pin()->anchor.index == 800,
                  "the switch pin Done holds is read where the panel is, not the one the session began with");
            const StylePin fresh = pinOfItem(a.at, a.shown.displayStyle, headerTop(a.shown));
            CHECK_EQ(a.switchPin.pinFor(a.mark, fresh).anchor.index, 800,
                     "a style switch next with no scroll re-bases from the track in view (D190)");
        } else {
            CHECK(diffSettings(a.shown, before) == 0, "back on the stored settings");
            CHECK_EQ(a.at.index, 800, "on the track scrolled to, not back at track 10");
            CHECK_DOUBLE_EQ(a.at.offset, -32.0, "where it was on screen, the header back above it (D177)");
        }
    }

    // The rows reload while the sheet is up with nothing moving on screen (D313): playback statistics regrouping a span
    // that finds the same groups, or a regroup above the view that the session holds the top track through. The pin the
    // session began with holds, so the next change, Skip and Done go by it.
    for (const bool done : {false, true}) {
        g_context = done ? "a sheet's life: the rows reloaded while it's up, then Done"
                         : "a sheet's life: the rows reloaded while it's up, then Skip";
        const WelcomeStored snapshot = stored(kDisplayStyleList, 1, 1);
        const SimPlaylistSettings before = loaded(snapshot);
        PreviewPanel a(before);
        std::vector<PreviewPanel *> panels{&a};
        WelcomePreview preview;
        change(preview, panels, values(kDisplayStyleRows, 1, 1), snapshot, before);
        const StylePin begun = a.session.pin();
        a.reload(false);
        change(preview, panels, values(kDisplayStyleRows, 2, 1), snapshot, before);
        CHECK_EQ(a.shown.displaySize, 2, "Large rows shown");
        CHECK(a.session.pin().style == kDisplayStyleList && a.session.pin().anchor.index == begun.anchor.index &&
                  a.session.pin().anchor.offset == begun.anchor.offset,
              "the pin the session began with, not one read again in Rows");
        CHECK(a.at.index == 10 && a.at.offset == -68, "at that pin");
        a.reload(true);
        const WelcomeOutcome outcome = done ? WelcomeOutcome::Done : WelcomeOutcome::Skip;
        const WelcomeWritePlan plan = welcomeWrites(outcome, values(kDisplayStyleRows, 2, 1), snapshot, 0);
        int64_t seen = 0;
        const SimPlaylistSettings after = loaded(applied(snapshot, plan, &seen));
        const std::optional<WelcomePreviewEnd> end = preview.end(outcome, false);
        a.load(after);
        a.end(end == WelcomePreviewEnd::Keep, after);
        CHECK(!a.session.active(), "over");
        if (done) {
            CHECK(a.switchPin.pin() && a.switchPin.pin()->style == kDisplayStyleList &&
                      a.switchPin.pin()->anchor.index == 10 && a.switchPin.pin()->anchor.offset == -40,
                  "Done holds the pin the session began with as the switch pin");
            CHECK(a.switchPin.holds(a.mark), "where the panel is");
        } else {
            CHECK(diffSettings(a.shown, before) == 0, "back on the stored settings");
            CHECK(a.at.index == 10 && a.at.offset == -40, "exactly where the session began");
        }
    }

    for (const bool done : {false, true}) {
        g_context = done ? "a sheet's life: another playlist while it's up, then Done"
                         : "a sheet's life: another playlist while it's up, then Skip";
        const WelcomeStored snapshot = stored(kDisplayStyleList, 1, 1);
        const SimPlaylistSettings before = loaded(snapshot);
        PreviewPanel a(before);
        std::vector<PreviewPanel *> panels{&a};
        WelcomePreview preview;
        change(preview, panels, values(kDisplayStyleGrid, 1, 1), snapshot, before);
        a.showPlaylist(1, ScrollAnchor{800, -20});  // opened under the look, where it was left
        change(preview, panels, values(kDisplayStyleGrid, 1, 2), snapshot, before);
        CHECK_EQ(a.shown.gridTileSize, 2, "Large tiles shown");
        CHECK_EQ(a.anchorless, 0, "the step goes by a pin in the playlist on screen, not with no anchor");
        CHECK(a.at.index == 800 && a.at.offset == -20, "on the track the playlist opened at");
        const WelcomeOutcome outcome = done ? WelcomeOutcome::Done : WelcomeOutcome::Skip;
        const WelcomeWritePlan plan = welcomeWrites(outcome, values(kDisplayStyleGrid, 1, 2), snapshot, 0);
        int64_t seen = 0;
        const SimPlaylistSettings after = loaded(applied(snapshot, plan, &seen));
        a.showPlaylist(2, ScrollAnchor{300, -50});  // and another, right before the answer
        const std::optional<WelcomePreviewEnd> end = preview.end(outcome, false);
        a.load(after);
        a.end(end == WelcomePreviewEnd::Keep, after);
        CHECK_EQ(a.anchorless, 0, "nor the end");
        CHECK_EQ(a.at.index, 300, "on the track the last playlist opened at");
        if (done) {
            CHECK(a.switchPin.pin() && a.switchPin.pin()->anchor.index == 300 && a.switchPin.holds(a.mark),
                  "Done holds the pin read in the playlist on screen");
        } else {
            CHECK(diffSettings(a.shown, before) == 0, "back on the stored settings");
            CHECK_DOUBLE_EQ(a.at.offset, -22.0, "where it was on screen, the header back above it (D177)");
        }
    }

    // --- The texts (4.2, one wording, L1) ---

    g_context = "texts";
    CHECK_STR(kWelcomeTitle, "SimPlaylist 2.0", "the title");
    CHECK_STR(kWelcomeIntro, "Choose how your playlists look. They show each choice as you pick it; Skip puts them back.",
              "the subtitle (P9-2, D310): the look only, previewed live, and Skip puts it back");
    CHECK(std::strstr(kWelcomeIntro, "Until you do") == nullptr, "no promise that nothing changes until Done (D310)");
    for (const char *text : {kWelcomeTitle, kWelcomeIntro, kWelcomeLookHeading, kWelcomeStyleLabel, kWelcomeFooter}) {
        CHECK(std::strstr(text, "rowsing") == nullptr && std::strstr(text, "ouble-click") == nullptr,
              "no text names Browsing or double-click (D250)");
    }
    CHECK_STR(kWelcomeLookHeading, "Look", "the heading");
    CHECK_STR(kWelcomeStyleLabel, "Style:", "the Style label");
    CHECK_STR(kWelcomeFooter, "Change anytime in Preferences \xE2\x80\xBA Display \xE2\x80\xBA SimPlaylist.",
              "the footer, with the path's separators");
    CHECK_STR(kWelcomeSkipTitle, "Skip", "the cancel button");
    CHECK_STR(kWelcomeDoneTitle, "Done", "the default button");
    for (int64_t item = 0; item < 3; item++) {
        const char *title = prefsItemTitle(DisplayStylePrefsControl::Style, item);
        CHECK(title && std::strlen(title) > 0, "each Style item has a title");
    }
    CHECK_STR(prefsItemTitle(DisplayStylePrefsControl::Style, 0), "List (Classic SimPlaylist)", "List");
    CHECK_STR(prefsItemTitle(DisplayStylePrefsControl::Style, 1), "Rows (Experimental)", "Rows");
    CHECK_STR(prefsItemTitle(DisplayStylePrefsControl::Style, 2), "Grid (Prototype)", "Grid");

    // --- The sheet's own state ---

    g_context = "the Style pop-up's item";
    for (std::size_t item = 0; item < kDisplayStylePrefsStyleCount; item++) {
        CHECK(welcomeStyleItem(kDisplayStylePrefsStyles[item]) == item, "each style's own");
    }
    CHECK(!welcomeStyleItem(-1) && !welcomeStyleItem(3), "none for anything else");

    g_context = "the sheet's state: the controls";
    {
        WelcomeSheetState state({7, 9, 9});
        CHECK((state.values() == WelcomeValues{kDisplayStyleList, 1, 2}), "preselected as the controls can hold it");
        CHECK(!state.chooseStyle(-1) && !state.chooseStyle(3) && !state.chooseSize(-1) && !state.chooseSize(3), "no such item");
        CHECK((state.values() == WelcomeValues{kDisplayStyleList, 1, 2}), "and nothing changed");
        CHECK(state.chooseSize(2) && state.values().rowSize == 2 && state.values().tileSize == 2, "List: the row size");
        CHECK(state.chooseStyle(2) && state.chooseSize(0), "Grid, small");
        CHECK((state.values() == WelcomeValues{kDisplayStyleGrid, 2, 0}), "Grid: the tile size, the row size kept");
    }

    g_context = "the sheet's state: one beginning and one end";
    {
        WelcomeSheetState state(WelcomeValues{});
        CHECK(state.begin() && !state.begin(), "begun once");
        CHECK(!state.takeAnswer(), "no answer yet");
        CHECK(state.end(WelcomeOutcome::Done, WelcomeVia::Key) && state.ended(), "ended");
        CHECK(!state.end(WelcomeOutcome::Closed, WelcomeVia::Window), "once");
        CHECK(state.chooseStyle(1), "a pop-up moved after it");
        const std::optional<WelcomeAnswer> answer = state.takeAnswer();
        CHECK(answer && answer->outcome == WelcomeOutcome::Done && answer->via == WelcomeVia::Key &&
                  answer->values == WelcomeValues{},
              "the first end's answer, with the values of then");
        CHECK(!state.takeAnswer(), "handed on once");
        WelcomeSheetState early(WelcomeValues{});
        CHECK(early.end(WelcomeOutcome::Skip, WelcomeVia::Button) && !early.begin(), "no beginning after the end");
    }

    // --- What Done says (4.3, Z5) ---

    g_context = "Done's console words";
    CHECK_STR(welcomeDoneSummary({}), "kept as it was", "no write");
    CHECK_STR(welcomeDoneSummary({{WelcomeKey::WelcomeSeen, 1}}), "kept as it was", "welcome_seen alone: nothing chosen");
    CHECK_STR(welcomeDoneSummary({{WelcomeKey::DisplayStyle, kDisplayStyleRows},
                                  {WelcomeKey::DisplaySize, 2},
                                  {WelcomeKey::WelcomeSeen, 1}}),
              "set Rows, Large rows", "4.3's example without its Browsing, in the writes' order");
    CHECK_STR(welcomeDoneSummary({{WelcomeKey::DisplayStyle, kDisplayStyleGrid}, {WelcomeKey::GridTileSize, 0}}),
              "set Grid, Small tiles", "Grid with small tiles, reopened (no welcome_seen)");
    const struct {
        WelcomeWrite write;
        const char *word;
    } kWords[] = {
        {{WelcomeKey::DisplayStyle, kDisplayStyleList}, "List"},
        {{WelcomeKey::DisplayStyle, kDisplayStyleRows}, "Rows"},
        {{WelcomeKey::DisplayStyle, kDisplayStyleGrid}, "Grid"},
        {{WelcomeKey::DisplaySize, 0}, "Compact rows"},
        {{WelcomeKey::DisplaySize, 1}, "Normal rows"},
        {{WelcomeKey::DisplaySize, 2}, "Large rows"},
        {{WelcomeKey::GridTileSize, 0}, "Small tiles"},
        {{WelcomeKey::GridTileSize, 1}, "Medium tiles"},
        {{WelcomeKey::GridTileSize, 2}, "Large tiles"},
    };
    for (const auto &row : kWords) {
        const char *word = welcomeChangeWord(row.write);
        CHECK_STR(word ? word : "(none)", row.word, "a write's word");
    }
    CHECK(welcomeChangeWord({WelcomeKey::WelcomeSeen, 1}) == nullptr, "welcome_seen has no word");
    // Every write any Done can make has a word but welcome_seen.
    for (int64_t style : {(int64_t)kDisplayStyleList, (int64_t)kDisplayStyleRows, (int64_t)kDisplayStyleGrid}) {
        for (int64_t size = 0; size < 3; size++) {
            const WelcomeWritePlan plan = welcomeWrites(WelcomeOutcome::Done, {style, size, size}, {9, 9, 9}, 0);
            for (const WelcomeWrite &write : plan.writes) {
                CHECK((welcomeChangeWord(write) == nullptr) == (write.key == WelcomeKey::WelcomeSeen),
                      "a word for each choice written");
            }
        }
    }

    TEST_MAIN_END();
}
