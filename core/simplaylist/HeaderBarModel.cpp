#include "simplaylist/HeaderBarModel.h"
#include <algorithm>
#include <cmath>
#include <utility>
JL_COMPONENT_BEGIN(simplaylist)
void HeaderBarModel::setState(HeaderState state) {
    if (state == state_) return;                                   // vertical scrolling comes here too
    const bool same = std::ranges::equal(state.columns, state_.columns, [](const HeaderColumn& a, const HeaderColumn& b) { return a.id == b.id && a.name == b.name; });
    state_ = std::move(state);
    if (same) events_.redraw();
    else columnsReplaced();
}
void HeaderBarModel::columnsReplaced() {
    const bool resized = resizing_ >= 0, hovered = hovered_ >= 0;
    if (resized) resizing_ = kNoColumn;
    dragging_ = target_ = hovered_ = kNoColumn;
    if (resized) show(Cursor::Arrow);
    if (hovered) events_.toolTip({});
    events_.redraw();
}
void HeaderBarModel::setMetrics(HeaderMetrics metrics) {
    metrics_ = std::move(metrics);
    events_.redraw();
}

double HeaderBarModel::left(int column) const {
    double x = state_.groupWidth + state_.gutter - state_.scroll;
    for (int i = 0; i < std::min(column, count()); ++i) x += state_.columns[static_cast<std::size_t>(i)].width;
    return x;
}
Rect HeaderBarModel::rectOf(int column) const {
    if (column < 0 || column >= count()) return {};
    return {left(column), 0, state_.columns[static_cast<std::size_t>(column)].width, metrics_.height};
}
int HeaderBarModel::columnAt(double x) const {
    for (int i = 0; i < count(); ++i) {
        const Rect r = rectOf(i);
        if (x >= r.x && x < r.right()) return i;
    }
    return kNoColumn;
}
int HeaderBarModel::handleAt(double x) const {
    const auto at = [&](double edge) { const double from = edge - metrics_.handle / 2; return x >= from && x <= from + metrics_.handle; };
    if (state_.groupWidth > 0 && at(state_.groupWidth - state_.scroll)) return kGroupColumn;
    for (int i = 0; i < count(); ++i) {
        if ((i != state_.locked || i + 1 < count()) && at(rectOf(i).right())) return i;
    }
    return kNoColumn;
}

void HeaderBarModel::show(Cursor c) {
    if (cursor_ == c) return;
    cursor_ = c;
    events_.cursor(c);
}
void HeaderBarModel::track(Point at) { travel_ = std::max(travel_, std::hypot(at.x - pressed_.x, at.y - pressed_.y)); }

void HeaderBarModel::press(const PointerInput& p) {
    if (p.secondary) { events_.menuWanted(columnAt(p.at.x), p.at); return; }
    resizing_ = dragging_ = target_ = kNoColumn;
    const int handle = handleAt(p.at.x);
    if (handle != kNoColumn) {
        fromLeft_ = handle >= 0 && handle == state_.locked;
        resizing_ = fromLeft_ ? handle + 1 : handle;
        resizeX_ = p.at.x;
        resizeWidth_ = handle == kGroupColumn ? state_.groupWidth : rectOf(resizing_).w;
        show(Cursor::ResizeColumn);
        return;
    }
    const int column = columnAt(p.at.x);
    if (column < 0) return;
    dragging_ = column;
    dragX_ = left(column) + state_.scroll;
    pressed_ = p.at;
    travel_ = 0;
}
void HeaderBarModel::drag(const PointerInput& p) {
    if (resizing_ != kNoColumn) {
        const double by = p.at.x - resizeX_;
        if (resizing_ == kGroupColumn) events_.groupResized(std::clamp(resizeWidth_ + by, kMinGroup, kMaxGroup));
        else events_.columnResized(resizing_, std::max(kMinColumn, resizeWidth_ + (fromLeft_ ? -by : by)));
        events_.redraw();
    } else if (dragging_ != kNoColumn) {
        track(p.at);
        dragX_ = p.at.x + state_.scroll;
        target_ = columnAt(p.at.x);
        if (target_ < 0) target_ = p.at.x > left(count() - 1) ? count() : 0;
        events_.redraw();
    }
}
// A gesture is over before the host hears of it: it may set other columns at once.
void HeaderBarModel::endResize(Cursor c) {
    const int column = std::exchange(resizing_, kNoColumn);
    show(c);
    if (column == kGroupColumn) events_.groupResizeEnded(state_.groupWidth);
    else events_.columnResizeEnded(column);
}
void HeaderBarModel::cancel() {
    if (resizing_ != kNoColumn) {
        endResize(Cursor::Arrow);
    } else if (dragging_ != kNoColumn) {
        dragging_ = target_ = kNoColumn;
        events_.redraw();
    }
}
void HeaderBarModel::release(const PointerInput& p) {
    if (resizing_ != kNoColumn) {
        endResize(handleAt(p.at.x) != kNoColumn ? Cursor::ResizeColumn : Cursor::Arrow);
    } else if (dragging_ != kNoColumn) {
        track(p.at);
        const int column = std::exchange(dragging_, kNoColumn), target = std::exchange(target_, kNoColumn);
        const bool click = columnAt(p.at.x) == column && p.clicks == 1 && travel_ < kClickSlop;   // the second release of a double click has 2
        events_.redraw();
        if (target >= 0 && target != column && target != column + 1) events_.columnMoved(column, target);
        else if (click) events_.clicked(column);
    }
}
void HeaderBarModel::hover(std::optional<Point> at) {
    if (resizing_ == kNoColumn) show(at && handleAt(at->x) != kNoColumn ? Cursor::ResizeColumn : Cursor::Arrow);
    if (!at) cursor_.reset();
    const int column = at ? columnAt(at->x) : kNoColumn;
    if (column == hovered_) return;
    hovered_ = column;
    events_.toolTip(column >= 0 ? state_.columns[static_cast<std::size_t>(column)].name : std::string());
    events_.redraw();
}
void HeaderBarModel::cursorWanted(Point at) {
    if (resizing_ != kNoColumn) return;
    cursor_.reset();
    show(handleAt(at.x) != kNoColumn ? Cursor::ResizeColumn : Cursor::Arrow);
}

HeaderCell HeaderBarModel::cell(int column, double x, bool highlighted, TextMeasurer& text) const {
    const HeaderColumn& c = state_.columns[static_cast<std::size_t>(column)];
    HeaderCell out;
    out.column = column;
    out.box = {x, 0, c.width, metrics_.height};
    out.highlighted = highlighted;
    Rect room = out.box;
    room.x += metrics_.textInset;
    room.w -= 2 * metrics_.textInset;
    if (!state_.sortId.empty() && c.sortKey() == state_.sortId) {
        room.w -= metrics_.chevronTitleCut;
        const Size s = metrics_.chevron;
        if (s.w > 0 && s.h > 0) out.chevron = Rect{out.box.right() - metrics_.chevronInset - s.w, std::floor((metrics_.height - s.h) / 2), s.w, s.h};
        out.chevronDown = state_.sortDescending;
    }
    if (room.w <= 0) return out;
    out.title = c.name;
    TextMetrics size = text.measure(c.name, metrics_.font);
    if (size.width > room.w && !c.shortHeading.empty()) {
        const TextMetrics shorter = text.measure(c.shortHeading, metrics_.font);
        if (shorter.width < size.width) { out.title = c.shortHeading; size = shorter; }
    }
    const double spare = std::max(0.0, room.w - std::ceil(size.width));
    if (c.align == Align::Right) room.x += spare;
    if (c.align == Align::Centre) room.x += std::floor(spare / 2);
    out.titleBox = {room.x, (metrics_.height - size.height) / 2, room.w - spare, size.height};
    return out;
}
HeaderPlan HeaderBarModel::plan(Size bounds, double scale, const Rect& dirty, TextMeasurer& text) const {
    constexpr double kDividerInset = 5;
    const double height = metrics_.height, line = hairline(std::max(scale, 1.0));
    const auto divider = [&](double edge) { return Rect{edge - line, kDividerInset, line, height - 2 * kDividerInset}; };
    HeaderPlan out;
    out.background = {0, 0, bounds.w, bounds.h};
    if (state_.groupWidth > 0) out.groupDivider = divider(state_.groupWidth - state_.scroll);
    const double from = std::max(0.0, dirty.x), to = std::min(bounds.w, dirty.right());
    for (int i = 0; i < count(); ++i) {
        const Rect r = rectOf(i);
        if (!(r.right() > from && r.x < to)) continue;
        if (i != dragging_) out.cells.push_back(cell(i, r.x, i == hovered_, text));
        if (out.dividers.empty()) out.firstDivider = i;
        out.dividers.push_back(divider(r.right()));
    }
    if (dragging_ >= 0) {
        if (target_ >= 0) out.dropMark = Rect{left(target_) - 1, 0, 3, height};
        out.dragged = cell(dragging_, dragX_ - state_.scroll, true, text);
        out.draggedBorder = out.dragged->box.inset(0.5, 0.5);
    }
    out.bottomLine = {0, height - line, bounds.w, line};
    return out;
}
JL_COMPONENT_END
