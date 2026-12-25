//
//  PanelColumns.h
//
//  One panel's columns: the stored layout and what is shown of it, fitted to the panel's width; the header's gestures and
//  menu; the group column's width; and a Display Style preview's hold of all that. It decides when a layout is saved and the
//  other panels are told. Rows' own set too, from its first use on: loaded and shown here, changed only in the Preferences.
//
//  Main thread. No SDK. Tested by tests/PanelColumnsTests.cpp, and by the component's Tests/SimPlaylistColumnsControllerTests.mm
//  with the real header and list.
//

#pragma once

#include "ColumnMenu.h"
#include "ColumnStore.h"
#include "ColumnWidths.h"
#include "GroupColumnShown.h"
#include "Notices.h"
#include "QuitGate.h"
#include "StylePreview.h"
#include "common/Executor.h"
#include "common/Settings.h"

#include <optional>
#include <string>
#include <vector>

JL_COMPONENT_BEGIN(simplaylist)

class PanelColumns {
public:
    // The panel around the columns.
    struct Host {
        virtual ~Host() = default;
        // From load() on.
        virtual void columnsSet() = 0;      // shown() and layout() are new, before anything draws them
        virtual void columnsChanged() = 0;  // and now drawn: a row's texts kept by the column's place are stale
        virtual void rowsColumnsSet() = 0;  // rows() is new
        virtual std::vector<HeaderSortItem> sortItems(const columns::ColumnPtr &column) = 0;
        // descending: none for a click, which takes the next direction.
        virtual void sortBy(const columns::ColumnPtr &column, std::optional<bool> descending) = 0;
        virtual void undoSort() = 0;
        virtual void editCustomColumns() = 0;  // opens their Preferences page
        // Only once attached.
        virtual void showColumns() = 0;  // drawn() and locked() are new
        virtual void showGroupColumn(double width) = 0;
        virtual bool drawsRows() = 0;       // Rows is as wide as the panel and draws none of List's columns
        virtual double visibleWidth() = 0;  // of the list, less a scroller that takes room
        virtual double gutterWidth() = 0;   // of the decorations, right of the group column
        virtual double scale() = 0;         // device pixels in a point
        virtual double scrolledTo() = 0;    // sideways
        virtual void scrollTo(double x) = 0;  // as far as the document goes
        virtual void redrawList() = 0;      // its document's width follows the columns
        virtual void redrawHeader() = 0;
        virtual void documentMayHaveMoved() = 0;  // the widths moved too little for a redraw
    };
    struct Parts {
        columns::Store &store;
        SettingsStore &settings;
        Notices &notices;
        Executor &executor;
        const QuitGate &closing;
        columns::Guard guard;
        const void *from = nullptr;  // whom its notices come from, nullptr for this object
    };

    // forceFill: a copy of one column takes the room that's left (ColumnWidths.h), as in JL Shell. Fixed for good.
    PanelColumns(Host &host, Parts parts, bool forceFill);
    // A panel that closes with a scroll's end still waiting stores what the scroll left.
    ~PanelColumns();
    PanelColumns(const PanelColumns &) = delete;
    PanelColumns &operator=(const PanelColumns &) = delete;

    // Reads List's layout. Once, before anything else.
    void load();
    // The header and the list are there: they get the columns and the group column's width, and the other panels' changes
    // are heard from here on. The panel calls refit() when its size is known.
    void attach();
    void stopListening() { m_heard.reset(); }

    // The stored layout, hidden columns included, and what the panel shows of it. The same objects, so a width set through
    // one is the one that's saved.
    const columns::Columns &layout() const { return m_layout; }
    const columns::Columns &shown() const { return m_shown; }
    // What the header and the list draw, by shown()'s indices, and the column whose width follows the panel's.
    const columns::Columns &drawn() const { return m_fitter.display(); }
    std::optional<std::size_t> locked() const { return m_fitter.fillIndex(); }
    // Rows' set, nothing before its first use.
    const std::optional<columns::Columns> &rows() const { return m_rows; }

    void refit();
    // The same, only if the visible width isn't the one of the last fit. A scroller that comes or goes changes it with no
    // change to the panel's size, and a change of height alone is no reason to refit.
    void refitIfWidthChanged();

    // For a panel whose style is becoming Rows, before it draws them. The first call reads the stored set and saves the
    // repair it may need; readOnly, for a preview, which writes nothing, leaves that to the next call without it. Any other
    // call does nothing.
    void loadRows(bool readOnly);

    // The header's gestures (HeaderBarModel.h), by drawn()'s indices. One for a column that isn't there is nothing.
    void columnResized(int column, double width);
    void columnResizeEnded();
    void columnMoved(int from, int before);  // before the count for the end
    void clicked(int column);
    void groupResized(double width) { groupTick(width); }
    void groupResizeEnded() { endGroupGesture(false); }

    // The header's menu over a column, -1 beside them. Its items count until the next one is made, whatever the columns
    // do meanwhile: an item for a column that isn't shown any more does nothing.
    std::vector<MenuItem> menu(int column, std::vector<MenuItem> style);
    void menuChosen(int id);
    // A sort item (ColumnMenu.h) for this column.
    void sortChosen(columns::ColumnPtr column, int id);

    // A tick of Ctrl+scroll over the list, which has no end of its own: the end is when the ticks have stopped for a while.
    void groupScrolled(double width);
    // What's stored may have moved. A gesture under way here stays: its end stores what it shows.
    void showStoredGroupWidth();
    // Rows and Grid have no group column: it shows as 0, which is never stored, and takes no gesture. One under way ends
    // first. tellLater: its notice comes a turn later, for a hide from inside the opening of a playlist.
    void setGroupHidden(bool hidden, bool tellLater = false);
    // At quit: a gesture that hasn't ended is stored, and nobody is told.
    void storeGroupGestureForQuit();

    // A Display Style preview. Its steps from and to List change the room the columns have, and a fit back doesn't always
    // undo a fit (Fitter::hold). restoreWidths, back at the room they were held at, says whether a width moved: the list's
    // width followed, which can bring or take a scroller. A change of the columns lets the hold go.
    void holdWidths();
    bool restoreWidths();
    void releaseHolds();
    // List's sideways scroll, which a step to Rows or Grid takes to 0.
    void holdScroll();
    void restoreScroll();
    // The welcome sheet's session leaves the panel in use between its steps: what moved since the last one is held anew.
    void noteStepLanded();
    void holdAgainIfMoved(bool inList);

private:
    bool has(int column) const { return column >= 0 && (std::size_t)column < m_shown.size(); }
    bool shows(const columns::ColumnPtr &column) const;
    void apply(columns::Columns layout, const char *reason, bool save);
    void reload();
    void reloadRows(bool readOnly);
    void save(const char *reason);
    void tellOthers();
    void changed(const Notice &notice);
    double room() { return m_host.visibleWidth() - m_groupWidth - m_host.gutterWidth(); }
    bool fit();
    bool groupTick(double width);
    void showGroupWidth(double width);
    void endGroupGesture(bool tellLater);
    void storeGroupWidth();
    void toggleStretch();

    Host &m_host;
    const Parts m_parts;
    const void *const m_from;
    bool m_loaded = false, m_attached = false;
    columns::Columns m_layout, m_shown;
    std::optional<columns::Columns> m_rows;
    bool m_rowsRepairOwed = false;  // they come from a load that only read
    // False after a failed read, whose defaults mustn't replace the real layout. The next load that can read it says otherwise.
    bool m_mayBeSaved = false;
    columns::Fitter m_fitter;
    double m_fittedWidth = 0;
    GroupColumnShown m_group;
    double m_groupWidth = 0;  // as shown
    PreviewOriginHold m_scrollHold;
    columns::ColumnPtr m_menuColumn;
    columns::Columns m_menuChoices;
    TimerToken m_scrollEnd;
    Notices::Token m_heard;
    LifeToken m_life;
};

JL_COMPONENT_END
