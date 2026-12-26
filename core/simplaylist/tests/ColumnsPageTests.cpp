//
//  ColumnsPageTests.cpp
//  foo_simplaylist_mac
//
//  The Columns and Custom Columns pages (ColumnsPage.h) as a platform drives them, over the store's own rules and a config
//  held in memory: what each row shows and takes, what every change writes, keeps and tells, documents that can't be read or
//  kept, changes the page hasn't seen, and an edit that is under way. The component's Tests/SimPlaylistColumnsPageTests.mm
//  has the same page behind its real tables.
//

#define _CRT_SECURE_NO_WARNINGS  // getenv
#include "../ColumnsPage.h"
#include "ScriptedConfig.h"
#include "common/Codec.h"
#include "common/tests/Fakes.h"
#include "simplaylist/PrefsLayout.h"

#include <cmath>
#include <limits>

using namespace jl;
using namespace jl::simplaylist;
using namespace store_script;
using columns::Set;
using columns::ColumnPtr;
using columns::Columns;

namespace {

#define CHECK_TEXT(actual, expected, what) CHECK(std::string(actual) == std::string(expected), what)

const char *const kKeys[] = {"columns", "rows_columns", "custom_columns"};
const char *const kCustom = kKeys[2];

ColumnPtr made(const char *id, const char *name, const char *pattern, double width = 100) {
    auto column = std::make_shared<columns::Column>(name, pattern, width, columns::Alignment::Left);
    column->setId(id);
    return column;
}
ColumnPtr title() { return made("builtin.title", "Title", "%title%", 250); }
ColumnPtr album() { return made("builtin.album", "Album", "%album%", 150); }
ColumnPtr codec() { return made("builtin.codec", "Codec", "%codec%", 60); }
ColumnPtr bpm() { return made("builtin.bpm", "BPM", "%BPM%", 50); }
ColumnPtr one() { return made("custom.1", "One", "%one%"); }
ColumnPtr two() { return made("custom.2", "Two", "%two%"); }

std::string &stored(const char *key) { return host().texts[key]; }
void keep(const char *key, const Columns &list) { stored(key) = columns::write(list); }
Columns read(const char *key) { return columns::parse(stored(key)).columns.value_or(Columns()); }
std::string ids(const char *key) {
    std::string out;
    for (const ColumnPtr &column : read(key)) out += (out.empty() ? "" : " ") + (column->id().empty() ? "-" : column->id());
    return out;
}

struct Page {
    ManualExecutor executor;
    columns::Store store;
    std::string told;               // "list", "rows" and "both", in order
    int shows = 0;
    std::optional<std::size_t> revealed;
    bool editing = false;
    std::function<void()> onEndEditing, onChanged;
    std::unique_ptr<ColumnsPage> page;

    explicit Page(bool lists = true, Columns provided = {})
        : store({scriptedConfig(), [provided] { return columns::Provided{provided, true}; },
                 [](const char *, const std::function<void()> &body) { body(); return true; }, [] { return Uuid::random().text(true); }}) {
        page = std::make_unique<ColumnsPage>(
            columnsPageStore(store), executor, lists,
            ColumnsPage::Host{.changed = [this](std::optional<Set> set) {
                                  told += (told.empty() ? "" : " ") + std::string(!set ? "both" : *set == Set::Rows ? "rows" : "list");
                                  if (onChanged) onChanged();
                              },
                              .show = [this] { shows++; },
                              .reveal = [this](std::size_t row) { revealed = row; },
                              .editing = [this] { return editing; },
                              .endEditing = [this] {
                                  editing = false;
                                  if (onEndEditing) std::exchange(onEndEditing, nullptr)();
                              }});
        page->open();
    }
    ColumnsPage *operator->() { return page.get(); }
    void run() { executor.runMain(); }

    std::size_t row(Set set, std::string_view name) {
        const auto &rows = page->rows(set);
        for (std::size_t i = 0; i < rows.size(); i++) {
            if (rows[i].column->name == name) return i;
        }
        return rows.size();
    }
    // The checked rows, * after one that can't be unchecked.
    std::string shown(Set set) {
        std::string out;
        for (std::size_t i = 0; i < page->rows(set).size(); i++) {
            const ColumnsPage::Look look = page->look(set, i);
            if (look.checked) out += (out.empty() ? "" : ", ") + page->rows(set)[i].column->name + (look.checkEnabled ? "" : "*");
        }
        return out;
    }
    std::string width(Set set, std::string_view name) { return page->look(set, row(set, name)).width; }
    void click(Set set, std::string_view name) {
        const std::size_t at = row(set, name);
        page->check(set, at, !page->look(set, at).checked);
        run();
    }
    bool drag(Set set, std::string_view name, std::int64_t to) {
        if (!page->beginDrag(set, row(set, name))) return false;
        const auto at = page->dropRow(set, to);
        const bool done = at && page->drop(set, (std::int64_t)*at);
        run();
        return done;
    }
};

void start(const char *context) {
    g_context = context;
    host() = Host();
}

void whatTheListsShow() {
    start("nothing stored");
    {
        Page page;
        CHECK_TEXT(page.shown(Set::Rows), "Playing*, Title*, Artist*, Duration", "Rows' after what its rows always show");
        CHECK(!page->rows(Set::List).empty() && page->rows(Set::List)[0].shown, "List begins with what it shows");
        CHECK_TEXT(page.width(Set::Rows, "Artist"), "Always shown", "in place of a width");
        CHECK_TEXT(page.width(Set::Rows, "Duration"), "Auto", "Duration alone");
        CHECK_TEXT(page.width(Set::Rows, "Codec"), "", "one that isn't shown");
        CHECK(host().texts.empty() && page.told.empty(), "and opening the page wrote and told nothing");
        CHECK_EQ(page.shows, 1, "shown once");
    }
    start("a component's columns");
    keep(kCustom, {one()});
    keep("columns", {title(), made("sdk.B", "Rating", "%rating%", 77), album()});
    Page page(true, {made("sdk.A", "Play Count", "%play_count%")});
    CHECK_TEXT(page.shown(Set::List), "Title, Album", "one whose component is away isn't listed");
    for (const Set set : {Set::List, Set::Rows}) {
        const auto &rows = page->rows(set);
        CHECK(rows[rows.size() - 2].column->name == "Play Count" && rows.back().column->name == "One", "one that is here, then the custom ones");
    }
    page.click(Set::List, "Play Count");
    CHECK_TEXT(ids("columns"), "builtin.title sdk.B builtin.album sdk.A", "the hidden one stays stored");

    start("the Custom Columns page");
    Page custom(false);
    CHECK(custom->rows(Set::List).empty() && custom->rows(Set::Rows).empty(), "has no lists");
    CHECK_TEXT(custom->customLine().text, prefs_text::kCustomColumnsHint, "its hint");
    CHECK_TEXT(page->customLine().text, prefs_text::kColumnsPageCustomHint, "and the other page's");
}

void checksAndDrags() {
    start("checks");
    keep("columns", {title(), album()});
    keep("rows_columns", {codec(), bpm()});
    Page page;
    const std::string list = stored("columns");
    page.click(Set::Rows, "Duration");
    CHECK_TEXT(ids("rows_columns"), "builtin.codec builtin.bpm builtin.duration", "after the shown ones");
    CHECK(stored("columns") == list && page.told == "rows", "List's as it was, and Rows' panels told");
    for (const char *name : {"Codec", "BPM", "Duration"}) page.click(Set::Rows, name);
    CHECK(stored("rows_columns").find("\"columns\"") != std::string::npos && ids("rows_columns").empty(), "Rows can do without any");
    page.click(Set::List, "Album");
    CHECK_TEXT(page.shown(Set::List), "Title*", "List can't");
    const std::string last = stored("columns");
    page->check(Set::List, 0, false);
    page.run();
    CHECK(stored("columns") == last, "nor by a check that gets there");
    keep("columns", {title(), bpm()});
    page.told.clear();
    page->check(Set::List, page.row(Set::List, "BPM"), true);
    page.run();
    CHECK(page.told.empty() && page.shown(Set::List) == "Title, BPM", "a check of what is so already changes nothing, and shows it");
    page->check(Set::Rows, 0, false);
    page->check(Set::Rows, 9999, true);
    CHECK(page.told.empty(), "nor does one of a row Rows always shows, or of none");

    start("drags");
    keep("rows_columns", {made("sdk.B", "Rating", "%rating%"), codec(), bpm(), title()});
    Page drags;
    CHECK_TEXT(drags.shown(Set::Rows), "Playing*, Title*, Artist*, Codec, BPM", "what shows");
    CHECK(drags.drag(Set::Rows, "BPM", 0), "above everything");
    CHECK_TEXT(ids("rows_columns"), "sdk.B builtin.bpm builtin.codec builtin.title", "goes above the first shown one");
    CHECK(drags.drag(Set::Rows, "BPM", 99), "below everything");
    CHECK_TEXT(drags.shown(Set::Rows), "Playing*, Title*, Artist*, Codec, BPM", "goes under the last shown one");
    keep("rows_columns", {codec(), bpm()});
    drags->open();
    drags.told.clear();
    CHECK(drags.drag(Set::Rows, "Codec", 3) && drags.drag(Set::Rows, "Codec", 4) && drags.told.empty(), "in place: nothing told");
    CHECK(!drags->beginDrag(Set::Rows, 0) && !drags->beginDrag(Set::Rows, 5), "only shown rows drag");
    CHECK(!drags->dropRow(Set::Rows, 3) && !drags->drop(Set::Rows, 3), "nothing dragged");
    CHECK(drags->beginDrag(Set::Rows, 3) && !drags->dropRow(Set::List, 0), "nor into the other table");
    CHECK(!drags->drop(Set::Rows, 2) && !drags->drop(Set::Rows, 3), "a drop outside ends the drag");
    CHECK(drags->beginDrag(Set::Rows, 3), "a drag");
    drags->endDrag(Set::Rows);
    CHECK(!drags->drop(Set::Rows, 5), "that was ended");
    CHECK(drags->beginDrag(Set::Rows, drags.row(Set::Rows, "Codec")), "a drag");
    keep("rows_columns", {bpm(), album(), codec()});
    drags->changedElsewhere();
    CHECK(drags->drop(Set::Rows, 3), "goes on when its row moves");
    drags.run();
    CHECK_TEXT(ids("rows_columns"), "builtin.codec builtin.bpm builtin.album", "and takes its column");

    start("a drop above a column that has gone meanwhile");
    keep("rows_columns", {codec(), bpm(), album()});
    Page above;
    CHECK(above->beginDrag(Set::Rows, 3), "a drag");
    keep("rows_columns", {codec(), bpm()});
    CHECK(above->drop(Set::Rows, 5), "dropped above the third");
    above.run();
    CHECK(ids("rows_columns") == "builtin.codec builtin.bpm" && above.told.empty(), "moves nothing");
    CHECK_TEXT(above.shown(Set::Rows), "Playing*, Title*, Artist*, Codec, BPM", "and shows what is stored");
}

void widths() {
    start("widths");
    keep("rows_columns", {made("builtin.codec", "Codec", "%codec%", 12), bpm()});
    Page page;
    const std::size_t row = page.row(Set::Rows, "Codec");
    const std::string before = stored("rows_columns");
    CHECK_TEXT(page.width(Set::Rows, "Codec"), "12", "one outside the limits shows as it is");
    CHECK(page->changeWidth(Set::Rows, row, "12", 12) && stored("rows_columns") == before, "and stays when nothing was typed");
    const double inf = std::numeric_limits<double>::infinity();
    CHECK(!page->changeWidth(Set::Rows, row, "wide", std::nullopt) && !page->changeWidth(Set::Rows, row, "1e999", inf) &&
              !page->changeWidth(Set::Rows, row, "nan", std::nan("")) && stored("rows_columns") == before,
          "what is no width puts the old one back");
    struct Case { const char *typed; double number, stored; };
    for (const Case &c : {Case{"90", 90, 90}, {"5", 5, 20}, {"4000", 4000, 400}, {"-3", -3, 20}, {"80.5", 80.5, 81}, {"80.4", 80.4, 80}}) {
        g_context = c.typed;
        CHECK(page->changeWidth(Set::Rows, row, c.typed, c.number), "taken");
        page.run();
        CHECK_DOUBLE_EQ(read("rows_columns")[0]->width, c.stored, "stored");
        CHECK_TEXT(page.width(Set::Rows, "Codec"), std::to_string((int)c.stored), "shown");
    }
    CHECK(page->changeWidth(Set::Rows, 0, "50", 50) && page->changeWidth(Set::Rows, 9999, "50", 50), "a row without one takes none");
    keep("rows_columns", {bpm()});
    const std::string gone = stored("rows_columns");
    page.told.clear();
    page->changeWidth(Set::Rows, row, "70", 70);
    page.run();
    CHECK(stored("rows_columns") == gone && page.told.empty(), "a column that has gone isn't brought back");
}

void looks() {
    start("looks");
    keep("rows_columns", {codec(), bpm()});
    Page page;
    const auto look = [&](std::size_t row) { return page->look(Set::Rows, row); };
    CHECK(look(0).nameDim && look(0).widthDim && !look(0).widthEditable && look(0).checked && !look(0).checkEnabled, "always shown");
    CHECK(!look(3).nameDim && !look(3).widthDim && look(3).widthEditable && look(3).checkEnabled, "shown");
    CHECK(!look(5).checked && look(5).checkEnabled && !look(5).widthEditable && look(5).width.empty(), "offered");
    CHECK_TEXT(look(3).widthLabel, "Codec width", "spoken");
    CHECK(!look(9999).checked && look(9999).width.empty(), "no such row");
    keep("rows_columns", {made("builtin.duration", "Duration", "[%length%]", 50)});
    page->open();
    CHECK(look(3).width == "Auto" && look(3).widthDim && !look(3).nameDim && !look(3).widthEditable, "Duration alone");
}

void customColumns() {
    start("a new column");
    Page page;
    CHECK(page->customEditable() && !page->canRemove(), "none yet");
    page->remove();
    CHECK(page.told.empty() && stored(kCustom).empty(), "nothing to remove");
    page->add();
    Columns now = read(kCustom);
    CHECK(now.size() == 1 && now[0]->name == "New Column" && now[0]->pattern() == "%field%" && now[0]->width == 100, "is stored");
    CHECK(now[0]->id().size() == 43 && now[0]->id().rfind("custom.", 0) == 0, "with an id");
    CHECK(page.told == "both" && page->selected() == std::size_t(0) && page.revealed == std::size_t(0) && page->canRemove(), "selected, in view");
    CHECK(page->rows(Set::List).back().column->name == "New Column" && page->rows(Set::Rows).back().column->name == "New Column", "in both lists");

    start("edits keep the id and a later version's fields");
    stored(kCustom) = R"({"later":1,"columns":[{"id":"custom.1","name":"One","pattern":"%one%","width":77,"alignment":"left","glow":"warm"}]})";
    Page edits;
    edits->rename(0, "Uno");
    edits->setPattern(0, "%uno%");
    edits->setAlignment(0, columns::Alignment::Right);
    CHECK_TEXT(edits.told, "both both both", "each at once, also before the page has read again");
    edits.run();
    now = read(kCustom);
    CHECK(now.size() == 1 && now[0]->id() == "custom.1" && now[0]->name == "Uno" && now[0]->pattern() == "%uno%" &&
              now[0]->alignment == columns::Alignment::Right && now[0]->width == 77,
          "the entry");
    CHECK(stored(kCustom).find("glow") != std::string::npos && stored(kCustom).find("later") != std::string::npos, "with its fields");
    edits->rename(0, "Uno");
    edits->setPattern(0, "%uno%");
    edits->setAlignment(0, columns::Alignment::Right);
    edits->rename(7, "None");
    CHECK_TEXT(edits.told, "both both both", "an edit that changes nothing writes nothing");

    start("there and back before the page has read again");
    keep(kCustom, {one()});
    Page back;
    back->rename(0, "Uno");
    back->rename(0, "One");
    back->setPattern(0, "%uno%");
    back->setPattern(0, "%one%");
    back->setAlignment(0, columns::Alignment::Right);
    back->setAlignment(0, columns::Alignment::Left);
    back.run();
    now = read(kCustom);
    CHECK(now[0]->name == "One" && now[0]->pattern() == "%one%" && now[0]->alignment == columns::Alignment::Left, "the last edit counts");

    start("changed unseen");
    keep(kCustom, {one(), two()});
    Page unseen;
    unseen->select(1);
    keep(kCustom, {two(), made("custom.3", "Three", "%three%")});
    unseen->rename(1, "Zwei");
    unseen.run();
    CHECK(ids(kCustom) == "custom.2 custom.3" && read(kCustom)[0]->name == "Zwei", "an edit goes by id, not by row");
    CHECK(unseen->selected() == std::size_t(0), "and so does the selection");
    keep(kCustom, {made("custom.3", "Three", "%three%")});
    const std::string left = stored(kCustom);
    unseen->rename(0, "Back");
    unseen.run();
    CHECK(stored(kCustom) == left && unseen->custom().size() == 1 && !unseen->selected(), "one that has gone isn't brought back");
    unseen->select(9);
    CHECK(!unseen->selected(), "no such row");
    unseen->select(0);
    unseen->remove();
    CHECK(read(kCustom).empty() && unseen->custom().empty() && !unseen->canRemove(), "removed");

    start("whoever is told changes them again");
    keep(kCustom, {one(), two()});
    Page nested;
    nested.onChanged = [&] {
        nested.onChanged = nullptr;
        keep(kCustom, {two(), one()});
        nested->changedElsewhere();
    };
    nested->rename(1, "Deux");
    CHECK(nested->custom().size() == 2 && nested->custom()[1]->name == "One", "no entry takes another's row");
    nested.onChanged = [&] {
        nested.onChanged = nullptr;
        keep(kCustom, {one()});
        nested->changedElsewhere();
    };
    nested->setPattern(1, "%1%");
    nested.run();
    CHECK(nested->custom().size() == 1 && nested->custom()[0]->pattern() == "%one%", "and the page shows what is stored then");
}

void documentsThatCantBeKept() {
    for (const bool refused : {false, true}) {
        for (const char *key : kKeys) {
            start(key);
            keep("columns", {title(), album()});
            keep("rows_columns", {codec(), bpm()});
            keep(kCustom, {one()});
            const auto before = host().texts;
            (refused ? host().refused : host().unreadable).insert(key);
            Page page;
            const auto usable = [&](const char *which) {
                return which == kCustom ? page->customEditable() : page->editable(which == kKeys[1] ? Set::Rows : Set::List);
            };
            const auto change = [&] {
                if (key == kCustom) page->add();
                else page.click(key == kKeys[1] ? Set::Rows : Set::List, "Key");
                page.run();
            };
            if (refused) {
                CHECK(usable(key), "there to use");
                change();
            }
            for (const char *each : kKeys) CHECK_EQ(usable(each), each != key, "only its table is disabled");
            const ColumnsPage::Line line = key == kCustom ? page->customLine() : page->line(key == kKeys[1] ? Set::Rows : Set::List);
            CHECK(line.warning && std::string(line.text) == prefs_text::kColumnsUnavailable, "with the line that says so");
            if (key != kCustom) {
                const Set set = key == kKeys[1] ? Set::Rows : Set::List;
                bool takes = page->beginDrag(set, set == Set::Rows ? 3 : 0);
                for (std::size_t i = 0; i < page->rows(set).size(); i++) takes = takes || page->look(set, i).checkEnabled || page->look(set, i).widthEditable;
                CHECK(!takes, "nothing in it takes input");
            }
            change();
            CHECK(host().texts == before && page.told.empty(), "what's stored stays, and nobody is told");
            host().refused.clear();
            host().unreadable.clear();
            page->changedElsewhere();
            CHECK(usable(key), "back once it works");
        }
    }

    start("a load that says nothing may be saved");
    ManualExecutor executor;
    int saves = 0;
    ColumnsPage unsaveable(
        {.load = [](Set) { return columns::LayoutLoad{.columns = {title(), album()}, .layoutState = columns::DocumentState::CopyFailed}; },
         .save = [&](const Columns &, Set) { return ++saves > 0; },
         .customColumns = [] { return columns::CatalogueEdit{{one()}, false}; },
         .saveCustomColumns = [&](columns::CatalogueEdit &) { return ++saves > 0; },
         .provided = [] { return Columns(); },
         .newId = [] { return std::string("custom.3"); }},
        executor, true,
        {.changed = [](std::optional<Set>) {}, .show = [] {}, .reveal = [](std::size_t) {}, .editing = [] { return false; }, .endEditing = [] {}});
    unsaveable.open();
    unsaveable.check(Set::List, 1, false);
    unsaveable.changeWidth(Set::Rows, 3, "77", 77);
    unsaveable.add();
    unsaveable.rename(0, "Uno");
    unsaveable.select(0);
    unsaveable.remove();
    executor.runMain();
    CHECK_EQ(saves, 0, "is never followed by a save");

    start("a text that isn't UTF-8");
    keep(kCustom, {one()});
    const std::string before = stored(kCustom);
    Page page;
    page->rename(0, "One\xED\xA0\xBD");
    page.run();
    CHECK(stored(kCustom) == before && page.told.empty() && !page->customEditable() && page->custom()[0]->name == "One", "is refused");
}

void editsUnderWay() {
    start("a change elsewhere during an edit");
    keep("columns", {title(), album()});
    keep(kCustom, {one()});
    Page page;
    page.editing = true;
    keep("columns", {codec(), title()});
    page->changedElsewhere();
    page.run();
    CHECK(page.shows == 1 && page.shown(Set::List) == "Title, Album", "waits");
    page->editingEnded();
    page.run();
    CHECK(page.shows == 1, "also while the edit has moved on to another field");
    page.editing = false;
    page->editingEnded();
    CHECK(page.shows == 1, "until a turn after its end");
    page.run();
    CHECK(page.shows == 2 && page.shown(Set::List) == "Codec, Title", "then it shows");
    page->editingEnded();
    page.run();
    CHECK_EQ(page.shows, 2, "an end with nothing waiting reads nothing");

    g_context = "a check during an edit";
    page.editing = true;
    page.onEndEditing = [&] { page->rename(0, "Uno"); };
    page.click(Set::Rows, "Codec");
    CHECK(read(kCustom)[0]->name == "Uno" && ids("rows_columns") == "builtin.duration builtin.codec", "both are stored");

    g_context = "- during an edit of the selected column";
    page->select(0);
    page.onEndEditing = [&] { page->rename(0, "Eins"); };
    page->remove();
    CHECK(read(kCustom).empty(), "takes it, by its new name too");

    // The refused save is forgotten only by a post that finds no edit.
    start("a change elsewhere during an edit, after a refused save");
    keep("columns", {title(), album()});
    Page refused;
    host().refused.insert("columns");
    refused.click(Set::List, "Codec");
    host().refused.clear();
    refused.editing = true;
    refused->changedElsewhere();
    refused.editing = false;
    refused->editingEnded();
    refused.run();
    CHECK(!refused->editable(Set::List), "stays disabled");
    refused->changedElsewhere();
    CHECK(refused->editable(Set::List), "until the next");

    start("a page that has gone");
    keep(kCustom, {one()});
    Page gone;
    gone->rename(0, "Uno");
    gone.page.reset();
    gone.run();
    CHECK_EQ(gone.shows, 1, "reads nothing more, and its edit is stored");
    CHECK_TEXT(read(kCustom)[0]->name, "Uno", "stored");
}

void tables() {
    start("the tables' columns");
    double custom = 0, list = 0, rows = 0;
    for (const auto &column : columns_page::kCustomTable) custom += column.width;
    for (const auto &column : columns_page::kListTable) list += column.width;
    for (const auto &column : columns_page::kRowsTable) rows += column.width;
    CHECK(custom <= 592 && list <= prefs_layout::kInnerWidth && rows <= prefs_layout::kInnerWidth, "fit their cards");
    CHECK_EQ(std::size(prefs_text::kColumnAlignmentItems), 3, "an item per alignment");
}

}  // namespace

int main() {
    whatTheListsShow();
    checksAndDrags();
    widths();
    looks();
    customColumns();
    documentsThatCantBeKept();
    editsUnderWay();
    tables();
    TEST_MAIN_END();
}
