//
//  WelcomeSheetPolicy.h
//  foo_simplaylist_mac
//
//  The welcome sheet's rules (p8-design 4.1-4.7, Z3, with corrections L1 and L8; p9-design P9-2): its texts, when it may
//  show, what it preselects, the size pop-up per style, what each answer writes, in order, and what Done says in the
//  console. The sheet (UI/SimPlaylistWelcomeSheet.h) and its coordinator (Integration/WelcomeCoordinator.h, Z5) do what
//  this header decides.
//
//  It asks only about the look (P9-2, D250): Browsing is built but hidden, so the sheet has no Double-click choice, reads
//  no switch and writes none. jl.browsing.enabled is nowhere in it: whatever a profile holds there stays as it is.
//
//  One wording for every install (L1): the update text of 4.2, which also reads right for a new user. There is no
//  new-install detection in 2.0, so nothing here tells a new install from an update.
//
//  The sheet reads three stored values when it shows, the snapshot (L8), preselects from it as the panels read those keys,
//  and on Done writes only the keys whose control the user moved away from what it preselected. So a value changed
//  elsewhere while the sheet is up, and a stored value outside what the controls offer, stay as they are unless that
//  control was moved. welcome_seen comes last, so the coordinator, which writes in order and reads each value back, can
//  stop at the first one that doesn't read back and leave the sheet unanswered, to show again (L8's checked writes). The
//  writes make no playlist call.
//
//  The live preview (D310): while the sheet is up, every panel that follows the global style shows the controls' look as
//  they change, through the Display Style menu's preview session (StylePreview.h), with nothing written. The look is what
//  Done would write for the values against the snapshot (welcomePreviewLook), so Done's writes leave each panel showing
//  what it showed. Here: the look, which panels preview (welcomePreviewStep: those already previewing, and the visible
//  ones with no jl_style and no menu's session, W8), and the coordinator's session (WelcomePreview: whether a change has
//  anything new to show, and how the previews end: kept after Done's writes, reverted after Skip, closing or the quit).
//
//  Header-only, no SDK and no Foundation. Tested by tests/WelcomeSheetPolicyTests.cpp; compiled as plain C++ by
//  Scripts/check_sdk_free.sh.
//

#pragma once

#include "ConfigDefaults.h"
#include "DisplayStyle.h"
#include "DisplayStyleOptions.h"
#include "StylePreview.h"
#include "common/Base.h"

#include <array>
#include <cstddef>
#include <cstdint>
#include <optional>
#include <string>
#include <utility>
#include <vector>

JL_COMPONENT_BEGIN(simplaylist)

// The sheet this build shows. welcome_seen stores the version answered; any value from this one up means answered, so a
// later build's answer, after a downgrade, also keeps this sheet away, and nothing here lowers it.
inline constexpr int64_t kWelcomeSheetVersion = 1;

constexpr bool welcomeAnswered(int64_t welcomeSeen) {
    return welcomeSeen >= kWelcomeSheetVersion;
}

// The texts (4.2). The size pop-up's label and titles come from welcomeSizeControl, the Style pop-up's from
// prefsItemTitle(DisplayStylePrefsControl::Style, item), as Preferences' Display Style box has them.
inline constexpr const char *kWelcomeTitle = "SimPlaylist 2.0";
inline constexpr const char *kWelcomeIntro = "Choose how your playlists look. They show each choice as you pick it; Skip puts them back.";
inline constexpr const char *kWelcomeLookHeading = "Look";
inline constexpr const char *kWelcomeStyleLabel = "Style:";
inline constexpr const char *kWelcomeFooter = "Change anytime in Preferences › Display › SimPlaylist.";
inline constexpr const char *kWelcomeSkipTitle = "Skip";
inline constexpr const char *kWelcomeDoneTitle = "Done";

// --- When it shows (4.1) ---

// What the coordinator does now, in the order checked.
enum class WelcomeStep {
    Quitting,  // the host is shutting down: never
    Answered,  // welcome_seen says answered: never, for the rest of the process
    Showing,   // the sheet is up already: one at a time, wherever it is
    NoPanel,   // no panel has landed yet: wait for one
    Hidden,    // none of the panels seen is visible: wait
    Busy,      // the chosen panel's window has a sheet or is entering or leaving full screen, or an app-modal session
               // runs: wait
    Show,      // attach the sheet to the chosen panel's window
};

// A panel that has landed, as the coordinator reads its view and window when it checks.
struct WelcomePanel {
    bool viewHidden = false;          // isHiddenOrHasHiddenAncestor: a hidden tab's panel included
    bool windowVisible = true;        // the window is on screen
    bool windowMiniaturized = false;  // in the Dock
    bool keyWindow = false;           // the window is the key window
    bool windowHasSheet = false;      // attachedSheet, someone else's
    bool windowInFullScreenTransition = false;
};

struct WelcomeSituation {
    int64_t welcomeSeen = 0;  // pin-aware read, 0 when absent
    bool quitting = false;    // hostIsShuttingDown()
    bool sheetUp = false;     // the sheet is up, the automatic one or Preferences'
    bool appModal = false;    // NSApp.modalWindow
    std::vector<WelcomePanel> panels;  // the panels landed so far and still alive, in the order seen
};

struct WelcomeStepResult {
    WelcomeStep step;
    std::optional<std::size_t> panel;  // the chosen panel, an index into panels: set for Show and Busy
};

// Seen and visible: the view isn't hidden and its window is on screen and not in the Dock.
constexpr bool welcomePanelVisible(const WelcomePanel &panel) {
    return !panel.viewHidden && panel.windowVisible && !panel.windowMiniaturized;
}

// The panel the sheet goes on: the first visible one in the key window, otherwise the first visible one. One sheet only,
// whatever the panels and windows.
inline std::optional<std::size_t> welcomeChosenPanel(const std::vector<WelcomePanel> &panels) {
    std::optional<std::size_t> first;
    for (std::size_t i = 0; i < panels.size(); i++) {
        if (!welcomePanelVisible(panels[i])) continue;
        if (panels[i].keyWindow) return i;
        if (!first) first = i;
    }
    return first;
}

// Whether the sheet shows now, and on which panel. A sheet that ended with Closed (its window went, L8) leaves
// welcome_seen as it was and sheetUp false, so the next check this session may show it again.
inline WelcomeStepResult welcomeStep(const WelcomeSituation &situation) {
    if (situation.quitting) return {WelcomeStep::Quitting, std::nullopt};
    if (welcomeAnswered(situation.welcomeSeen)) return {WelcomeStep::Answered, std::nullopt};
    if (situation.sheetUp) return {WelcomeStep::Showing, std::nullopt};
    if (situation.panels.empty()) return {WelcomeStep::NoPanel, std::nullopt};
    const std::optional<std::size_t> chosen = welcomeChosenPanel(situation.panels);
    if (!chosen) return {WelcomeStep::Hidden, std::nullopt};
    const WelcomePanel &panel = situation.panels[*chosen];
    if (situation.appModal || panel.windowHasSheet || panel.windowInFullScreenTransition) {
        return {WelcomeStep::Busy, chosen};
    }
    return {WelcomeStep::Show, chosen};
}

// --- What it preselects (P8-5, with L1) ---

// The stored values the sheet reads when it shows, raw: the snapshot both the preselection and the writes go by (L8).
struct WelcomeStored {
    int64_t displayStyle = simplaylist_config::kDefaultDisplayStyle;
    int64_t displaySize = simplaylist_config::kDefaultDisplaySize;
    int64_t gridTileSize = simplaylist_config::kDefaultGridTileSize;
};

// What the controls show: the style, and the two sizes. The size pop-up shows one of the two, by the style
// (welcomeSizeControl); the sheet keeps both.
struct WelcomeValues {
    int64_t style = kDisplayStyleList;
    int64_t rowSize = simplaylist_config::kDefaultDisplaySize;
    int64_t tileSize = simplaylist_config::kDefaultGridTileSize;

    bool operator==(const WelcomeValues &) const = default;
};

// display_size as the panels draw it: 0 Compact, 1 Normal, 2 Large, and Normal for anything else (shared/UIStyles.h's
// rowHeight and DisplayStyle.h's rowsTrackHeight fall back to Normal). Preferences' Row Size pop-up clamps instead; the
// sheet shows what is drawn.
constexpr int64_t welcomeRowSize(int64_t stored) {
    return stored >= 0 && stored <= 2 ? (int64_t)stored : 1;
}

// The controls' values for the snapshot: the style and tile size as the loader reads them (DisplayStyle.h); the row size as
// above. The same for every install (L1).
inline WelcomeValues welcomePreselection(const WelcomeStored &stored) {
    WelcomeValues values;
    values.style = acceptedDisplayStyle(stored.displayStyle);
    values.rowSize = welcomeRowSize(stored.displaySize);
    values.tileSize = acceptedGridTileSize(stored.gridTileSize);
    return values;
}

// --- The size pop-up (4.2) ---

// A key the sheet writes. The coordinator maps each to its config key: display_style and grid_tile_size through
// storeDisplayStyleKeyWrite (welcomeDisplayStyleKey), display_size and welcome_seen directly. Never a jl.browsing key.
enum class WelcomeKey {
    DisplayStyle,  // display_style
    DisplaySize,   // display_size
    GridTileSize,  // grid_tile_size
    WelcomeSeen,   // welcome_seen
};

// The Display Style key of a write that goes through storeDisplayStyleKeyWrite; none for the others.
constexpr std::optional<DisplayStyleKey> welcomeDisplayStyleKey(WelcomeKey key) {
    switch (key) {
        case WelcomeKey::DisplayStyle:
            return DisplayStyleKey::DisplayStyle;
        case WelcomeKey::GridTileSize:
            return DisplayStyleKey::GridTileSize;
        default:
            return std::nullopt;
    }
}

// The second pop-up of Look: its label, its three titles, item i being value i, and the key it writes.
struct WelcomeSizeControl {
    const char *label;
    std::array<const char *, 3> titles;
    WelcomeKey key;
};

// Tile size in Grid, with Preferences' Grid pop-up titles; Row size otherwise, with Preferences' Row Size titles.
constexpr WelcomeSizeControl welcomeSizeControl(int64_t style) {
    if (acceptedDisplayStyle(style) == kDisplayStyleGrid) {
        return {"Tile size:",
                {prefsItemTitle(DisplayStylePrefsControl::GridTileSize, 0),
                 prefsItemTitle(DisplayStylePrefsControl::GridTileSize, 1),
                 prefsItemTitle(DisplayStylePrefsControl::GridTileSize, 2)},
                WelcomeKey::GridTileSize};
    }
    return {"Row size:", {"Compact", "Normal", "Large"}, WelcomeKey::DisplaySize};
}

// The value the size pop-up shows for these values: the tile size in Grid, the row size otherwise.
constexpr int64_t welcomeSizeValue(const WelcomeValues &values) {
    return welcomeSizeControl(values.style).key == WelcomeKey::GridTileSize ? values.tileSize : values.rowSize;
}

// --- What each answer writes (4.3, with L8) ---

enum class WelcomeOutcome {
    Done,    // Return or the Done button
    Skip,    // Escape, Command-period or the Skip button
    Closed,  // the window went or the app quit with the sheet up
};

struct WelcomeWrite {
    WelcomeKey key;
    int64_t value;
};

struct WelcomeWritePlan {
    std::vector<WelcomeWrite> writes;  // in order: display_style, the size key, welcome_seen last
    bool postSettingsChanged = false;  // a display key is among them: one SettingsChanged post after the writes
};

// What an answer writes, against the snapshot taken when the sheet showed. Closed writes nothing. Skip writes only
// welcome_seen. Done writes each value whose control differs from what the snapshot preselects, then welcome_seen:
// display_style as Preferences' Style pop-up stores that style, and the size key the pop-up shows for the chosen style, so
// a size changed under the other style and hidden by the style change isn't written. welcome_seen is written only while
// the snapshot's isn't answered already, so a sheet reopened from Preferences writes only the differences, and nothing at
// all on Skip.
inline WelcomeWritePlan welcomeWrites(WelcomeOutcome outcome, const WelcomeValues &chosen, const WelcomeStored &stored,
                                      int64_t welcomeSeen) {
    WelcomeWritePlan plan;
    if (outcome == WelcomeOutcome::Closed) return plan;
    if (outcome == WelcomeOutcome::Done) {
        const WelcomeValues shown = welcomePreselection(stored);
        // The chosen values as the controls can hold them, should a caller pass one they don't offer.
        const WelcomeValues picked = welcomePreselection({chosen.style, chosen.rowSize, chosen.tileSize});
        if (picked.style != shown.style) {
            for (std::size_t item = 0; item < kDisplayStylePrefsStyleCount; item++) {
                if (kDisplayStylePrefsStyles[item] != picked.style) continue;
                const std::optional<DisplayStyleKeyWrite> write =
                    prefsItemKeyWrite(DisplayStylePrefsControl::Style, (int64_t)item);
                if (!write) continue;
                plan.writes.push_back({WelcomeKey::DisplayStyle, write->value});
                plan.postSettingsChanged = true;
            }
        }
        // The chosen style's size key, against the snapshot's value of that same key.
        const bool tiles = welcomeSizeControl(picked.style).key == WelcomeKey::GridTileSize;
        const int64_t before = tiles ? shown.tileSize : shown.rowSize;
        const int64_t after = tiles ? picked.tileSize : picked.rowSize;
        if (after != before) {
            plan.writes.push_back({tiles ? WelcomeKey::GridTileSize : WelcomeKey::DisplaySize, after});
            plan.postSettingsChanged = true;
        }
    }
    if (!welcomeAnswered(welcomeSeen)) plan.writes.push_back({WelcomeKey::WelcomeSeen, kWelcomeSheetVersion});
    return plan;
}

// --- The live preview (D310) ---

// The look the panels show for the values the controls hold: the display keys Done would write for them against the
// snapshot (welcomeWrites, welcome_seen aside), each as the loader reads it back. So the preselection shows nothing over the
// stored settings, a value changed elsewhere while the sheet is up shows as stored unless its control was moved, a size
// changed under the other style and hidden by the style change shows as stored, and the panels draw after Done's writes
// what they drew before them. rowHeightOf gives a row size's row height (shared/UIStyles.h's rowHeight, which Core can't
// include).
template <class RowHeightOf>
PreviewLook welcomePreviewLook(const WelcomeValues &chosen, const WelcomeStored &stored, RowHeightOf &&rowHeightOf) {
    PreviewLook look;
    for (const WelcomeWrite &write : welcomeWrites(WelcomeOutcome::Done, chosen, stored, kWelcomeSheetVersion).writes) {
        switch (write.key) {
            case WelcomeKey::DisplayStyle:
                look.displayStyle = (int64_t)write.value;
                break;
            case WelcomeKey::DisplaySize:
                look.displaySize = (int64_t)write.value;
                look.rowHeight = (double)rowHeightOf((int64_t)write.value);
                break;
            case WelcomeKey::GridTileSize:
                look.gridTileSize = (int64_t)write.value;
                break;
            case WelcomeKey::WelcomeSeen:
                break;
        }
    }
    return look;
}

// A panel as the controller reads itself at each change of the controls.
struct WelcomePreviewPanel {
    bool previewing = false;    // its preview session is the welcome sheet's
    bool otherPreview = false;  // a Display Style menu's session is under way on it
    bool layoutStyle = false;   // its layout line fixes its style (jl_style, W8): no preview, as the menu gives it none
    bool visible = false;       // welcomePanelVisible: the view not hidden, its window on screen and not in the Dock
};

// What a change of the controls does on one panel.
enum class WelcomePreviewStep {
    None,   // nothing: a panel pinned by jl_style, one with a menu's session under way, or one not in view
    Begin,  // a session begins, pinned as the column header menu's rule pins it, and shows the look
    Show,   // its session shows the look: a panel previewing already, in view or not
};

// A panel previewing already goes on with each change, so its session ends with the others'; a visible one that follows the
// global style and has no menu's session begins one. A panel that lands or comes into view while the sheet is up joins at
// the next change.
constexpr WelcomePreviewStep welcomePreviewStep(const WelcomePreviewPanel &panel) {
    if (panel.previewing) return WelcomePreviewStep::Show;
    if (panel.layoutStyle || panel.otherPreview || !panel.visible) return WelcomePreviewStep::None;
    return WelcomePreviewStep::Begin;
}

// How the panels' previews end.
enum class WelcomePreviewEnd {
    Keep,    // Done, after its writes: the settings as now stored, which hold the look, at the pin (StylePreview::keep)
    Revert,  // Skip, Escape, closing, the quit: the stored settings at the pin (StylePreview::revert)
};

// The coordinator's side of the preview while one sheet is up: the look the panels were last given.
class WelcomePreview {
public:
    // A change of the controls has been shown since the sheet showed.
    bool active() const { return m_active; }
    const PreviewLook &look() const { return m_look; }

    // A change of the controls, as its look: whether the panels have something to show. The first look that shows anything
    // over the stored settings starts the preview; after that, each look that differs from the last, the empty one (the
    // controls back on the preselection) included. A change that moves nothing (a pop-up set to what it held) shows
    // nothing.
    bool change(const PreviewLook &look) {
        if (!m_active && look == PreviewLook{}) return false;
        if (m_active && look == m_look) return false;
        m_active = true;
        m_look = look;
        return true;
    }

    // The sheet ended, and how the panels' previews end: kept after Done's writes, reverted after anything else, and after
    // anything at all once quitting (the coordinator writes nothing then). None when nothing was previewed. The preview is
    // over either way.
    std::optional<WelcomePreviewEnd> end(WelcomeOutcome outcome, bool quitting) {
        const bool was = m_active;
        m_active = false;
        m_look = PreviewLook{};
        if (!was) return std::nullopt;
        return outcome == WelcomeOutcome::Done && !quitting ? WelcomePreviewEnd::Keep : WelcomePreviewEnd::Revert;
    }

private:
    bool m_active = false;
    PreviewLook m_look;
};

// --- The sheet's own state ---

// The Style pop-up's item for a style, none for one it doesn't offer.
constexpr std::optional<std::size_t> welcomeStyleItem(int64_t style) {
    for (std::size_t item = 0; item < kDisplayStylePrefsStyleCount; item++) {
        if (kDisplayStylePrefsStyles[item] == style) return item;
    }
    return std::nullopt;
}

// How the sheet's answer came.
enum class WelcomeVia {
    Key,     // Return, Escape, Command-period
    Button,  // a click on Done or Skip
    Quit,    // Closed: the app quit with the sheet up
    Window,  // Closed: its window closed with the sheet up (L8)
};

struct WelcomeAnswer {
    WelcomeOutcome outcome;
    WelcomeValues values;  // what the controls held then; for Closed they count for nothing
    WelcomeVia via;
};

// What the controls hold, and the sheet's one beginning and one end.
class WelcomeSheetState {
public:
    explicit WelcomeSheetState(const WelcomeValues &values)
        : m_values(welcomePreselection({values.style, values.rowSize, values.tileSize})) {}

    const WelcomeValues &values() const { return m_values; }
    bool ended() const { return m_answer.has_value(); }

    // A pop-up's item chosen: whether it is one the pop-up has. The size goes to the key the pop-up shows for the style.
    bool chooseStyle(int64_t item) {
        if (item < 0 || item >= (int64_t)kDisplayStylePrefsStyleCount) return false;
        m_values.style = kDisplayStylePrefsStyles[item];
        return true;
    }
    bool chooseSize(int64_t item) {
        if (item < 0 || item > 2) return false;
        (welcomeSizeControl(m_values.style).key == WelcomeKey::GridTileSize ? m_values.tileSize : m_values.rowSize) = item;
        return true;
    }

    // Each is true once: a second beginning, one after the end and a second end do nothing.
    bool begin() { return !ended() && !std::exchange(m_begun, true); }
    bool end(WelcomeOutcome outcome, WelcomeVia via) {
        if (ended()) return false;
        m_answer = WelcomeAnswer{outcome, m_values, via};
        return true;
    }
    // The answer to hand on, once, whichever comes first: the end itself or the word that the window is gone.
    std::optional<WelcomeAnswer> takeAnswer() {
        if (!ended() || std::exchange(m_delivered, true)) return std::nullopt;
        return m_answer;
    }

private:
    WelcomeValues m_values;
    std::optional<WelcomeAnswer> m_answer;
    bool m_begun = false, m_delivered = false;
};

// --- What Done says (4.3, Z5) ---

// One write in the console line's words: the style by its name, a size with what it sizes ("Large rows", "Small tiles");
// null for welcome_seen, which isn't a choice.
constexpr const char *welcomeChangeWord(const WelcomeWrite &write) {
    switch (write.key) {
        case WelcomeKey::DisplayStyle:
            return write.value == kDisplayStyleRows ? "Rows" : write.value == kDisplayStyleGrid ? "Grid" : "List";
        case WelcomeKey::DisplaySize:
            return write.value == 0 ? "Compact rows" : write.value == 2 ? "Large rows" : "Normal rows";
        case WelcomeKey::GridTileSize:
            return write.value == 0 ? "Small tiles" : write.value == 2 ? "Large tiles" : "Medium tiles";
        case WelcomeKey::WelcomeSeen:
            break;
    }
    return nullptr;
}

// What "[SimPlaylist] Welcome: " goes on with after a Done, from the writes made: "set " and each choice's words in order
// ("set Rows, Large rows"), or "kept as it was" when they changed nothing but welcome_seen.
inline std::string welcomeDoneSummary(const std::vector<WelcomeWrite> &writes) {
    std::string words;
    for (const WelcomeWrite &write : writes) {
        const char *word = welcomeChangeWord(write);
        if (!word) continue;
        words += words.empty() ? "set " : ", ";
        words += word;
    }
    return words.empty() ? std::string("kept as it was") : words;
}

JL_COMPONENT_END
