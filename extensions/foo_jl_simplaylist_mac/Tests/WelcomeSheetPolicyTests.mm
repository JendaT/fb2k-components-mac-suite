//
//  WelcomeSheetPolicyTests.mm
//  foo_simplaylist_mac
//
//  The welcome sheet's rules (Core/WelcomeSheetPolicy.h, p8-design Z3, 4.1-4.7, with L1 and L8). The step: each reason to
//  wait, in its order, the panel chosen (the key window's first, else the first visible), and one sheet at a time, again
//  after a Closed this session. The preselection, the same for every install (L1): Browsing at mode 1 only, as Preferences'
//  Browsing box and the router read it, with the mode absent, 0, 1, 7 and others; the style, row size and tile size as the
//  panels read them. The writes: Skip, Done unchanged, each single change, all changes, Closed, reopened from Preferences
//  (welcome_seen already 1, or a later 2); welcome_seen last and at most once; the mode never written when unchanged; only
//  the size key the chosen style shows; against the show-time snapshot (L8). Then a sweep over snapshots, choices, answers
//  and welcome_seen: what Done writes, applied to the snapshot, preselects the choice, and nothing is written that wasn't
//  changed. The size pop-up per style, with Preferences' titles and values, and the texts of 4.2, one wording. From Z5,
//  what Done says in the console: each write's words, "kept as it was", and a word for every choice a Done can write.
//  Compiled standalone (no SDK); gating phase of Scripts/build.sh.
//

#include "../src/Core/BrowsingPrefs.h"
#include "../src/Core/WelcomeSheetPolicy.h"
#import "TestHarness.h"

#include <climits>
#include <cstdint>
#include <cstring>
#include <optional>
#include <string>
#include <vector>

using namespace simplaylist;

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

const char *keyName(WelcomeKey key) {
    switch (key) {
        case WelcomeKey::BrowsingMode:
            return "jl.browsing.enabled";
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

WelcomeStored stored(int64_t mode, int64_t style, int64_t size, int64_t tile) {
    WelcomeStored s;
    s.browsingMode = mode;
    s.displayStyle = style;
    s.displaySize = size;
    s.gridTileSize = tile;
    return s;
}

WelcomeValues values(bool browsing, long style, long rowSize, long tileSize) {
    WelcomeValues v;
    v.browsing = browsing;
    v.style = style;
    v.rowSize = rowSize;
    v.tileSize = tileSize;
    return v;
}

// The snapshot after the plan's writes, as the store would hold them.
WelcomeStored applied(WelcomeStored s, const WelcomeWritePlan &plan, int64_t *welcomeSeen) {
    for (const WelcomeWrite &write : plan.writes) {
        switch (write.key) {
            case WelcomeKey::BrowsingMode:
                s.browsingMode = write.value;
                break;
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

    g_context = "preselection: the mode";
    {
        struct Row {
            int64_t mode;
            bool browsing;
            const char *what;
        };
        const Row rows[] = {
            {0, false, "absent (read as 0): Classic"},
            {1, true, "1: Browsing"},
            {7, false, "7: Classic, as the router reads it off"},
            {2, false, "2: Classic"},
            {-1, false, "-1: Classic"},
            {INT64_MAX, false, "the highest value: Classic"},
            {INT64_MIN, false, "the lowest value: Classic"},
        };
        for (const Row &row : rows) {
            const WelcomeValues v = welcomePreselection(stored(row.mode, 0, 1, 1));
            CHECK(v.browsing == row.browsing, row.what);
            CHECK(v.browsing == browsingBoxChecked(row.mode), "as Preferences' Browsing box shows it");
        }
    }

    g_context = "preselection: the look";
    {
        CHECK(welcomePreselection(WelcomeStored{}) == values(false, kDisplayStyleList, 1, 1),
              "nothing stored: Classic, List, Normal rows, Medium tiles");
        struct Row {
            int64_t style, size, tile;
            long expectedStyle, expectedSize, expectedTile;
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
            const WelcomeValues v = welcomePreselection(stored(0, row.style, row.size, row.tile));
            CHECK_EQ(v.style, row.expectedStyle, row.what);
            CHECK_EQ(v.rowSize, row.expectedSize, row.what);
            CHECK_EQ(v.tileSize, row.expectedTile, row.what);
            CHECK_EQ(v.style, acceptedDisplayStyle(row.style), "the style as the loader reads it");
            CHECK_EQ(v.tileSize, acceptedGridTileSize(row.tile), "the tile size as the loader reads it");
        }
        // The row size as the panels draw it: the row height the loader computes for the stored value is the one the
        // preselected item gives.
        for (int64_t size : {int64_t(-5), int64_t(-1), int64_t(0), int64_t(1), int64_t(2), int64_t(3), int64_t(40)}) {
            const long item = welcomeRowSize(size);
            CHECK(item >= 0 && item <= 2, "an item of the pop-up");
            CHECK_DOUBLE_EQ(rowsTrackHeight(item), rowsTrackHeight((long)size), "drawn the same in Rows");
        }
    }

    // --- The size pop-up (4.2) ---

    g_context = "the size pop-up per style";
    {
        for (long style : {long(kDisplayStyleList), long(kDisplayStyleRows), long(-1), long(3)}) {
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
        for (long item = 0; item < 3; item++) {
            CHECK_STR(grid.titles[item], prefsItemTitle(DisplayStylePrefsControl::GridTileSize, item),
                      "the titles of Preferences' Grid pop-up");
            const std::optional<DisplayStyleKeyWrite> write =
                prefsItemKeyWrite(DisplayStylePrefsControl::GridTileSize, item);
            CHECK(write && write->key == DisplayStyleKey::GridTileSize && write->value == item,
                  "item i stores grid_tile_size i, as Preferences' Grid pop-up does");
        }
        CHECK_EQ(welcomeSizeValue(values(false, kDisplayStyleList, 0, 2)), 0, "List shows the row size");
        CHECK_EQ(welcomeSizeValue(values(false, kDisplayStyleRows, 2, 0)), 2, "Rows shows the row size");
        CHECK_EQ(welcomeSizeValue(values(false, kDisplayStyleGrid, 0, 2)), 2, "Grid shows the tile size");
        CHECK(welcomeDisplayStyleKey(WelcomeKey::DisplayStyle) == DisplayStyleKey::DisplayStyle,
              "display_style through storeDisplayStyleKeyWrite");
        CHECK(welcomeDisplayStyleKey(WelcomeKey::GridTileSize) == DisplayStyleKey::GridTileSize,
              "grid_tile_size through storeDisplayStyleKeyWrite");
        CHECK(!welcomeDisplayStyleKey(WelcomeKey::BrowsingMode), "the mode not");
        CHECK(!welcomeDisplayStyleKey(WelcomeKey::DisplaySize), "display_size not");
        CHECK(!welcomeDisplayStyleKey(WelcomeKey::WelcomeSeen), "welcome_seen not");
        // The Style pop-up is Preferences': three items, item i being style i.
        CHECK_EQ(prefsItemCount(DisplayStylePrefsControl::Style), 3, "three styles");
        for (long item = 0; item < 3; item++) {
            const std::optional<DisplayStyleKeyWrite> write = prefsItemKeyWrite(DisplayStylePrefsControl::Style, item);
            CHECK(write && write->key == DisplayStyleKey::DisplayStyle && write->value == item,
                  "Style item i stores display_style i");
        }
    }

    // --- What each answer writes (4.3, L8) ---

    g_context = "writes: the table";
    {
        const WelcomeStored base = stored(0, kDisplayStyleList, 1, 1);
        const WelcomeValues unchanged = welcomePreselection(base);
        struct Row {
            WelcomeOutcome outcome;
            WelcomeValues chosen;
            WelcomeStored snapshot;
            int64_t welcomeSeen;
            const char *expected;
            bool browsingChanged, postSettingsChanged;
            const char *what;
        };
        const WelcomeOutcome done = WelcomeOutcome::Done, skip = WelcomeOutcome::Skip, closed = WelcomeOutcome::Closed;
        const long list = kDisplayStyleList, rowsStyle = kDisplayStyleRows, grid = kDisplayStyleGrid;
        const Row rows[] = {
            {skip, unchanged, base, 0, "welcome_seen=1", false, false, "Skip"},
            {skip, values(true, grid, 2, 2), base, 0, "welcome_seen=1", false, false,
             "Skip after moving every control: only welcome_seen"},
            {done, unchanged, base, 0, "welcome_seen=1", false, false, "Done, nothing changed"},
            {done, values(true, list, 1, 1), base, 0, "jl.browsing.enabled=1 welcome_seen=1", true, false,
             "Done, Browsing"},
            {done, values(true, list, 1, 1), stored(7, 0, 1, 1), 0, "jl.browsing.enabled=1 welcome_seen=1", true, false,
             "Done, Browsing over a stray 7"},
            {done, values(false, list, 1, 1), stored(1, 0, 1, 1), 0, "jl.browsing.enabled=0 welcome_seen=1", true, false,
             "Done, Classic with the mode stored at 1"},
            {done, values(true, list, 1, 1), stored(1, 0, 1, 1), 0, "welcome_seen=1", false, false,
             "Done, Browsing kept: the mode not written"},
            {done, values(false, list, 1, 1), stored(7, 0, 1, 1), 0, "welcome_seen=1", false, false,
             "Done, Classic over a stray 7: the mode not written"},
            {done, values(false, rowsStyle, 1, 1), base, 0, "display_style=1 welcome_seen=1", false, true,
             "Done, style changed"},
            {done, values(false, list, 2, 1), base, 0, "display_size=2 welcome_seen=1", false, true,
             "Done, row size changed"},
            {done, values(false, rowsStyle, 2, 1), stored(0, 1, 1, 1), 0, "display_size=2 welcome_seen=1", false, true,
             "Done, row size changed in Rows"},
            {done, values(false, grid, 1, 0), stored(0, 2, 1, 1), 0, "grid_tile_size=0 welcome_seen=1", false, true,
             "Done, tile size changed in Grid"},
            {done, values(true, rowsStyle, 0, 1), base, 0,
             "jl.browsing.enabled=1 display_style=1 display_size=0 welcome_seen=1", true, true,
             "Done, all changes (Rows)"},
            {done, values(true, grid, 1, 2), base, 0,
             "jl.browsing.enabled=1 display_style=2 grid_tile_size=2 welcome_seen=1", true, true,
             "Done, all changes (Grid)"},
            {done, values(false, list, 0, 2), stored(1, 2, 1, 1), 0,
             "jl.browsing.enabled=0 display_style=0 display_size=0 welcome_seen=1", true, true,
             "Done, all changes back to Classic and List"},
            // Only the size key the chosen style shows.
            {done, values(false, grid, 2, 1), base, 0, "display_style=2 welcome_seen=1", false, true,
             "Grid chosen with the row size moved first: the row size hidden, not written"},
            {done, values(false, list, 1, 0), stored(0, 2, 1, 1), 0, "display_style=0 welcome_seen=1", false, true,
             "List chosen with the tile size moved first: not written"},
            {done, values(false, grid, 1, 1), base, 0, "display_style=2 welcome_seen=1", false, true,
             "Grid chosen, tile size as stored: only the style"},
            // Closed writes nothing, whatever was chosen.
            {closed, unchanged, base, 0, "", false, false, "Closed"},
            {closed, values(true, grid, 2, 2), base, 0, "", false, false, "Closed after moving every control"},
            // Reopened from Preferences: welcome_seen is already 1.
            {skip, unchanged, base, 1, "", false, false, "reopened, Skip: nothing"},
            {done, unchanged, base, 1, "", false, false, "reopened, Done unchanged: nothing"},
            {done, values(true, list, 1, 1), base, 1, "jl.browsing.enabled=1", true, false,
             "reopened, Browsing: only the mode"},
            {done, values(false, rowsStyle, 2, 1), base, 1, "display_style=1 display_size=2", false, true,
             "reopened, look changed: only the differences"},
            {closed, values(true, rowsStyle, 2, 1), base, 1, "", false, false, "reopened, Closed"},
            {skip, unchanged, base, 2, "", false, false, "a later sheet's answer: never lowered"},
            {done, values(true, list, 1, 1), base, 2, "jl.browsing.enabled=1", true, false,
             "a later sheet's answer, Done: not lowered"},
            {skip, unchanged, base, -4, "welcome_seen=1", false, false, "a negative welcome_seen: answered now"},
        };
        for (const Row &row : rows) {
            const WelcomeWritePlan plan = welcomeWrites(row.outcome, row.chosen, row.snapshot, row.welcomeSeen);
            CHECK_STR(describe(plan), row.expected, row.what);
            CHECK(plan.browsingChanged == row.browsingChanged, row.what);
            CHECK(plan.postSettingsChanged == row.postSettingsChanged, row.what);
        }
    }

    g_context = "writes: against the snapshot (L8)";
    {
        // A stored value no control offers stays as it is while its control is left alone, and reads as what's shown.
        struct Row {
            WelcomeStored snapshot;
            const char *what;
        };
        const Row rows[] = {
            {stored(7, 0, 1, 1), "a stray mode"},
            {stored(0, 5, 1, 1), "a later build's style, shown as List"},
            {stored(0, 0, 9, 1), "a display_size no build wrote, shown as Normal"},
            {stored(0, 1, -2, 1), "a negative display_size in Rows, shown as Normal"},
            {stored(0, 2, 1, 5), "a tile size above Large, shown as Large"},
            {stored(0, 2, 1, -1), "a negative tile size, shown as Small"},
            {stored(3, 7, 9, 9), "all of them at once"},
        };
        for (const Row &row : rows) {
            const WelcomeValues shown = welcomePreselection(row.snapshot);
            CHECK_STR(describe(welcomeWrites(WelcomeOutcome::Done, shown, row.snapshot, 0)), "welcome_seen=1",
                      row.what);
        }
        // The snapshot is what the sheet showed: a value changed elsewhere while the sheet was up (the store now holds
        // Grid) isn't undone by a Done that left its control alone.
        const WelcomeStored atShow = stored(0, kDisplayStyleList, 1, 1);
        const WelcomeValues chosen = values(false, kDisplayStyleList, 2, 1);
        CHECK_STR(describe(welcomeWrites(WelcomeOutcome::Done, chosen, atShow, 0)), "display_size=2 welcome_seen=1",
                  "only the row size the user moved, not the style, which the store may hold differently by now");
        // A choice the controls can't hold (a caller's mistake) reads as the nearest they can.
        CHECK_STR(describe(welcomeWrites(WelcomeOutcome::Done, values(false, 9, 7, 1), atShow, 0)), "welcome_seen=1",
                  "a style read as List, a row size read as Normal: nothing changed");
        CHECK_STR(describe(welcomeWrites(WelcomeOutcome::Done, values(false, kDisplayStyleGrid, 1, 8), atShow, 0)),
                  "display_style=2 grid_tile_size=2 welcome_seen=1",
                  "a tile size clamped to Large, as the loader reads it");
    }

    g_context = "writes: the sweep";
    {
        // Snapshots: the mode, style, row size and tile size over valid and stray values. Choices: every value the
        // controls hold. Answers and welcome_seen: all of them.
        const int64_t modes[] = {0, 1, 7, -1};
        const int64_t styles[] = {0, 1, 2, 5};
        const int64_t sizes[] = {0, 1, 2, 9};
        const int64_t tiles[] = {0, 1, 2, -1};
        const WelcomeOutcome outcomes[] = {WelcomeOutcome::Done, WelcomeOutcome::Skip, WelcomeOutcome::Closed};
        const int64_t seens[] = {0, 1, 2};
        long plans = 0;
        bool orderOk = true, onceOk = true, seenOk = true, modeOk = true, flagsOk = true, roundTripOk = true;
        bool hiddenOk = true, valuesOk = true, closedOk = true, skipOk = true, unchangedOk = true;
        for (int64_t mode : modes)
        for (int64_t style : styles)
        for (int64_t size : sizes)
        for (int64_t tile : tiles) {
            const WelcomeStored snapshot = stored(mode, style, size, tile);
            const WelcomeValues shown = welcomePreselection(snapshot);
            for (int b = 0; b < 2; b++)
            for (long cs = 0; cs < 3; cs++)
            for (long cr = 0; cr < 3; cr++)
            for (long ct = 0; ct < 3; ct++)
            for (WelcomeOutcome outcome : outcomes)
            for (int64_t seen : seens) {
                const WelcomeValues chosen = values(b == 1, cs, cr, ct);
                const WelcomeWritePlan plan = welcomeWrites(outcome, chosen, snapshot, seen);
                plans++;

                // Each key at most once, in the order mode, display_style, size key, welcome_seen.
                int lastRank = -1;
                for (const WelcomeWrite &write : plan.writes) {
                    const int rank = write.key == WelcomeKey::BrowsingMode   ? 0
                                     : write.key == WelcomeKey::DisplayStyle ? 1
                                     : write.key == WelcomeKey::WelcomeSeen  ? 3
                                                                             : 2;
                    if (rank <= lastRank) orderOk = false;
                    lastRank = rank;
                }
                for (WelcomeKey key : {WelcomeKey::BrowsingMode, WelcomeKey::DisplayStyle, WelcomeKey::DisplaySize,
                                       WelcomeKey::GridTileSize, WelcomeKey::WelcomeSeen}) {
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

                // The mode: written exactly when Done moved the radio pair, as 1 or 0.
                const bool wantMode = outcome == WelcomeOutcome::Done && chosen.browsing != shown.browsing;
                if (countKey(plan, WelcomeKey::BrowsingMode) != (wantMode ? 1 : 0)) modeOk = false;
                for (const WelcomeWrite &write : plan.writes) {
                    if (write.key == WelcomeKey::BrowsingMode && write.value != browsingModeOfBox(chosen.browsing)) {
                        modeOk = false;
                    }
                    if (write.key != WelcomeKey::WelcomeSeen && write.key != WelcomeKey::BrowsingMode &&
                        (write.value < 0 || write.value > 2)) {
                        valuesOk = false;
                    }
                }

                // The flags say what's among the writes.
                const bool display = countKey(plan, WelcomeKey::DisplayStyle) + sizeKeys > 0;
                if (plan.browsingChanged != (countKey(plan, WelcomeKey::BrowsingMode) == 1)) flagsOk = false;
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

                // What Done writes, applied to the snapshot, preselects the choice: the mode, the style and the size the
                // pop-up showed; the hidden size stays as it showed.
                if (outcome == WelcomeOutcome::Done) {
                    int64_t seenAfter = seen;
                    const WelcomeValues after = welcomePreselection(applied(snapshot, plan, &seenAfter));
                    if (after.browsing != chosen.browsing || after.style != chosen.style ||
                        welcomeSizeValue(after) != welcomeSizeValue(chosen)) {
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
        CHECK(plans == 4L * 4 * 4 * 4 * 2 * 3 * 3 * 3 * 3 * 3, "every combination ran");
        CHECK(orderOk, "the order: mode, display_style, the size key, welcome_seen");
        CHECK(onceOk, "each key at most once, one size key at most");
        CHECK(seenOk, "welcome_seen last and only when answered now");
        CHECK(closedOk, "Closed writes nothing");
        CHECK(skipOk, "Skip writes welcome_seen alone, or nothing when answered");
        CHECK(modeOk, "the mode only when moved, as 1 or 0");
        CHECK(valuesOk, "display values the controls hold");
        CHECK(flagsOk, "the flags match the writes");
        CHECK(hiddenOk, "a hidden size key never written");
        CHECK(unchangedOk, "Done unchanged writes at most welcome_seen");
        CHECK(roundTripOk, "Done's writes read back as the choice, and again write nothing more");
    }

    // --- The texts (4.2, one wording, L1) ---

    g_context = "texts";
    CHECK_STR(kWelcomeTitle, "SimPlaylist 2.0", "the title");
    CHECK_STR(kWelcomeIntro,
              "Two optional choices. Until you make them, your playlists, double-click and look stay as they were.",
              "the intro");
    CHECK_STR(kWelcomePlayingHeading, "Double-click", "the first heading");
    CHECK_STR(kWelcomeClassicTitle, "Classic", "the first radio");
    CHECK_STR(kWelcomeClassicNote, "Plays the track where it is, in its playlist.", "its note");
    CHECK_STR(kWelcomeBrowsingTitle, "Browsing", "the second radio");
    CHECK_STR(kWelcomeBrowsingNote,
              "Show in Browser (\xE2\x8C\xA5\xE2\x86\xA9) fills a Browser playlist. A double-click there plays in a "
              "Now Playing playlist, so your own playlists stay untouched. Both are added the first time they're "
              "needed.",
              "its note, with the Option and Return signs");
    CHECK_STR(kWelcomeLookHeading, "Look", "the second heading");
    CHECK_STR(kWelcomeStyleLabel, "Style:", "the Style label");
    CHECK_STR(kWelcomeFooter, "Change anytime in Preferences \xE2\x80\xBA Display \xE2\x80\xBA SimPlaylist.",
              "the footer, with the path's separators");
    CHECK_STR(kWelcomeSkipTitle, "Skip", "the cancel button");
    CHECK_STR(kWelcomeDoneTitle, "Done", "the default button");
    for (long item = 0; item < 3; item++) {
        const char *title = prefsItemTitle(DisplayStylePrefsControl::Style, item);
        CHECK(title && std::strlen(title) > 0, "each Style item has a title");
    }
    CHECK_STR(prefsItemTitle(DisplayStylePrefsControl::Style, 0), "List", "List");
    CHECK_STR(prefsItemTitle(DisplayStylePrefsControl::Style, 1), "Rows (Experimental)", "Rows");
    CHECK_STR(prefsItemTitle(DisplayStylePrefsControl::Style, 2), "Grid (Prototype)", "Grid");

    // --- What Done says (4.3, Z5) ---

    g_context = "Done's console words";
    CHECK_STR(welcomeDoneSummary({}), "kept as it was", "no write");
    CHECK_STR(welcomeDoneSummary({{WelcomeKey::WelcomeSeen, 1}}), "kept as it was", "welcome_seen alone: nothing chosen");
    CHECK_STR(welcomeDoneSummary({{WelcomeKey::BrowsingMode, 1},
                                  {WelcomeKey::DisplayStyle, kDisplayStyleRows},
                                  {WelcomeKey::DisplaySize, 2},
                                  {WelcomeKey::WelcomeSeen, 1}}),
              "set Browsing, Rows, Large rows", "4.3's example, in the writes' order");
    CHECK_STR(welcomeDoneSummary({{WelcomeKey::BrowsingMode, 0}, {WelcomeKey::WelcomeSeen, 1}}), "set Classic",
              "Classic chosen over a stored Browsing");
    CHECK_STR(welcomeDoneSummary({{WelcomeKey::DisplayStyle, kDisplayStyleGrid}, {WelcomeKey::GridTileSize, 0}}),
              "set Grid, Small tiles", "Grid with small tiles, reopened (no welcome_seen)");
    const struct {
        WelcomeWrite write;
        const char *word;
    } kWords[] = {
        {{WelcomeKey::BrowsingMode, 1}, "Browsing"},
        {{WelcomeKey::BrowsingMode, 0}, "Classic"},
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
    for (int browsing = 0; browsing < 2; browsing++) {
        for (long style : {(long)kDisplayStyleList, (long)kDisplayStyleRows, (long)kDisplayStyleGrid}) {
            for (long size = 0; size < 3; size++) {
                const WelcomeWritePlan plan = welcomeWrites(WelcomeOutcome::Done, {browsing == 1, style, size, size},
                                                            {browsing == 1 ? 0 : 1, 9, 9, 9}, 0);
                for (const WelcomeWrite &write : plan.writes) {
                    CHECK((welcomeChangeWord(write) == nullptr) == (write.key == WelcomeKey::WelcomeSeen),
                          "a word for each choice written");
                }
            }
        }
    }

    TEST_MAIN_END();
}
