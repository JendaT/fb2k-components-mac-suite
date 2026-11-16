//
//  DisplayStyleOptionsTests.mm
//  foo_simplaylist_mac
//
//  Unit tests for DisplayStyleOptions.h, the Display Style menu's options: the table (three sections, each choice with its
//  own style's option only, List's four titles and values as Preferences' Header Display has them, every style one the
//  loader accepts); over a sweep of stored settings, every choice costs kLayout at most, never kGrouping, and nothing when
//  it is the checked one; what applyChoice gives is what the loader reads after the choice's key writes, headerHeight
//  included; one check mark after any choice; and the key writes themselves. The loader here does what
//  Integration/SimPlaylistSettingsLoader.mm does for these keys, with its row heights (shared/UIStyles.h). Compiled
//  standalone (no SDK); gating phase of Scripts/build.sh.
//
// TEST_DEPS: src/Core/SimPlaylistSettings.mm
// TEST_FRAMEWORKS: AppKit

#import "../../../shared/UIStyles.h"
#include "../src/Core/DisplayStyleOptions.h"
#import "TestHarness.h"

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

// The store after a choice's key writes.
Store afterWrites(Store store, const DisplayStyleChoice &choice) {
    for (const DisplayStyleKeyWrite &write : choiceKeyWrites(choice)) {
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
    }
    return store;
}

std::vector<Store> sweep() {
    std::vector<Store> stores;
    for (long size = 0; size <= 2; size++)
        for (long spacing = 0; spacing <= 2; spacing++)
            for (long header = 0; header <= 4; header++)  // 4: a stored value outside List's four
                for (long style = 0; style <= 2; style++)
                    for (long rows = 0; rows <= 1; rows++)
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
    CHECK_EQ(kDisplayStyleChoiceCount, 9, "four List options, two Rows, three Grid");
    const DisplayStyle styles[] = {kDisplayStyleList, kDisplayStyleList, kDisplayStyleList, kDisplayStyleList,
                                   kDisplayStyleRows, kDisplayStyleRows, kDisplayStyleGrid, kDisplayStyleGrid,
                                   kDisplayStyleGrid};
    const char *titles[] = {"Above tracks",       "Album art aligned",     "Inline (no header row)",
                            "Under album art",    "With Group Headers",    "Without Group Headers",
                            "Small Tiles",        "Medium Tiles",          "Large Tiles"};
    const long options[] = {0, 1, 2, 3, 1, 0, 0, 1, 2};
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
    CHECK_STR(displayStyleSectionTitle(kDisplayStyleList), "List", "List");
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
    CHECK_EQ(combinations, 3 * 3 * 5 * 3 * 2 * 3 * 9, "every store, every choice");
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
    const auto large = choiceKeyWrites(kDisplayStyleChoices[8]);
    CHECK(large[1].key == DisplayStyleKey::GridTileSize && large[1].value == 2 && large[0].value == 2,
          "Large Tiles: display_style 2, grid_tile_size 2");
}

}  // namespace

int main() {
    @autoreleasepool {
        testTable();
        testSweep();
        testCheckMark();
        testKeyWrites();
    }
    TEST_MAIN_END();
}
