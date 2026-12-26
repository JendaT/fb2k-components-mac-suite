//
//  SearchResultsModel.h
//  foo_simplaylist_mac
//
//  The search element's result lines as a list window shows them (unified-search design 3.2, U3-1 P3): SearchSession's
//  layout with each row's texts, one line an item, every line the same height, so a line's place is its index.
//  - Selection: usable items only (SearchSession::usable). New items keep the selected index while the item there is still
//    usable.
//  - Keys: Up and Down over the usable items, Up on the first one and Esc to the field; Left and Right to the source before
//    and after; Return (Shift too, D9), Option+Return and Q are verbs. key() is false for one that isn't the list's.
//  - Mouse: a press on a usable item selects it and takes the focus, a double-click is Return, a press on a source's header
//    marks that source, any other does nothing (D21). A press that moves kDragDistance drags its row, once; new items
//    meanwhile end that, as another row may be at its place.
//  - plan(): what to paint. A text is centred in its line's height and cut at the right of its box with an ellipsis.
//
//  Points, y down from the first line's padding. Main thread only. Tested by tests/SearchResultsModelTests.cpp.
//

#pragma once

#include "SearchRowVerbs.h"
#include "SearchSession.h"
#include "common/Drawing.h"
#include "common/Input.h"

#include <cstdint>
#include <optional>
#include <string>
#include <vector>

JL_COMPONENT_BEGIN(simplaylist)

struct SearchResultItem {
    SearchSession::ItemType type = SearchSession::ItemType::Row;
    SearchSession::RowState state = SearchSession::RowState::Filled;  // a row's, and Show all's
    int64_t source = 0;
    std::string section;    // a title's or row's, "Tracks"
    std::string title;      // a row's; a header's source name; a title's; Show all's text
    std::string subtitle;   // the artist
    std::string detail;     // album, year or "12 tracks"
    double duration = 0;    // seconds; 0 unknown
    std::string badge;      // "" none
    std::string badgeNote;  // the badge's tooltip; "" none
    bool usable = false;
};

// A line of the session's layout; row: the session's rowAt() for a row. A text that isn't UTF-8 is empty.
SearchResultItem searchResultItem(const SearchSession::LayoutItem &layout, const std::optional<SearchSession::RowData> &row);

struct SearchResultsEvents {
    virtual ~SearchResultsEvents() = default;
    virtual void selectionChanged() = 0;                        // to an item or none
    virtual void selectionShown(int64_t index, bool moved) = 0;  // an item is selected, perhaps again: scroll to it. moved: from elsewhere
    virtual void selected(int64_t index) = 0;                   // by the user: its source is marked
    virtual void verb(SearchRowVerbs::Verb verb, int64_t index) = 0;
    virtual void markSource(int64_t source) = 0;
    virtual void toField() = 0;
    virtual void takeFocus() = 0;
    virtual void drag(int64_t index) = 0;
};

enum class SearchResultColour { Text, SecondaryText, SelectedText, Link, Bar };  // Bar: fainter than any text

struct SearchResultRun {
    std::string text;
    SearchResultColour colour = SearchResultColour::Text;
    std::optional<double> alpha;  // in place of the colour's own, not a factor of it
};

struct SearchResultText {
    std::vector<SearchResultRun> runs;  // one after the other, cut as one text
    Font font;
    Rect box;  // the text is centred in its height (textTop)
};

struct SearchResultLine {
    int64_t index = 0;
    std::optional<Rect> selection;        // the highlight, another colour without the focus; rounded by kSelectionRadius, painted first
    std::optional<Rect> badge;            // an outline one point wide along this rectangle, rounded by kBadgeRadius
    SearchResultRun badgeLook;            // the outline's colour, without a text
    std::vector<SearchResultText> texts;  // the duration, the badge's, the row's
    std::vector<Rect> bars;               // a placeholder's, rounded by kBadgeRadius
    SearchResultRun barsLook{.colour = SearchResultColour::Bar};  // the bars' colour, without a text
};

struct SearchResultToolTip {
    int64_t index = 0;
    Rect at;
    std::string text;
};

struct SearchResultHeard {  // a line for a screen reader; the others aren't there for it
    int64_t index = 0;
    std::string label;
    Rect at;
};

class SearchResultsModel {
public:
    static constexpr double kLineHeight = 22;
    static constexpr double kPadding = 4;  // above the first line and below the last
    static constexpr double kDragDistance = 4;
    static constexpr double kSelectionRadius = 4;
    static constexpr double kBadgeRadius = 3;
    static constexpr const char *kListLabel = "Search results";
    static constexpr int64_t kNone = -1;

    explicit SearchResultsModel(SearchResultsEvents &events) : m_events(events) {}

    void setItems(std::vector<SearchResultItem> items);  // tells nothing
    const std::vector<SearchResultItem> &items() const { return m_items; }
    void setWidth(double width) { m_width = width; }

    int64_t selected() const { return m_selected; }
    // An index that isn't a usable item's clears the selection. byUser: selected() is told. Whether an item is selected.
    bool select(int64_t index, bool byUser);
    bool selectFirstUsable();
    bool selectFirstUsableOf(int64_t source);  // the first of all when it has none (S46)
    // A screen reader's press on a line: selected, then Return.
    void activate(int64_t index);

    bool key(const KeyInput &key);
    void press(const PointerInput &pointer);  // of the main button
    void drag(const PointerInput &pointer);
    void release() { m_dragFrom = kNone; }

    bool usable(int64_t index) const;
    double contentHeight() const;  // 0 with no items
    Rect frameOf(int64_t index) const;
    int64_t itemAt(Point point) const;

    // The lines that dirty touches. focused: the list has the focus in the active window.
    std::vector<SearchResultLine> plan(const Rect &dirty, bool focused, TextMeasurer &measurer) const;
    std::vector<SearchResultToolTip> toolTips(TextMeasurer &measurer) const;
    std::vector<SearchResultHeard> heard() const;

    // Where a text of this height starts in its box.
    static double textTop(const Rect &box, double textHeight);
    // "3:07", "1:02:03"; "" for 0 or less. Rounded, not cut off as jl::clockLength.
    static std::string durationText(double seconds);
    // "title, subtitle, section"; Show all's text; "" for an item that isn't usable.
    static std::string labelOf(const SearchResultItem &item);

private:
    struct RightParts {
        std::optional<Rect> duration, badge;
    };
    RightParts rightParts(const SearchResultItem &item, const Rect &line, TextMeasurer &measurer) const;
    void planRow(const SearchResultItem &item, const Rect &line, bool selectedText, SearchResultLine &out, TextMeasurer &measurer) const;
    void planBars(const Rect &line, bool showAll, SearchResultLine &out) const;
    void moveSelection(int direction);
    void moveToSource(int direction);
    void perform(SearchRowVerbs::Verb verb, int64_t index);

    SearchResultsEvents &m_events;
    std::vector<SearchResultItem> m_items;
    double m_width = 0;
    int64_t m_selected = kNone;
    int64_t m_dragFrom = kNone;  // the usable item a press landed on, until it moves far enough
    Point m_pressedAt;
};

JL_COMPONENT_END
