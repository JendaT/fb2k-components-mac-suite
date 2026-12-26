//
//  ColumnsPage.h
//  foo_simplaylist_mac
//
//  The preferences pages that edit columns: Custom Columns, the table of the user's own columns, and Columns, which has that
//  table too and under it List's columns and Rows': what a set shows first, in its order, then what else its chooser offers.
//  A check adds or takes off, a drag of a shown row reorders, and Rows' have a width. What the tables hold, how each row
//  looks, every change, and who hears of it are here; the platform has the tables, their fields and the drag itself.
//
//  No change saves what the page has loaded. Each reads the stored document, finds the column it names there by its id
//  (columns::indexOf), makes the one change, saves, tells, and reads again; a column that has gone drops the change. So a
//  header edit in a panel, or a column made on the other page, can't be undone by a page that hadn't seen it. That holds
//  only over the live config: over a draft that is applied later it would be undone.
//
//  What anything else changes is read again too, once no field here is being edited: a reload would take its editor. After
//  a change from a field, the page reads in a turn of its own, as the edit may be moving on to another field.
//
//  A document that can't be read or kept leaves its table disabled, with a line in place of its hint that says so.
//
//  Main thread only. Unit tested in tests/ColumnsPageTests.cpp and the component's Tests/SimPlaylistColumnsPageTests.mm.
//

#pragma once

#include "ColumnStore.h"
#include "PrefsLayout.h"
#include "PrefsText.h"
#include "common/Executor.h"

#include <array>
#include <functional>
#include <optional>
#include <span>
#include <string>
#include <string_view>
#include <vector>

JL_COMPONENT_BEGIN(simplaylist)

namespace columns_page {

// The tables' own columns. One that isn't fixed can be dragged down to minWidth, and the last such takes what is left.
struct TableColumn {
    const char *id, *title;
    double width, minWidth;
    bool fixed;
};
inline constexpr const char *kName = "name";        // also the key of the lists' names
inline constexpr const char *kAlign = "align";
inline constexpr const char *kPattern = "pattern";
inline constexpr const char *kShown = "shown";      // a checkbox
inline constexpr const char *kWidth = "width";
inline constexpr TableColumn kCustomTable[] = {
    {kName, "Name", 120, 60, false}, {kAlign, "Align", 65, 65, true}, {kPattern, "Pattern", 273, 100, false}};
inline constexpr TableColumn kListTable[] = {{kShown, "", 24, 24, true}, {kName, "Column", 240, 60, false}};
inline constexpr TableColumn kRowsTable[] = {
    {kShown, "", 24, 24, true}, {kName, "Column", 144, 60, false}, {kWidth, "Width", 100, 100, true}};

inline constexpr double kRowHeight = 20;
inline constexpr double kCustomTableHeight = 300;
inline constexpr double kCustomTableHeightOverLists = 140;  // the same table on the Columns page
inline constexpr double kListTableHeight = 280;

inline constexpr int kCustomHintLines = 1, kListHintLines = 2;          // the room a card's hint has at least
inline constexpr double kHintGap = prefs_layout::kRowGap - 4;           // between it and the table
inline constexpr double kAddRemoveGap = 6;                              // between the custom columns and the +/- under them
inline constexpr double kAddRemoveWidth = 48, kAddRemoveHeight = 24;    // both buttons, half each

}  // namespace columns_page

// The stored documents, as columns::Store has them. Every load reads, and a save says whether it was confirmed.
struct ColumnsPageStore {
    std::function<columns::LayoutLoad(columns::Set)> load;
    std::function<bool(const columns::Columns &, columns::Set)> save;
    std::function<columns::CatalogueEdit()> customColumns;
    std::function<bool(columns::CatalogueEdit &)> saveCustomColumns;
    std::function<columns::Columns()> provided;   // the columns other components offer
    std::function<std::string()> newId;           // for a custom column
};
ColumnsPageStore columnsPageStore(columns::Store &store);  // the store outlives it

class ColumnsPage {
public:
    struct Host {
        std::function<void(std::optional<columns::Set>)> changed;  // tell the others: that set's columns, or, with none, both sets'
        // Everything, and the selection: read selected() before filling the table, and send no select() for what the table
        // reports while it is filled and its selection set. That would lose the selection.
        std::function<void()> show;
        std::function<void(std::size_t)> reveal;       // scroll to this row of the custom columns
        std::function<bool()> editing;                 // whether a field of this page is being edited
        std::function<void()> endEditing;              // which saves it. What is clicked doesn't do that by itself
    };
    // lists: the Columns page. Otherwise Custom Columns.
    ColumnsPage(ColumnsPageStore store, Executor &executor, bool lists, Host host);

    void open();              // reads and shows; also whenever the page comes on screen
    void changedElsewhere();  // something else changed the columns while the page is on screen
    void editingEnded();      // also by Escape, once the field has its old text back

    struct Line {
        const char *text;
        bool warning;
    };

    // Custom columns
    const columns::Columns &custom() const { return m_custom; }
    bool customEditable() const { return m_customEditable; }
    Line customLine() const;
    std::optional<std::size_t> selected() const { return m_selected; }
    void select(std::optional<std::size_t> row);
    bool canRemove() const { return m_customEditable && m_selected; }
    void add();
    void remove();  // the selected one
    // The end of an edit sends these whether or not it changed anything. A text that isn't UTF-8 can't be kept, which counts as
    // a refused save.
    void rename(std::size_t row, std::string name);
    void setPattern(std::size_t row, std::string pattern);
    void setAlignment(std::size_t row, columns::Alignment alignment);

    // A row of List's table or Rows': one of the set's shown columns, one its chooser offers, or one Rows always shows.
    struct Row {
        columns::ColumnPtr column;
        bool shown = false, always = false;
    };
    struct Look {
        bool checked = false, checkEnabled = false;
        bool nameDim = false;
        std::string width;                     // what the width field shows
        bool widthEditable = false, widthDim = false;
        std::string widthLabel;                // for a screen reader. The checkbox's is the column's name
    };
    const std::vector<Row> &rows(columns::Set set) const { return listOf(set).rows; }
    bool editable(columns::Set set) const { return listOf(set).editable; }
    Line line(columns::Set set) const;
    Look look(columns::Set set, std::size_t row) const;

    void check(columns::Set set, std::size_t row, bool on);
    // What was typed, and the number in it by the user's locale, if it is one. False if the field has to show the stored width again.
    bool changeWidth(columns::Set set, std::size_t row, std::string_view typed, std::optional<double> number);

    // A drag within one table. What is dragged is the column: its row can move meanwhile.
    bool beginDrag(columns::Set set, std::size_t row);
    void endDrag(columns::Set set) { listOf(set).dragged = nullptr; }
    // The row that the drop goes above, for a pointer over that one: among the shown ones. Nothing if it can't be dropped.
    std::optional<std::size_t> dropRow(columns::Set set, std::int64_t proposed) const;
    bool drop(columns::Set set, std::int64_t row);

private:
    // One of the two tables, as last read.
    struct List {
        std::vector<Row> rows;
        std::size_t firstShown = 0, shownCount = 0;  // the shown columns come after those Rows always shows
        bool editable = false;
        // Its last save was refused, which a read alone doesn't foresee (a malformed document whose copy can't be made): the table
        // stays disabled until something else changes or the page is opened again.
        bool refused = false;
        bool sizesToText = false;
        columns::ColumnPtr dragged;
    };
    List &listOf(columns::Set set) { return m_lists[(std::size_t)set]; }
    const List &listOf(columns::Set set) const { return m_lists[(std::size_t)set]; }

    void read();
    void readList(columns::Set set, const columns::Columns &provided, const columns::Columns &custom);
    void reload();
    void reloadAfterThisTurn();

    using CustomChange = std::function<columns::ColumnPtr(columns::Columns &columns, std::size_t at)>;
    columns::ColumnPtr changeCustom(const columns::ColumnPtr &column, const CustomChange &change);
    void replaceCustom(std::size_t row, const std::function<void(columns::Column &)> &change);
    using ListChange = std::function<std::optional<columns::Columns>(const columns::Columns &layout)>;
    void changeList(columns::Set set, const ListChange &change);

    const ColumnsPageStore m_store;
    Executor &m_executor;
    const bool m_showsLists;
    const Host m_host;
    // As last read. They change only with a reload, but for an edited entry, which the one saved takes the place of.
    columns::Columns m_custom;
    std::optional<std::size_t> m_selected;
    bool m_customEditable = false, m_customRefused = false;  // as a List's
    std::array<List, 2> m_lists;
    bool m_reloadOwed = false;  // what's stored changed, and the tables wait for the end of an edit or for this turn's
    LifeToken m_alive;
};

JL_COMPONENT_END
