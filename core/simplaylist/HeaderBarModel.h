#pragma once
#include "common/Drawing.h"
#include "common/Input.h"
JL_COMPONENT_BEGIN(simplaylist)
struct HeaderColumn {
    std::string id, name, shortHeading; double width = 0; Align align = Align::Left;
    std::string sortKey() const { return id.empty() ? "name:" + name : id; }   // a column without an id can carry the sort mark too
    bool operator==(const HeaderColumn&) const = default;
};
struct HeaderState {                                               // everything the host sets
    std::vector<HeaderColumn> columns;
    double groupWidth = 80, gutter = 0, scroll = 0;                // gutter: between the group column and the first one
    int locked = -1;                                               // the column that fills the panel: its width isn't the stored one, so it can't be dragged
    std::string sortId; bool sortDescending = false;               // a sortKey(), empty for none
    bool operator==(const HeaderState&) const = default;
};
struct HeaderMetrics { double height = 0, handle = 6, textInset = 4, chevronInset = 4, chevronTitleCut = 12; Size chevron{}; Font font{FontRole::Header}; };   // chevron: the symbol's own size, empty if there is none
struct HeaderCell {
    int column = -1; Rect box; bool highlighted = false;
    std::string title; Rect titleBox;                              // no title if there is no room. One that doesn't fit is truncated by the view
    std::optional<Rect> chevron; bool chevronDown = false;
};
struct HeaderPlan {                                                // painted in this order
    Rect background; std::optional<Rect> groupDivider;
    std::vector<HeaderCell> cells;                                 // without the dragged one
    int firstDivider = 0; std::vector<Rect> dividers;              // of the columns from firstDivider on, the dragged one too: each right after its cell
    std::optional<Rect> dropMark;
    std::optional<HeaderCell> dragged; double draggedAlpha = 0.9; Rect draggedBorder;   // alpha: of its background only. The border is a line 1 wide along this rectangle
    Rect bottomLine;
};
struct HeaderEvents {
    virtual ~HeaderEvents() = default;
    // The bar only asks: the host stores the width and gives it back with setState.
    virtual void groupResized(double width) = 0; virtual void groupResizeEnded(double width) = 0;
    virtual void columnResized(int column, double width) = 0; virtual void columnResizeEnded(int column) = 0;
    virtual void columnMoved(int from, int before) = 0;
    virtual void clicked(int column) = 0; virtual void menuWanted(int column, Point at) = 0;   // column -1: beside them
    virtual void redraw() = 0; virtual void cursor(Cursor c) = 0; virtual void toolTip(std::string text) = 0;   // empty: none
};
class HeaderBarModel {
public:
    static constexpr int kNoColumn = -1, kGroupColumn = -2;
    static constexpr double kClickSlop = 4, kMinColumn = 40, kMinGroup = 40, kMaxGroup = 300;
    HeaderBarModel(HeaderMetrics metrics, HeaderEvents& events) : metrics_(std::move(metrics)), events_(events) {}
    // Other columns, or the same in another order, end a column resize and a drag, not a group resize. New widths alone
    // end nothing: they are what a resize brings. Every event may call this.
    void setState(HeaderState state);
    void setMetrics(HeaderMetrics metrics);
    const HeaderState& state() const { return state_; }
    void columnsReplaced();                                        // for a host that ends the gesture even if the new columns look the same
    int columnAt(double x) const;                                  // half-open
    int handleAt(double x) const;                                  // closed interval; kGroupColumn first
    Rect rectOf(int column) const;
    void press(const PointerInput& p); void drag(const PointerInput& p); void release(const PointerInput& p);
    // The press ends without a release, as when the window loses the pointer's capture. A resize ends where it is, and
    // the host hears of its end: it has the widths already and stores them now. A column stays where it was.
    void cancel();
    void hover(std::optional<Point> at);                           // nothing: the pointer left
    void cursorWanted(Point at);                                   // the system asks anew: answers even if it's the same cursor
    HeaderPlan plan(Size bounds, double scale, const Rect& dirty, TextMeasurer& text) const;
private:
    int count() const { return static_cast<int>(state_.columns.size()); }
    double left(int column) const;                                 // count() gives the end of the last one
    void show(Cursor c);
    void endResize(Cursor c);
    void track(Point at);
    HeaderCell cell(int column, double x, bool highlighted, TextMeasurer& text) const;

    HeaderState state_; HeaderMetrics metrics_; HeaderEvents& events_;
    int resizing_ = kNoColumn; bool fromLeft_ = false; double resizeX_ = 0, resizeWidth_ = 0;   // fromLeft_: by the locked column's handle, which is the next one's left edge
    int dragging_ = kNoColumn, target_ = kNoColumn; double dragX_ = 0;   // dragX_ is scrolled with the content
    Point pressed_; double travel_ = 0;                            // the farthest the pointer has been from the press
    int hovered_ = kNoColumn;
    std::optional<Cursor> cursor_;                                 // as set here; nothing while the pointer is elsewhere
};
JL_COMPONENT_END
