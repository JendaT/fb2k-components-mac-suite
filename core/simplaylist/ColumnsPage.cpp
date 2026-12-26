//
//  ColumnsPage.cpp
//  foo_simplaylist_mac
//
//  See ColumnsPage.h.
//

#include "ColumnsPage.h"

#include "RowsBand.h"
#include "common/Numbers.h"

#include <algorithm>
#include <cmath>
#include <utility>

JL_COMPONENT_BEGIN(simplaylist)

using columns::Column;
using columns::ColumnPtr;
using columns::Columns;
using columns::Set;

namespace {

// A stored width outside the limits shows as it is until it's edited.
std::string widthText(const Column &column) { return num::fixed(column.width, 0); }

}  // namespace

ColumnsPageStore columnsPageStore(columns::Store &store) {
    return {.load = [&store](Set set) { return store.load(set, false); },
            .save = [&store](const Columns &changed, Set set) { return store.save(changed, set, "Preferences"); },
            .customColumns = [&store] { return store.customColumns(); },
            .saveCustomColumns = [&store](columns::CatalogueEdit &edit) { return store.saveCustomColumns(edit); },
            .provided = [&store] { return store.providedColumns(); },
            .newId = [&store] { return store.newCustomId(); }};
}

ColumnsPage::ColumnsPage(ColumnsPageStore store, Executor &executor, bool lists, Host host)
    : m_store(std::move(store)), m_executor(executor), m_showsLists(lists), m_host(std::move(host)) {}

void ColumnsPage::open() {
    m_customRefused = false;
    for (List &list : m_lists) list.refused = false;
    reload();
}

void ColumnsPage::changedElsewhere() {
    if (m_host.editing()) {
        m_reloadOwed = true;
    } else {
        open();
    }
}

void ColumnsPage::editingEnded() {
    if (m_reloadOwed) reloadAfterThisTurn();
}

void ColumnsPage::reloadAfterThisTurn() {
    m_reloadOwed = true;
    m_executor.postMain(m_alive.guard([this] {
        if (m_reloadOwed && !m_host.editing()) reload();
    }));
}

void ColumnsPage::reload() {
    read();
    m_host.show();
}

// The one way anything here comes to be shown.
void ColumnsPage::read() {
    m_reloadOwed = false;
    const columns::CatalogueEdit edit = m_store.customColumns();
    const ColumnPtr selected = m_selected ? m_custom[*m_selected] : nullptr;
    m_custom = edit.columns;
    m_customEditable = edit.saveable && !m_customRefused;
    m_selected = selected ? columns::indexOf(*selected, m_custom) : std::nullopt;
    if (!m_showsLists) return;
    const Columns provided = m_store.provided();
    for (const Set set : {Set::List, Set::Rows}) readList(set, provided, edit.columns);
}

void ColumnsPage::readList(Set set, const Columns &provided, const Columns &custom) {
    const columns::LayoutLoad load = m_store.load(set);
    const Columns items = columns::chooserItems(set, provided, custom);
    const Columns shown = columns::shown(load.columns);
    List &list = listOf(set);
    list.rows.clear();
    if (set == Set::Rows) {
        for (const ColumnPtr &column : columns::rowsAlwaysShownColumns()) list.rows.push_back({column, false, true});
    }
    list.firstShown = list.rows.size();
    list.shownCount = shown.size();
    for (const ColumnPtr &column : shown) list.rows.push_back({column, true, false});
    for (const ColumnPtr &item : items) {
        if (!columns::indexForChooserItem(item, shown, items)) list.rows.push_back({item, false, false});
    }
    list.editable = load.persistable() && !list.refused;
    list.sizesToText = set == Set::Rows && columns::rowsSizesToText(shown);
}

ColumnsPage::Line ColumnsPage::customLine() const {
    if (!m_customEditable) return {prefs_text::kColumnsUnavailable, true};
    return {m_showsLists ? prefs_text::kColumnsPageCustomHint : prefs_text::kCustomColumnsHint, false};
}

void ColumnsPage::select(std::optional<std::size_t> row) {
    m_selected = row && *row < m_custom.size() ? row : std::nullopt;
}

// One change of the stored custom columns, given them and where the column is among them now; none for one to be added. The
// saved column, or nothing when nothing was: then the tables are read again, and say so if they can't be changed.
ColumnPtr ColumnsPage::changeCustom(const ColumnPtr &column, const CustomChange &change) {
    columns::CatalogueEdit edit = m_store.customColumns();
    const std::optional<std::size_t> at = column ? columns::indexOf(*column, edit.columns) : edit.columns.size();
    if (edit.saveable && at) {
        const ColumnPtr changed = change(edit.columns, *at);
        if (m_store.saveCustomColumns(edit)) {
            m_host.changed(std::nullopt);  // a custom column can be in either set
            return changed;
        }
        m_customRefused = true;
    }
    reloadAfterThisTurn();
    return nullptr;
}

void ColumnsPage::add() {
    m_host.endEditing();
    const ColumnPtr saved = changeCustom(nullptr, [this](Columns &all, std::size_t) {
        const auto made = std::make_shared<Column>(prefs_text::kNewColumnName, prefs_text::kNewColumnPattern, 100, columns::Alignment::Left);
        made->setId(m_store.newId());
        all.push_back(made);
        return made;
    });
    if (!saved) return;
    read();
    m_selected = columns::indexOf(*saved, m_custom);
    m_host.show();
    if (m_selected) m_host.reveal(*m_selected);
}

void ColumnsPage::remove() {
    m_host.endEditing();
    if (!m_selected) return;
    const ColumnPtr selected = m_custom[*m_selected];
    const ColumnPtr removed = changeCustom(selected, [&](Columns &all, std::size_t at) {
        all.erase(all.begin() + (std::ptrdiff_t)at);
        return selected;
    });
    if (removed) reload();
}

// A change within one entry. The saved one takes the row's place at once, so the next edit names it as it is now.
void ColumnsPage::replaceCustom(std::size_t row, const std::function<void(Column &)> &change) {
    const ColumnPtr edited = m_custom[row];
    const ColumnPtr saved = changeCustom(edited, [&](Columns &all, std::size_t at) {
        change(*all[at]);
        return all[at];
    });
    if (!saved) return;
    // Whoever was told may have changed the columns in turn, and then these have been read already.
    if (row < m_custom.size() && m_custom[row] == edited) m_custom[row] = saved;
    reloadAfterThisTurn();
}

void ColumnsPage::rename(std::size_t row, std::string name) {
    if (row >= m_custom.size() || m_custom[row]->name == name) return;
    // The layouts link to this entry by id, so a rename needs nothing else.
    replaceCustom(row, [&](Column &column) { column.name = name; });
}

void ColumnsPage::setPattern(std::size_t row, std::string pattern) {
    if (row >= m_custom.size() || m_custom[row]->pattern() == pattern) return;
    replaceCustom(row, [&](Column &column) { column.setPattern(pattern); });
}

void ColumnsPage::setAlignment(std::size_t row, columns::Alignment alignment) {
    if (row >= m_custom.size() || m_custom[row]->alignment == alignment) return;
    replaceCustom(row, [&](Column &column) { column.alignment = alignment; });
}

ColumnsPage::Line ColumnsPage::line(Set set) const {
    if (!listOf(set).editable) return {prefs_text::kColumnsUnavailable, true};
    return {set == Set::Rows ? prefs_text::kRowsColumnsHint : prefs_text::kListColumnsHint, false};
}

ColumnsPage::Look ColumnsPage::look(Set set, std::size_t at) const {
    const List &list = listOf(set);
    if (at >= list.rows.size()) return {};
    const Row &row = list.rows[at];
    Look look;
    look.checked = row.shown || row.always;
    // As the header's menu: not the last column List shows.
    const bool last = set == Set::List && row.shown && list.shownCount == 1;
    look.checkEnabled = list.editable && !row.always && !last;
    look.nameDim = look.widthDim = !list.editable || row.always;
    look.widthEditable = list.editable && row.shown && !list.sizesToText;
    look.widthLabel = row.column->name + prefs_text::kWidthSpoken;
    if (row.always) {
        look.width = prefs_text::kAlwaysShown;
    } else if (row.shown && list.sizesToText) {
        look.width = prefs_text::kAutoWidth;
        look.widthDim = true;
    } else if (row.shown) {
        look.width = widthText(*row.column);
    }
    return look;
}

// One change of a set's stored layout, given it as it is now. Nothing, or the same columns in the same order, changes
// nothing. The tables are read again either way.
void ColumnsPage::changeList(Set set, const ListChange &change) {
    const columns::LayoutLoad load = m_store.load(set);
    const std::optional<Columns> changed = load.persistable() ? change(load.columns) : std::nullopt;
    if (changed && *changed != load.columns) {
        if (m_store.save(*changed, set)) {
            m_host.changed(set);
        } else {
            listOf(set).refused = true;
        }
    }
    reloadAfterThisTurn();
}

void ColumnsPage::check(Set set, std::size_t row, bool on) {
    const List &list = listOf(set);
    if (row >= list.rows.size() || list.rows[row].always) return;
    const ColumnPtr column = list.rows[row].column;
    m_host.endEditing();
    changeList(set, [&](const Columns &layout) -> std::optional<Columns> {
        const Columns items = columns::chooserItems(set, m_store.provided(), m_store.customColumns().columns);
        const Columns shown = columns::shown(layout);
        const std::optional<std::size_t> at = columns::indexOf(*column, shown);
        if (at.has_value() == on) return std::nullopt;  // another panel or page did it first
        if (!on) return columns::toggling(layout, shown[*at], items, set);
        const std::optional<std::size_t> offered = columns::indexOf(*column, items);
        if (!offered) return std::nullopt;
        return columns::toggling(layout, items[*offered], items, set);
    });
}

bool ColumnsPage::changeWidth(Set set, std::size_t row, std::string_view typed, std::optional<double> number) {
    const List &list = listOf(set);
    // The end of an edit sends this whether or not it changed anything.
    if (row >= list.rows.size() || !list.rows[row].shown || typed == widthText(*list.rows[row].column)) return true;
    if (!number || !std::isfinite(*number)) return false;
    const ColumnPtr column = list.rows[row].column;
    const double width = std::round(std::clamp(*number, rows::kMinColumnWidth, rows::kMaxColumnWidth));
    changeList(set, [&](const Columns &layout) -> std::optional<Columns> {
        const Columns shown = columns::shown(layout);
        const std::optional<std::size_t> at = columns::indexOf(*column, shown);
        if (!at) return std::nullopt;
        const ColumnPtr resized = columns::copied(shown[*at]);
        resized->width = width;
        Columns changed = layout;
        *std::find(changed.begin(), changed.end(), shown[*at]) = resized;
        return changed;
    });
    return true;
}

bool ColumnsPage::beginDrag(Set set, std::size_t row) {
    List &list = listOf(set);
    if (!list.editable || row < list.firstShown || row >= list.firstShown + list.shownCount) return false;
    list.dragged = list.rows[row].column;
    return true;
}

std::optional<std::size_t> ColumnsPage::dropRow(Set set, std::int64_t proposed) const {
    const List &list = listOf(set);
    if (!list.editable || !list.dragged) return std::nullopt;
    const auto first = (std::int64_t)list.firstShown;
    return (std::size_t)std::clamp(proposed, first, first + (std::int64_t)list.shownCount);
}

bool ColumnsPage::drop(Set set, std::int64_t row) {
    List &list = listOf(set);
    const ColumnPtr moved = std::exchange(list.dragged, nullptr);
    const auto first = (std::int64_t)list.firstShown, end = first + (std::int64_t)list.shownCount;
    if (!moved || row < first || row > end) return false;
    const ColumnPtr next = row < end ? list.rows[(std::size_t)row].column : nullptr;
    m_host.endEditing();
    changeList(set, [&](const Columns &layout) -> std::optional<Columns> {
        const Columns shown = columns::shown(layout);
        const std::optional<std::size_t> at = columns::indexOf(*moved, shown);
        const std::optional<std::size_t> before = next ? columns::indexOf(*next, shown) : std::nullopt;
        if (!at || (next && !before)) return std::nullopt;
        return columns::moving(layout, shown[*at], before ? shown[*before] : nullptr);
    });
    return true;
}

JL_COMPONENT_END
