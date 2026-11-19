//
//  ColumnSortTests.cpp
//  foo_simplaylist_mac
//
//  Core/ColumnSort.h, as plain C++ (p9-design P9-7, N2): what each column sorts by (P9-D13) for every built-in column,
//  with their patterns as ColumnDefinition.mm's templates have them (Duration's %length% by %length_seconds%; Item index,
//  Queue # and Playing not sortable), a custom %LENGTH% and a custom pattern with %list_index% or %list_total% in it, a
//  provider column with and without a sort script and one that's position-dependent; which way a click sorts (P9-D12);
//  the identity order; the header menu's titles and its sort block (N4: Undo Sort only with a live mark whose sort made an
//  undo point; the check mark on the mark's direction, only in its column's menu; both sort items disabled for a column
//  that can't sort or a state that isn't Enabled). Run by Scripts/build.sh.
//

#include "../src/Core/ColumnSort.h"
#include "TestHarness.h"

#include <optional>
#include <string>
#include <vector>

using namespace simplaylist;

namespace {

#define CHECK_STR(actual, expected, what)                                                      \
    do {                                                                                       \
        g_checks++;                                                                            \
        const std::string chk_a = (actual), chk_e = (expected);                                \
        if (chk_a != chk_e) {                                                                  \
            FAIL_AT(__FILE__, __LINE__, "%s: got \"%s\", expected \"%s\"", what, chk_a.c_str(), \
                    chk_e.c_str());                                                            \
        }                                                                                      \
    } while (0)

// What a column sorts by, "-" for nothing.
std::string sortedBy(const ColumnSortInput &input) {
    const std::optional<std::string> pattern = columnSortPattern(input);
    return pattern ? *pattern : "-";
}

ColumnSortInput builtin(const std::string &key, const std::string &pattern, bool queue = false) {
    ColumnSortInput input;
    input.identifier = "builtin." + key;
    input.pattern = pattern;
    input.isQueuePosition = queue;
    return input;
}

ColumnSortInput custom(const std::string &pattern) {
    ColumnSortInput input;
    input.identifier = "custom.fixture-column";
    input.pattern = pattern;
    return input;
}

ColumnSortInput provider(const std::string &pattern, std::optional<std::string> script, bool positionDependent) {
    ColumnSortInput input;
    input.identifier = "sdk.fixture-provider-column";
    input.pattern = pattern;
    input.providerSortScript = std::move(script);
    input.providerPositionDependent = positionDependent;
    return input;
}

PlaylistRef refOf(int n) {
    PlaylistRef ref;
    ref.bytes[15] = (uint8_t)n;
    return ref;
}

SortMark mark(const std::string &column, bool descending, bool undo) {
    SortMark made;
    made.ref = refOf(1);
    made.columnId = column;
    made.descending = descending;
    made.madeUndoPoint = undo;
    return made;
}

void testBuiltins() {
    struct Row {
        const char *key;
        const char *pattern;
        bool queue;
        const char *sortedBy;
    };
    // ColumnDefinition.mm's availableColumnTemplates, in its order.
    const Row rows[] = {
        {"tracknumber", "%tracknumber%", false, "%tracknumber%"},
        {"list_index", "%list_index%", false, "-"},
        {"artist", "%artist%", false, "%artist%"},
        {"album", "%album%", false, "%album%"},
        {"artist_album", "$if2(%album artist%,%artist%)[ / %album%]", false, "$if2(%album artist%,%artist%)[ / %album%]"},
        {"title", "%title%", false, "%title%"},
        {"title_track_artist", "%title%[ / %track artist%]", false, "%title%[ / %track artist%]"},
        {"date", "%date%", false, "%date%"},
        {"duration", "%length%", false, "%length_seconds%"},
        {"codec", "%codec%", false, "%codec%"},
        {"bitrate", "%bitrate%", false, "%bitrate%"},
        {"samplerate", "[%samplerate% Hz][, %__bitspersample%-bit]", false, "[%samplerate% Hz][, %__bitspersample%-bit]"},
        {"bpm", "%BPM%", false, "%BPM%"},
        {"key", "%INITIALKEY%", false, "%INITIALKEY%"},
        {"queue_position", "__queue_position__", true, "-"},
        {"playing", "", false, "-"},
        {"filename", "%filename%", false, "%filename%"},
        {"filename_ext", "%filename_ext%", false, "%filename_ext%"},
        {"path", "%path%", false, "%path%"},
        {"filesize", "%filesize%", false, "%filesize%"},
    };
    for (const Row &row : rows) {
        g_context = std::string("built-in ") + row.key;
        CHECK_STR(sortedBy(builtin(row.key, row.pattern, row.queue)), row.sortedBy, "sorts by");
    }
}

void testCustomAndProvider() {
    g_context = "custom";
    CHECK_STR(sortedBy(custom("%LENGTH%")), "%length_seconds%", "%LENGTH% in any case: by %length_seconds%");
    CHECK_STR(sortedBy(custom("%Length%")), "%length_seconds%", "mixed case too");
    CHECK_STR(sortedBy(custom("[%length%]")), "[%length%]", "only exactly %length%: anything around it sorts as shown");
    CHECK_STR(sortedBy(custom("%list_index%. %title%")), "-", "%list_index% in it: not sortable");
    CHECK_STR(sortedBy(custom("%title% of %LIST_TOTAL%")), "-", "%list_total% in it, in any case: not sortable");
    CHECK_STR(sortedBy(custom("   ")), "-", "blank: not sortable");
    CHECK_STR(sortedBy(custom("%album% %title%")), "%album% %title%", "anything else as shown");

    g_context = "provider";
    CHECK_STR(sortedBy(provider("%play_count%", std::nullopt, false)), "%play_count%",
              "no sort script (null): its display pattern");
    CHECK_STR(sortedBy(provider("%play_count%", std::string(""), false)), "%play_count%",
              "an empty sort script counts as none");
    CHECK_STR(sortedBy(provider("$date(%last_played%)", std::string("%last_played_raw%"), false)), "%last_played_raw%",
              "its sort script");
    CHECK_STR(sortedBy(provider("%rating%", std::string("%rating_raw%"), true)), "-", "position-dependent: not sortable");
    CHECK_STR(sortedBy(provider("%x%", std::string("%list_index%"), false)), "-",
              "a sort script with %list_index%: not sortable");
    CHECK_STR(sortedBy(provider("%length%", std::nullopt, false)), "%length_seconds%",
              "a provider's %length%, with no script, as Duration");
}

void testDirection() {
    g_context = "direction";
    CHECK(nextSortDirection(std::nullopt, "builtin.title") == SortDirection::Ascending, "no mark: ascending");
    CHECK(nextSortDirection(mark("builtin.title", false, true), "builtin.title") == SortDirection::Descending,
          "this column ascending: descending");
    CHECK(nextSortDirection(mark("builtin.title", true, true), "builtin.title") == SortDirection::Ascending,
          "this column descending: ascending");
    CHECK(nextSortDirection(mark("builtin.artist", false, true), "builtin.title") == SortDirection::Ascending,
          "another column's mark: ascending");
    CHECK(nextSortDirection(mark("builtin.title", false, false), "builtin.title") == SortDirection::Descending,
          "this column ascending with no undo point (in order already): descending");
}

void testIdentity() {
    g_context = "identity";
    CHECK(isIdentityOrder({}), "empty");
    CHECK(isIdentityOrder({0}), "one");
    CHECK(isIdentityOrder({0, 1, 2, 3}), "in order");
    CHECK(!isIdentityOrder({1, 0, 2, 3}), "two swapped");
    CHECK(!isIdentityOrder({0, 1, 3, 2}), "the last two swapped");
    CHECK(!isIdentityOrder({3, 2, 1, 0}), "reversed");
}

void testTitles() {
    g_context = "titles";
    CHECK_STR(sortAscendingTitle("Title"), "Sort Ascending by \xE2\x80\x9CTitle\xE2\x80\x9D", "ascending, in curly quotes");
    CHECK_STR(sortDescendingTitle("#"), "Sort Descending by \xE2\x80\x9C#\xE2\x80\x9D", "descending");
    CHECK_STR(undoSortTitle(), "Undo Sort", "undo");
}

// "A+ D- U" style: each item's kind, + enabled or - disabled, * checked.
std::string described(const std::vector<HeaderSortItem> &items) {
    std::string out;
    for (const HeaderSortItem &item : items) {
        if (!out.empty()) out += " ";
        out += item.kind == HeaderSortItemKind::Ascending ? "A" : item.kind == HeaderSortItemKind::Descending ? "D" : "U";
        out += item.enabled ? "+" : "-";
        if (item.checked) out += "*";
    }
    return out;
}

void testMenu() {
    const std::string title = "builtin.title";
    struct Row {
        const char *what;
        bool sortable;
        ColumnSortState state;
        std::optional<SortMark> mark;
        const char *items;
    };
    const Row rows[] = {
        {"no mark", true, ColumnSortState::Enabled, std::nullopt, "A+ D+"},
        {"a column that can't sort", false, ColumnSortState::Enabled, std::nullopt, "A- D-"},
        {"a reorder lock", true, ColumnSortState::Disabled, std::nullopt, "A- D-"},
        {"nothing to order", true, ColumnSortState::Hidden, std::nullopt, "A- D-"},
        {"this column ascending, sorted", true, ColumnSortState::Enabled, mark(title, false, true), "A+* D+ U+"},
        {"this column descending, sorted", true, ColumnSortState::Enabled, mark(title, true, true), "A+ D+* U+"},
        {"this column ascending, in order already", true, ColumnSortState::Enabled, mark(title, false, false), "A+* D+"},
        {"another column's mark, sorted", true, ColumnSortState::Enabled, mark("builtin.artist", false, true), "A+ D+ U+"},
        {"another column's mark, in order already", true, ColumnSortState::Enabled, mark("builtin.artist", true, false),
         "A+ D+"},
        {"a mark under a lock since", true, ColumnSortState::Disabled, mark(title, false, true), "A-* D- U+"},
    };
    for (const Row &row : rows) {
        g_context = std::string("menu: ") + row.what;
        const std::vector<HeaderSortItem> items = headerSortItems("Title", title, row.sortable, row.state, row.mark);
        CHECK_STR(described(items), row.items, "the items in order");
        if (items.size() >= 2) {
            CHECK_STR(items[0].title, sortAscendingTitle("Title"), "the first names its column");
            CHECK_STR(items[1].title, sortDescendingTitle("Title"), "the second too");
        }
        if (items.size() == 3) CHECK_STR(items[2].title, "Undo Sort", "then Undo Sort");
    }
}

}  // namespace

int main() {
    testBuiltins();
    testCustomAndProvider();
    testDirection();
    testIdentity();
    testTitles();
    testMenu();
    TEST_MAIN_END();
}
