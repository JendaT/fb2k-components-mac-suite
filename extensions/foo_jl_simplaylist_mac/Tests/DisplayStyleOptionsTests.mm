//
//  DisplayStyleOptionsTests.mm
//  foo_simplaylist_mac
//
//  Unit tests for DisplayStyleOptions.h, the Display Style menu's options: the table (three sections, each choice with its
//  own style's option only, List's four titles and values as Preferences' Header Display has them, every style one the
//  loader accepts); over a sweep of stored settings, every choice costs kLayout at most, never kGrouping, and nothing when
//  it is the checked one; what applyChoice gives is what the loader reads after the choice's key writes, headerHeight
//  included; one check mark after any choice; and the key writes themselves, and from a panel whose layout fixes its style
//  (jl_style, W8, D221) its own style's option alone, nothing for another style's. Preferences' Display Style box (Y15): each
//  pop-up's items, titles and key writes, the menu's; over the sweep, the item the stored settings select, which the loader
//  reads back after that item's write; an option item's write, with its style showing, is the menu's choice of that option;
//  the option pop-ups enabled with their own style only, and List's header display and spacing with List only (P10-1), as
//  Rows' and Grid's view settings come out the same whatever those are. What a right-click pops (D180): the track menu for
//  tracks named in the active playlist, else the Display Style menu on its own in Rows and Grid, whatever the panel shows,
//  and nothing in List. The loader here does what Integration/SimPlaylistSettingsLoader.mm does for these keys, with its
//  row heights (shared/UIStyles.h). Compiled standalone (no SDK); gating phase of Scripts/build.sh.
//
// TEST_DEPS: src/Core/SimPlaylistSettings.mm
// TEST_FRAMEWORKS: AppKit

#import "../../../shared/UIStyles.h"
#include "../src/Core/DisplayStyleOptions.h"
#import "TestHarness.h"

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

// The stored values the loader reads for the fields a choice touches or derives from.
struct Store {
    long displaySize = simplaylist_config::kDefaultDisplaySize;
    long spacing = simplaylist_config::kDefaultGroupHeaderSpacing;
    long headerStyle = simplaylist_config::kDefaultHeaderDisplayStyle;
    long displayStyle = simplaylist_config::kDefaultDisplayStyle;
    long rowsGroupHeaders = simplaylist_config::kDefaultRowsGroupHeaders;
    long gridTileSize = simplaylist_config::kDefaultGridTileSize;
};

// As loadSettings() reads these keys. The fields no choice touches are set away from their defaults, so a choice that
// changed one would show in the diff.
SimPlaylistSettings loaded(const Store &store) {
    SimPlaylistSettings s;
    s.headerPattern = "%album artist% - %album%";
    s.subgroupPattern = "[Disc %discnumber%]";
    s.showFirstSubgroup = true;
    s.albumArtSize = 96;
    s.inlineSpacingRows = 2;
    s.queueStyle = 1;
    s.accentMode = 1;
    s.glass = true;
    s.displaySize = store.displaySize;
    s.groupHeaderSpacing = store.spacing;
    s.headerStyle = store.headerStyle;
    s.rowHeight = fb2k_ui::rowHeight(static_cast<fb2k_ui::SizeVariant>(s.displaySize));
    s.headerHeight = groupHeaderHeight(s.rowHeight, s.headerStyle, s.groupHeaderSpacing);
    s.displayStyle = acceptedDisplayStyle(store.displayStyle);
    s.rowsGroupHeaders = acceptedRowsGroupHeaders(store.rowsGroupHeaders);
    s.gridTileSize = acceptedGridTileSize(store.gridTileSize);
    return s;
}

// The store after one key write.
Store afterWrite(Store store, const DisplayStyleKeyWrite &write) {
    switch (write.key) {
        case DisplayStyleKey::DisplayStyle:
            store.displayStyle = write.value;
            break;
        case DisplayStyleKey::HeaderStyle:
            store.headerStyle = write.value;
            break;
        case DisplayStyleKey::RowsGroupHeaders:
            store.rowsGroupHeaders = write.value;
            break;
        case DisplayStyleKey::GridTileSize:
            store.gridTileSize = write.value;
            break;
    }
    return store;
}

// The store after a choice's key writes.
Store afterWrites(Store store, const DisplayStyleChoice &choice) {
    for (const DisplayStyleKeyWrite &write : choiceKeyWrites(choice)) store = afterWrite(store, write);
    return store;
}

std::vector<Store> sweep() {
    std::vector<Store> stores;
    for (long size = 0; size <= 2; size++)
        for (long spacing = 0; spacing <= 2; spacing++)
            for (long header = 0; header <= 4; header++)  // 4: a stored value outside List's four
                for (long style = 0; style <= 2; style++)
                    for (long rows = 0; rows <= 2; rows++)
                        for (long tile = 0; tile <= 2; tile++) {
                            Store store;
                            store.displaySize = size;
                            store.spacing = spacing;
                            store.headerStyle = header;
                            store.displayStyle = style;
                            store.rowsGroupHeaders = rows;
                            store.gridTileSize = tile;
                            stores.push_back(store);
                        }
    return stores;
}

int checkedCount(const SimPlaylistSettings &settings, std::size_t *outIndex) {
    int count = 0;
    for (std::size_t i = 0; i < kDisplayStyleChoiceCount; i++) {
        if (choiceMatches(settings, kDisplayStyleChoices[i])) {
            count++;
            if (outIndex) *outIndex = i;
        }
    }
    return count;
}

void testTable() {
    g_context = "table";
    CHECK_EQ(kDisplayStyleChoiceCount, 10, "four List options, three Rows, three Grid");
    const DisplayStyle styles[] = {kDisplayStyleList, kDisplayStyleList, kDisplayStyleList, kDisplayStyleList,
                                   kDisplayStyleRows, kDisplayStyleRows, kDisplayStyleRows, kDisplayStyleGrid,
                                   kDisplayStyleGrid, kDisplayStyleGrid};
    const char *titles[] = {"Above tracks",       "Album art aligned",     "Inline (no header row)",
                            "Under album art",    "With Group Headers",    "Without Group Headers",
                            "Three Lines",        "Small Tiles",           "Medium Tiles",
                            "Large Tiles"};
    const long options[] = {0, 1, 2, 3, 1, 0, 2, 0, 1, 2};
    for (std::size_t i = 0; i < kDisplayStyleChoiceCount; i++) {
        const DisplayStyleChoice &choice = kDisplayStyleChoices[i];
        g_context = std::string("table ") + choice.title;
        CHECK_EQ(choice.style, styles[i], "in its section, in order");
        CHECK_STR(choice.title, titles[i], "title");
        CHECK_EQ(acceptedDisplayStyle(choice.style), choice.style, "a style the loader accepts");
        const long own = choice.style == kDisplayStyleList   ? choice.headerStyle
                         : choice.style == kDisplayStyleRows ? choice.rowsGroupHeaders
                                                             : choice.gridTileSize;
        CHECK_EQ(own, options[i], "its own option's value");
        const int set = (choice.headerStyle >= 0) + (choice.rowsGroupHeaders >= 0) + (choice.gridTileSize >= 0);
        CHECK_EQ(set, 1, "one option set, the other two -1");
    }
    g_context = "section titles";
    CHECK_STR(displayStyleSectionTitle(kDisplayStyleList), "List (Classic SimPlaylist)", "List");
    CHECK_STR(displayStyleSectionTitle(kDisplayStyleRows), "Rows (Experimental)", "Rows");
    CHECK_STR(displayStyleSectionTitle(kDisplayStyleGrid), "Grid (Prototype)", "Grid");
}

// Every choice from every stored state in the sweep.
void testSweep() {
    const std::vector<Store> stores = sweep();
    int combinations = 0;
    for (const Store &store : stores) {
        const SimPlaylistSettings before = loaded(store);
        for (std::size_t i = 0; i < kDisplayStyleChoiceCount; i++) {
            const DisplayStyleChoice &choice = kDisplayStyleChoices[i];
            g_context = std::string("sweep ") + choice.title + " size=" + std::to_string(store.displaySize) +
                        " spacing=" + std::to_string(store.spacing) + " header=" + std::to_string(store.headerStyle) +
                        " style=" + std::to_string(store.displayStyle) + " rows=" + std::to_string(store.rowsGroupHeaders) +
                        " tile=" + std::to_string(store.gridTileSize);
            const SimPlaylistSettings next = applyChoice(before, choice);
            const unsigned classes = diffSettings(before, next);
            CHECK((classes & ~(unsigned)(kLayout | kAppearance)) == 0, "within kLayout | kAppearance");
            CHECK((classes & kGrouping) == 0, "never kGrouping");
            CHECK_EQ(classes, choiceMatches(before, choice) ? 0u : (unsigned)kLayout,
                     "kLayout, and nothing for the checked option");

            const SimPlaylistSettings reloaded = loaded(afterWrites(store, choice));
            CHECK_EQ(diffSettings(next, reloaded), 0, "what the loader reads after the key writes");
            CHECK_DOUBLE_EQ(next.headerHeight, reloaded.headerHeight, "headerHeight as the loader's");
            CHECK_EQ(next.headerStyle, reloaded.headerStyle, "headerStyle as the loader's");

            std::size_t checked = kDisplayStyleChoiceCount;
            CHECK_EQ(checkedCount(next, &checked), 1, "one check mark after the choice");
            CHECK_EQ(checked, i, "on the option chosen");

            // The other styles' options stay as they were.
            if (choice.style != kDisplayStyleList) {
                CHECK_EQ(next.headerStyle, before.headerStyle, "List's header style kept");
                CHECK_DOUBLE_EQ(next.headerHeight, before.headerHeight, "List's header height kept");
            }
            if (choice.style != kDisplayStyleRows) CHECK_EQ(next.rowsGroupHeaders, before.rowsGroupHeaders, "Rows' kept");
            if (choice.style != kDisplayStyleGrid) CHECK_EQ(next.gridTileSize, before.gridTileSize, "Grid's kept");
            combinations++;
        }
    }
    g_context = "sweep";
    CHECK_EQ(combinations, 3 * 3 * 5 * 3 * 3 * 3 * 10, "every store, every choice");
}

// The check mark on stored settings: one for any state a choice can make, none for a header style outside List's four.
void testCheckMark() {
    g_context = "check mark: defaults";
    std::size_t checked = kDisplayStyleChoiceCount;
    CHECK_EQ(checkedCount(loaded(Store{}), &checked), 1, "one");
    CHECK_STR(kDisplayStyleChoices[checked].title, "Above tracks", "List, above tracks");

    g_context = "check mark: List with a stored header style of 4";
    Store odd;
    odd.headerStyle = 4;
    CHECK_EQ(checkedCount(loaded(odd), nullptr), 0, "none");

    g_context = "check mark: Rows with a header style of 4";
    odd.displayStyle = kDisplayStyleRows;
    odd.rowsGroupHeaders = 0;
    CHECK_EQ(checkedCount(loaded(odd), &checked), 1, "Rows' own option decides");
    CHECK_STR(kDisplayStyleChoices[checked].title, "Without Group Headers", "Rows, none");
    odd.rowsGroupHeaders = 2;
    CHECK_EQ(checkedCount(loaded(odd), &checked), 1, "Rows' own option decides");
    CHECK_STR(kDisplayStyleChoices[checked].title, "Three Lines", "Rows, three lines");

    g_context = "check mark: Grid";
    Store grid;
    grid.displayStyle = kDisplayStyleGrid;
    grid.gridTileSize = 2;
    CHECK_EQ(checkedCount(loaded(grid), &checked), 1, "one");
    CHECK_STR(kDisplayStyleChoices[checked].title, "Large Tiles", "Grid, large");
}

void testKeyWrites() {
    for (std::size_t i = 0; i < kDisplayStyleChoiceCount; i++) {
        const DisplayStyleChoice &choice = kDisplayStyleChoices[i];
        g_context = std::string("key writes ") + choice.title;
        const auto writes = choiceKeyWrites(choice);
        CHECK(writes[0].key == DisplayStyleKey::DisplayStyle, "the style first");
        CHECK_EQ(writes[0].value, choice.style, "the choice's style");
        switch (choice.style) {
            case kDisplayStyleList:
                CHECK(writes[1].key == DisplayStyleKey::HeaderStyle, "then List's header style");
                CHECK_EQ(writes[1].value, choice.headerStyle, "its value");
                break;
            case kDisplayStyleRows:
                CHECK(writes[1].key == DisplayStyleKey::RowsGroupHeaders, "then Rows' group headers");
                CHECK_EQ(writes[1].value, choice.rowsGroupHeaders, "its value");
                break;
            case kDisplayStyleGrid:
                CHECK(writes[1].key == DisplayStyleKey::GridTileSize, "then Grid's tile size");
                CHECK_EQ(writes[1].value, choice.gridTileSize, "its value");
                break;
        }
    }
    g_context = "key writes: three by value";
    const auto under = choiceKeyWrites(kDisplayStyleChoices[3]);
    CHECK(under[1].key == DisplayStyleKey::HeaderStyle && under[1].value == 3 && under[0].value == 0,
          "Under album art: display_style 0, header_display_style 3");
    const auto none = choiceKeyWrites(kDisplayStyleChoices[5]);
    CHECK(none[1].key == DisplayStyleKey::RowsGroupHeaders && none[1].value == 0 && none[0].value == 1,
          "Without Group Headers: display_style 1, rows_group_headers 0");
    const auto three = choiceKeyWrites(kDisplayStyleChoices[6]);
    CHECK(three[1].key == DisplayStyleKey::RowsGroupHeaders && three[1].value == 2 && three[0].value == 1,
          "Three Lines: display_style 1, rows_group_headers 2");
    const auto large = choiceKeyWrites(kDisplayStyleChoices[9]);
    CHECK(large[1].key == DisplayStyleKey::GridTileSize && large[1].value == 2 && large[0].value == 2,
          "Large Tiles: display_style 2, grid_tile_size 2");
}

// A panel whose layout line fixes its style (D221): with none, the choice's two writes; with one, an option of that style
// writes its option alone, so the stored style the other panels show stays; another style's option writes nothing.
void testPanelKeyWrites() {
    for (std::size_t i = 0; i < kDisplayStyleChoiceCount; i++) {
        const DisplayStyleChoice &choice = kDisplayStyleChoices[i];
        g_context = std::string("panel key writes ") + choice.title;
        const auto both = choiceKeyWrites(choice);
        const std::vector<DisplayStyleKeyWrite> none = panelChoiceKeyWrites(choice, std::nullopt);
        CHECK_EQ(none.size(), 2, "no layout style: both writes");
        if (none.size() == 2) {
            CHECK(none[0].key == both[0].key && none[0].value == both[0].value, "the style first, as choiceKeyWrites");
            CHECK(none[1].key == both[1].key && none[1].value == both[1].value, "then its option");
        }
        for (DisplayStyle layout : {kDisplayStyleList, kDisplayStyleRows, kDisplayStyleGrid}) {
            const std::vector<DisplayStyleKeyWrite> writes = panelChoiceKeyWrites(choice, layout);
            if (choice.style != layout) {
                CHECK(writes.empty(), "another style's option stores nothing");
                continue;
            }
            CHECK_EQ(writes.size(), 1, "the layout's own style: one write");
            if (writes.size() != 1) continue;
            CHECK(writes[0].key != DisplayStyleKey::DisplayStyle, "never the stored style");
            CHECK(writes[0].key == both[1].key && writes[0].value == both[1].value, "the option, as the menu's choice writes it");
            // What the loader then reads: the stored style as it was, the option the choice's.
            Store store;
            store.displayStyle = (choice.style + 1) % 3;
            const SimPlaylistSettings read = loaded(afterWrite(store, writes[0]));
            CHECK_EQ(read.displayStyle, store.displayStyle, "the stored style stays");
            const SimPlaylistSettings chosen = applyChoice(read, choice);
            CHECK(choiceMatches(withLayoutStyle(read, layout), choice), "the layout's panel shows the choice checked");
            CHECK_EQ(diffSettings(withLayoutStyle(read, layout), chosen), 0, "and shows what the choice gives");
        }
    }
}

const DisplayStylePrefsControl kPrefsControls[] = {DisplayStylePrefsControl::Style,
                                                   DisplayStylePrefsControl::RowsGroupHeaders,
                                                   DisplayStylePrefsControl::GridTileSize};

const char *prefsName(DisplayStylePrefsControl control) {
    switch (control) {
        case DisplayStylePrefsControl::Style:
            return "Style";
        case DisplayStylePrefsControl::RowsGroupHeaders:
            return "Rows";
        case DisplayStylePrefsControl::GridTileSize:
            return "Grid";
    }
    return "?";
}

// A pop-up's items, by value: titles, and each item's one write, the key and the value it stores.
void testPrefsItems() {
    g_context = "prefs: Style";
    CHECK_EQ(prefsItemCount(DisplayStylePrefsControl::Style), 3, "List, Rows, Grid");
    const char *styleTitles[] = {"List (Classic SimPlaylist)", "Rows (Experimental)", "Grid (Prototype)"};
    for (long item = 0; item < 3; item++) {
        CHECK_STR(prefsItemTitle(DisplayStylePrefsControl::Style, item), styleTitles[item], "the menu's section title");
        const std::optional<DisplayStyleKeyWrite> write = prefsItemKeyWrite(DisplayStylePrefsControl::Style, item);
        CHECK(write && write->key == DisplayStyleKey::DisplayStyle, "writes display_style");
        CHECK_EQ(write ? write->value : -1, item, "List 0, Rows 1, Grid 2");
    }

    g_context = "prefs: Rows";
    CHECK_EQ(prefsItemCount(DisplayStylePrefsControl::RowsGroupHeaders), 3, "with, without, three lines");
    CHECK_STR(prefsItemTitle(DisplayStylePrefsControl::RowsGroupHeaders, 0), "With Group Headers", "first");
    CHECK_STR(prefsItemTitle(DisplayStylePrefsControl::RowsGroupHeaders, 1), "Without Group Headers", "second");
    CHECK_STR(prefsItemTitle(DisplayStylePrefsControl::RowsGroupHeaders, 2), "Three Lines", "third");
    const long rowsValues[] = {1, 0, 2};  // light first, as the menu lists it; none second; three lines third
    for (long item = 0; item < 3; item++) {
        const std::optional<DisplayStyleKeyWrite> write = prefsItemKeyWrite(DisplayStylePrefsControl::RowsGroupHeaders, item);
        CHECK(write && write->key == DisplayStyleKey::RowsGroupHeaders, "writes rows_group_headers only");
        CHECK_EQ(write ? write->value : -1, rowsValues[item], "With 1, Without 0, Three Lines 2");
    }

    g_context = "prefs: Grid";
    CHECK_EQ(prefsItemCount(DisplayStylePrefsControl::GridTileSize), 3, "small, medium, large");
    const char *gridTitles[] = {"Small Tiles", "Medium Tiles", "Large Tiles"};
    for (long item = 0; item < 3; item++) {
        CHECK_STR(prefsItemTitle(DisplayStylePrefsControl::GridTileSize, item), gridTitles[item], "the menu's title");
        const std::optional<DisplayStyleKeyWrite> write = prefsItemKeyWrite(DisplayStylePrefsControl::GridTileSize, item);
        CHECK(write && write->key == DisplayStyleKey::GridTileSize, "writes grid_tile_size only");
        CHECK_EQ(write ? write->value : -1, item, "Small 0, Medium 1, Large 2");
    }

    for (DisplayStylePrefsControl control : kPrefsControls) {
        g_context = std::string("prefs: outside the items, ") + prefsName(control);
        const long count = (long)prefsItemCount(control);
        CHECK(prefsItemTitle(control, -1) == nullptr && prefsItemTitle(control, count) == nullptr, "no title");
        CHECK(!prefsItemKeyWrite(control, -1) && !prefsItemKeyWrite(control, count), "no write");
    }

    // Each write is the menu's: a style item's is the style write each of that style's choices starts with; an option
    // item's is the option write of the choice with that title.
    for (DisplayStylePrefsControl control : kPrefsControls) {
        for (long item = 0; item < (long)prefsItemCount(control); item++) {
            g_context = std::string("prefs: the menu's write, ") + prefsName(control) + " " + prefsItemTitle(control, item);
            const DisplayStyleKeyWrite write = *prefsItemKeyWrite(control, item);
            int matched = 0;
            for (const DisplayStyleChoice &choice : kDisplayStyleChoices) {
                const auto menu = choiceKeyWrites(choice);
                if (control == DisplayStylePrefsControl::Style) {
                    if (menu[0].value != write.value) continue;
                    CHECK(menu[0].key == write.key, "the choice's style write");
                    matched++;
                } else if (std::string(choice.title) == prefsItemTitle(control, item)) {
                    CHECK(menu[1].key == write.key && menu[1].value == write.value, "the choice's option write");
                    matched++;
                }
            }
            CHECK(matched >= 1, "a menu choice writes the same");
        }
    }
}

// Over the sweep: the item the stored settings select, the round trip through each item's write, and an option's write with
// its style showing against the menu's choice.
void testPrefsSweep() {
    int combinations = 0;
    for (const Store &store : sweep()) {
        const SimPlaylistSettings before = loaded(store);
        for (DisplayStylePrefsControl control : kPrefsControls) {
            g_context = std::string("prefs sweep ") + prefsName(control) + " size=" + std::to_string(store.displaySize) +
                        " spacing=" + std::to_string(store.spacing) + " header=" + std::to_string(store.headerStyle) +
                        " style=" + std::to_string(store.displayStyle) + " rows=" + std::to_string(store.rowsGroupHeaders) +
                        " tile=" + std::to_string(store.gridTileSize);
            const long selected = prefsSelectedItem(control, before);
            CHECK(selected >= 0 && selected < (long)prefsItemCount(control), "an item for what the loader reads");
            // Choosing the selected item stores what is stored.
            const std::optional<DisplayStyleKeyWrite> same = prefsItemKeyWrite(control, selected);
            CHECK(same.has_value(), "the selected item writes");
            if (same) CHECK_EQ(diffSettings(before, loaded(afterWrite(store, *same))), 0, "the selected item changes nothing");

            for (long item = 0; item < (long)prefsItemCount(control); item++) {
                const DisplayStyleKeyWrite write = *prefsItemKeyWrite(control, item);
                const SimPlaylistSettings after = loaded(afterWrite(store, write));
                CHECK_EQ(prefsSelectedItem(control, after), item, "the loader reads the item back");
                const unsigned classes = diffSettings(before, after);
                CHECK((classes & ~(unsigned)kLayout) == 0, "kLayout at most");
                CHECK((classes & kGrouping) == 0, "never kGrouping");
                CHECK_EQ(classes, item == selected ? 0u : (unsigned)kLayout, "kLayout, and nothing for the selected item");
                for (DisplayStylePrefsControl other : kPrefsControls) {
                    if (other != control) {
                        CHECK_EQ(prefsSelectedItem(other, after), prefsSelectedItem(other, before), "the others kept");
                    }
                }
                CHECK_EQ(after.headerStyle, before.headerStyle, "List's header style kept");
                // An option item with its style showing, the only way it's enabled, stores what the menu's choice of
                // the same title gives.
                if (control != DisplayStylePrefsControl::Style && prefsControlEnabled(control, before.displayStyle)) {
                    int matched = 0;
                    for (const DisplayStyleChoice &choice : kDisplayStyleChoices) {
                        if (std::string(choice.title) != prefsItemTitle(control, item)) continue;
                        CHECK_EQ(diffSettings(applyChoice(before, choice), after), 0, "the menu's choice");
                        CHECK(choiceMatches(after, choice), "checked in the menu");
                        matched++;
                    }
                    CHECK_EQ(matched, 1, "one menu choice of that title");
                }
                combinations++;
            }
        }
    }
    g_context = "prefs sweep";
    CHECK_EQ(combinations, 3 * 3 * 5 * 3 * 3 * 3 * (3 + 3 + 3), "every store, every item");

    g_context = "prefs: a value no item has";
    SimPlaylistSettings odd = loaded(Store{});
    odd.displayStyle = 7;
    odd.rowsGroupHeaders = 5;
    odd.gridTileSize = -1;
    CHECK_EQ(prefsSelectedItem(DisplayStylePrefsControl::Style, odd), -1, "style");
    CHECK_EQ(prefsSelectedItem(DisplayStylePrefsControl::RowsGroupHeaders, odd), -1, "Rows");
    CHECK_EQ(prefsSelectedItem(DisplayStylePrefsControl::GridTileSize, odd), -1, "Grid");
}

void testPrefsEnabled() {
    for (long style = -1; style <= 3; style++) {
        g_context = "prefs enabled, style " + std::to_string(style);
        CHECK(prefsControlEnabled(DisplayStylePrefsControl::Style, style), "Style always");
        CHECK_EQ(prefsControlEnabled(DisplayStylePrefsControl::RowsGroupHeaders, style), style == kDisplayStyleRows,
                 "Rows' options in Rows only");
        CHECK_EQ(prefsControlEnabled(DisplayStylePrefsControl::GridTileSize, style), style == kDisplayStyleGrid,
                 "Grid's options in Grid only");
        CHECK_EQ(prefsListHeaderSettingsEnabled(style), style == kDisplayStyleList,
                 "List's header display and spacing in List only (P10-1)");
    }

    // Why: in Rows and Grid the view's header style and header height come out the same whatever List's header display and
    // group header spacing are, and Grid's header style has no header row (PlaylistLayoutModel: style 3).
    for (long style : {(long)kDisplayStyleRows, (long)kDisplayStyleGrid}) {
        for (long displaySize = 0; displaySize <= 2; displaySize++) {
            g_context = "List's header settings unread, style " + std::to_string(style) + ", size " +
                        std::to_string(displaySize);
            std::optional<SimPlaylistSettings> first;
            bool same = true;
            for (long headerStyle = 0; headerStyle <= 3; headerStyle++) {
                for (long spacing = 0; spacing <= 2; spacing++) {
                    SimPlaylistSettings s;
                    s.displayStyle = style;
                    s.displaySize = displaySize;
                    s.rowHeight = 20 + 2 * displaySize;
                    s.headerStyle = headerStyle;
                    s.groupHeaderSpacing = spacing;
                    s.headerHeight = groupHeaderHeight(s.rowHeight, headerStyle, spacing);
                    const SimPlaylistSettings styled = styledViewSettings(s);
                    if (!first) first = styled;
                    same = same && styled.headerStyle == first->headerStyle &&
                           (style == kDisplayStyleGrid || styled.headerHeight == first->headerHeight);
                    if (style == kDisplayStyleGrid) CHECK_EQ(styled.headerStyle, 3, "Grid: no header row");
                }
            }
            CHECK(same, "the view's header style, and in Rows its header height, whatever List's settings");
        }
    }
}

// D180: Rows and Grid stay switchable from a right-click whatever the panel shows; List's right-click is as before.
void testRightClickMenu() {
    for (long style = -1; style <= 3; style++) {
        for (bool active : {false, true}) {
            for (std::size_t tracks : {std::size_t(0), std::size_t(1), std::size_t(7)}) {
                g_context = "right-click, style " + std::to_string(style) + (active ? ", active" : ", not active") +
                            ", " + std::to_string(tracks) + " tracks";
                const RightClickMenu menu = rightClickMenu(style, active, tracks);
                if (active && tracks > 0) {
                    CHECK(menu == RightClickMenu::Tracks, "tracks named in the active playlist: the track menu");
                } else if (style == kDisplayStyleList) {
                    CHECK(menu == RightClickMenu::None, "List: nothing, as before");
                } else {
                    CHECK(menu == RightClickMenu::DisplayStyle, "Rows and Grid: the Display Style menu on its own");
                }
            }
        }
    }
    g_context = "right-click, the cases named";
    CHECK(rightClickMenu(kDisplayStyleRows, false, 0) == RightClickMenu::DisplayStyle,
          "Rows with no playlist on screen, or not the active one");
    CHECK(rightClickMenu(kDisplayStyleGrid, false, 0) == RightClickMenu::DisplayStyle, "Grid too");
    CHECK(rightClickMenu(kDisplayStyleGrid, true, 0) == RightClickMenu::DisplayStyle, "Grid, empty space");
    CHECK(rightClickMenu(kDisplayStyleList, false, 0) == RightClickMenu::None, "List, not the active playlist");
    CHECK(rightClickMenu(kDisplayStyleList, true, 0) == RightClickMenu::None, "List, empty space");
}

}  // namespace

int main() {
    @autoreleasepool {
        testTable();
        testSweep();
        testCheckMark();
        testKeyWrites();
        testPanelKeyWrites();
        testPrefsItems();
        testPrefsSweep();
        testPrefsEnabled();
        testRightClickMenu();
    }
    TEST_MAIN_END();
}
