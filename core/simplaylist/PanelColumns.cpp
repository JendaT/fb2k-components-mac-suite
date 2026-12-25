//
//  PanelColumns.cpp
//

#include "PanelColumns.h"

#include "SettingsReader.h"

#include <algorithm>
#include <utility>

JL_COMPONENT_BEGIN(simplaylist)

namespace {

constexpr Millis kScrollEnd{300};
constexpr const char *kEdited = "panel column layout";

// Whether Rows draws both alike, so a reload that found the same set redraws nothing.
bool drawnAlike(const columns::Columns &a, const columns::Columns &b) {
    return std::equal(a.begin(), a.end(), b.begin(), b.end(), [](const columns::ColumnPtr &one, const columns::ColumnPtr &other) {
        return one->id() == other->id() && one->pattern() == other->pattern() && one->width == other->width &&
               one->alignment == other->alignment;
    });
}

}  // namespace

PanelColumns::PanelColumns(Host &host, Parts parts, bool forceFill)
    : m_host(host), m_parts(std::move(parts)), m_from(m_parts.from ? m_parts.from : this), m_fitter(forceFill) {}

PanelColumns::~PanelColumns() {
    m_heard.reset();
    if (m_scrollEnd) m_parts.guard("Group column width", [this] { endGroupGesture(false); });
}

void PanelColumns::load() { reload(); }

void PanelColumns::attach() {
    m_attached = true;
    m_host.showColumns();
    m_groupWidth = m_group.widthFor(readGroupColumnWidth(m_parts.settings));
    m_host.showGroupColumn(m_groupWidth);
    m_heard = m_parts.notices.observe(Notice::Kind::Columns, [this](const Notice &notice) { changed(notice); });
}

// Another panel or the Preferences changed a layout, the group column's width or the columns there are. Reading List's
// again means that the next save here can't put back a layout this panel never saw.
void PanelColumns::changed(const Notice &notice) {
    if (notice.from == m_from) return;
    m_parts.guard("Column change", [&] {
        showStoredGroupWidth();
        if (notice.about(Notice::Columns::List)) reload();
        if (m_rows && notice.about(Notice::Columns::Rows)) reloadRows(false);
    });
}

// The store only reports a repair: the owner of the live layout saves it, once. A reload that couldn't read the layout
// changes nothing. The panel keeps what it has and may save it: a save reads first and stops if that still fails. If it
// works by then, the save can overwrite the one edit this panel missed, against its whole layout going to the defaults.
void PanelColumns::reload() {
    columns::LayoutLoad load = m_parts.store.load(columns::Set::List, false);
    if (m_loaded && !load.replacesLiveLayout()) return;
    m_loaded = true;
    m_mayBeSaved = load.persistable();
    apply(std::move(load.columns), "column layout repair", load.needsPersist);
}

// The one way for a change of the set or its order. Widths alone go through columnResized, which runs at each move of the
// mouse and needs none of this.
void PanelColumns::apply(columns::Columns layout, const char *reason, bool saved) {
    m_layout = std::move(layout);
    m_shown = columns::shown(m_layout);
    m_fitter.setColumns(m_shown);
    m_host.columnsSet();
    if (m_attached) {
        m_host.showColumns();
        fit();
        // Even with no stretch column: the document's width has to follow.
        if (!m_host.drawsRows()) m_host.redrawList();
        m_host.redrawHeader();
    }
    m_host.columnsChanged();
    if (saved) save(reason);
}

void PanelColumns::save(const char *reason) {
    if (!m_mayBeSaved) {
        m_parts.store.say(std::string("Column layout not saved (") + reason +
                          "): the stored one couldn't be read or kept, and this is a fallback");
        return;
    }
    m_parts.store.save(m_layout, columns::Set::List, reason);
}

// After a user's edit. A repair isn't told, or two panels would answer each other without end where a write is refused.
void PanelColumns::tellOthers() {
    m_parts.notices.post({.kind = Notice::Kind::Columns, .columns = Notice::Columns::List, .from = m_from});
}

bool PanelColumns::fit() {
    if (!m_attached) return false;
    m_fittedWidth = m_host.visibleWidth();
    return m_fitter.fit(room(), m_host.scale());
}

void PanelColumns::refit() {
    const bool redraw = fit();
    if (!m_attached) return;
    if (redraw) {
        m_host.redrawList();
        m_host.redrawHeader();
    } else {
        // Left wider than a narrower panel, the document would get a scroller with that little to scroll.
        m_host.documentMayHaveMoved();
    }
}

void PanelColumns::refitIfWidthChanged() {
    if (m_attached && m_host.visibleWidth() != m_fittedWidth) refit();
}

void PanelColumns::loadRows(bool readOnly) {
    if (m_rows && (readOnly || !m_rowsRepairOwed)) return;
    reloadRows(readOnly);
}

// As reload(). No panel edits this set, so whether it may be saved isn't kept.
void PanelColumns::reloadRows(bool readOnly) {
    const columns::LayoutLoad load = m_parts.store.load(columns::Set::Rows, readOnly);
    if (m_rows && !load.replacesLiveLayout()) return;
    m_rowsRepairOwed = readOnly;
    if (load.needsPersist && load.persistable()) m_parts.store.save(load.columns, columns::Set::Rows, "Rows column layout repair");
    columns::Columns shown = columns::shown(load.columns);
    if (m_rows && drawnAlike(*m_rows, shown)) return;
    m_rows = std::move(shown);
    m_host.rowsColumnsSet();
}

// --- The header ---

void PanelColumns::columnResized(int column, double width) {
    // The locked column takes no drag. Were one to come, its width would be the copy's, which must not be stored.
    if (!has(column) || locked() == (std::size_t)column) return;
    m_shown[(std::size_t)column]->width = width;
    m_shown[(std::size_t)column]->stretch = false;  // or the next fit would take the width back
    // Nothing refits after a drag until the panel's width changes, so the copy takes up now what the stored widths leave. The
    // copy alone: a stretch fit here would put widths of this panel into the columns the drag's end saves.
    if (m_fitter.forceFill() && m_attached) m_fitter.refill(room(), m_host.scale());
    if (m_attached) m_host.redrawList();
}

void PanelColumns::columnResizeEnded() {
    save(kEdited);
    tellOthers();
}

void PanelColumns::columnMoved(int from, int before) {
    if (!has(from) || before < 0 || (std::size_t)before > m_shown.size()) return;
    // The indices are of what's shown: the layout may hold hidden columns between them.
    const columns::ColumnPtr next = has(before) ? m_shown[(std::size_t)before] : nullptr;
    apply(columns::moving(m_layout, m_shown[(std::size_t)from], next).value_or(m_layout), kEdited, true);
    tellOthers();
}

void PanelColumns::clicked(int column) {
    if (has(column)) m_host.sortBy(columns::ColumnPtr(m_shown[(std::size_t)column]), std::nullopt);
}

bool PanelColumns::shows(const columns::ColumnPtr &column) const {
    return column && std::find(m_shown.begin(), m_shown.end(), column) != m_shown.end();
}

std::vector<MenuItem> PanelColumns::menu(int column, std::vector<MenuItem> style) {
    ColumnMenuFacts facts;
    if (has(column)) {
        facts.column = m_shown[(std::size_t)column];
        facts.sort = m_host.sortItems(facts.column);
    }
    facts.shown = m_shown;
    facts.components = m_parts.store.components();
    facts.custom = m_parts.store.customColumns().columns;
    facts.style = std::move(style);
    ColumnMenu made = columnMenu(facts);
    m_menuColumn = facts.column;
    m_menuChoices = std::move(made.choices);
    return std::move(made.items);
}

void PanelColumns::menuChosen(int id) {
    switch (id) {
        case kSortAscendingId:
        case kSortDescendingId:
        case kUndoSortId: sortChosen(m_menuColumn, id); return;
        case kStretchColumnId: toggleStretch(); return;
        case kEditCustomColumnsId: m_host.editCustomColumns(); return;
        default: break;
    }
    const std::size_t choice = (std::size_t)(id - kColumnChoiceId);
    if (id < kColumnChoiceId || choice >= m_menuChoices.size()) return;
    std::optional<columns::Columns> layout = columns::toggling(m_layout, m_menuChoices[choice], m_menuChoices, columns::Set::List);
    if (!layout) return;
    apply(std::move(*layout), kEdited, true);
    tellOthers();
}

void PanelColumns::sortChosen(columns::ColumnPtr column, int id) {
    if (id == kUndoSortId) {
        m_host.undoSort();
    } else if (shows(column)) {
        m_host.sortBy(column, id == kSortDescendingId);
    }
}

// The set and the order stay, so the header keeps the list it has. Taken off, the column keeps the width the last fit gave
// it. A fit shares by the widths as they are, so where other stretch columns fill the panel already nothing moves either
// way: only room that no stretch column holds is taken at once.
void PanelColumns::toggleStretch() {
    if (!shows(m_menuColumn)) return;
    m_menuColumn->stretch = !m_menuColumn->stretch;
    fit();
    if (m_attached) {
        m_host.redrawList();
        m_host.redrawHeader();
    }
    save(kEdited);
    tellOthers();
}

// --- The group column ---

void PanelColumns::showGroupWidth(double width) {
    if (!m_attached || width == m_groupWidth) return;
    m_groupWidth = width;
    m_host.showGroupColumn(width);
    fit();
    m_host.redrawList();
    m_host.redrawHeader();
}

void PanelColumns::showStoredGroupWidth() {
    if (const std::optional<double> shown = m_group.storedMoved(readGroupColumnWidth(m_parts.settings))) showGroupWidth(*shown);
}

void PanelColumns::setGroupHidden(bool hidden, bool tellLater) {
    if (hidden && m_group.gestureActive()) endGroupGesture(tellLater);
    if (const std::optional<double> shown = m_group.setHidden(hidden, readGroupColumnWidth(m_parts.settings))) showGroupWidth(*shown);
}

bool PanelColumns::groupTick(double width) {
    const std::optional<double> shown = m_group.tick(width);
    if (!shown) return false;
    // A drag of the header has an end of its own.
    m_scrollEnd.reset();
    showGroupWidth(*shown);
    return true;
}

void PanelColumns::groupScrolled(double width) {
    if (!groupTick(width)) return;
    m_scrollEnd = m_parts.executor.after(kScrollEnd, [this] { endGroupGesture(false); }, WhileTracking::Wait);
}

// Once for each gesture: a save, and what the other panels do with the notice, are too much for every tick. Stored at once
// also where the notice comes later, so the others read it then.
void PanelColumns::endGroupGesture(bool tellLater) {
    // One after the quit, which stored what there was.
    if (m_parts.closing.isShuttingDown() || !m_group.end()) return;
    storeGroupWidth();
    if (!tellLater) {
        tellOthers();
        return;
    }
    m_parts.executor.postMain(m_life.guard([this] {
        if (!m_parts.closing.isShuttingDown()) tellOthers();
    }));
}

void PanelColumns::storeGroupWidth() {
    m_scrollEnd.reset();
    storeGroupColumnWidth(m_parts.settings, m_groupWidth);
}

void PanelColumns::storeGroupGestureForQuit() {
    if (m_group.endForQuit()) storeGroupWidth();
}

// --- A preview ---

void PanelColumns::holdWidths() {
    if (m_attached) m_fitter.hold(room());
}

bool PanelColumns::restoreWidths() {
    if (!m_attached || !m_fitter.restoreHeld(room())) return false;
    m_fittedWidth = m_host.visibleWidth();
    m_host.redrawList();
    m_host.redrawHeader();
    return true;
}

void PanelColumns::releaseHolds() {
    m_fitter.release();
    m_scrollHold.release();
}

void PanelColumns::holdScroll() {
    if (m_attached) m_scrollHold.hold(m_host.scrolledTo());
}

void PanelColumns::restoreScroll() {
    if (!m_attached || !m_scrollHold.held() || m_host.scrolledTo() == *m_scrollHold.held()) return;
    m_host.scrollTo(*m_scrollHold.held());
}

void PanelColumns::noteStepLanded() {
    if (!m_attached) return;
    m_fitter.noteHeldStep(room());
    m_scrollHold.landed(m_host.scrolledTo());
}

void PanelColumns::holdAgainIfMoved(bool inList) {
    if (!m_attached) return;
    m_fitter.holdAgainIfMoved(room());
    m_scrollHold.follow(m_host.scrolledTo(), inList);
}

JL_COMPONENT_END
