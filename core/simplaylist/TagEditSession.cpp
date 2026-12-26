//
//  TagEditSession.cpp
//  foo_simplaylist_mac
//

#include "simplaylist/TagEditSession.h"

#include "simplaylist/BrowserLinks.h"
#include "simplaylist/ListPaintRules.h"
#include "simplaylist/TagEditRules.h"

#include <algorithm>
#include <utility>
#include <vector>

JL_COMPONENT_BEGIN(simplaylist)

namespace {
constexpr double kHitWidth = 24;
constexpr double kFieldMargin = 3;   // beside the text: the border, 1, and the padding of the field's editor
constexpr double kFieldPadding = 2;  // over and under it
}

std::optional<TagEditSession::Column> TagEditSession::columnOf(const TextHost &host, const TextPlace &place) {
    if (!place) return {};
    // The two lines of Rows aren't columns.
    if (place.place == BrowserLinks::kTitleLinePlace) return Column{"builtin.title", "%title%"};
    if (place.place == BrowserLinks::kArtistLinePlace) return Column{"builtin.artist", "[%artist%]"};
    const columns::Columns shown = host.shownColumns();
    if (place.place < 0 || place.place >= (int)shown.size()) return {};
    const columns::Column &column = *shown[(size_t)place.place];
    return Column{column.id(), column.pattern()};
}

TextPlace TagEditSession::placeAt(const TextHost &host, Point at) {
    const Size size = host.documentSize();
    if (host.style() == kDisplayStyleGrid || !Rect{0, 0, size.w, size.h}.contains(at)) return {};
    const int64_t row = host.rowAt(at);
    const int64_t index = row < 0 ? -1 : host.rows().playlistIndexForRow(row);
    if (index < 0) return {};
    const bool inRows = host.style() == kDisplayStyleRows;
    std::vector<int> places;
    if (const int64_t column = host.columnAt(at, index); column >= 0) places = {(int)column};
    else if (inRows) places = {BrowserLinks::kTitleLinePlace, BrowserLinks::kArtistLinePlace};
    for (const int number : places) {
        const TextPlace place{index, number};
        const std::optional<Column> column = columnOf(host, place);
        if (!column || !TagEdit::columnField(column->id, column->pattern)) continue;
        const TextCellPlace text = host.textAt(place);
        double width = std::max(text.text.w, kHitWidth);
        if (text.text.empty()) {
            if (!inRows || number < 0 || text.cell.empty()) continue;
            width = text.cell.w;
        }
        if (textBox(width, text.cell, text.align).contains(at)) return place;
    }
    return {};
}

void TagEditSession::press(const TextHost &host, Point at, unsigned modifiers, bool focuses) {
    pressed = placeAt(host, at);
    pressModifiers = modifiers;
    const IndexSet &selected = host.selection().selected();
    wasOnlySelected = !focuses && pressed && selected.count() == 1 && selected.contains(pressed.index);
}

void TagEditSession::dropPressed() {
    pressed = {};
    wasOnlySelected = false;
}

void TagEditSession::waitBegins(const TextHost &host, const TextPlace &text) {
    asked = text;
    track = host.trackAt(text.index);
}

void TagEditSession::dropAsked() {
    asked = {};
    track = nullptr;
    preparing = false;
    serial++;
}

std::optional<Rect> TagEditSession::frame(const TextHost &host, const Rect &now) {
    const int64_t row = host.rows().rowForPlaylistIndex(place.index);
    if (row < 0) return {};
    const Rect rowBox = host.rowBox(row), cell = host.textAt(place).cell;
    if (cell.empty()) return Rect{now.x, rowBox.y + offsetInRow, now.w, now.h};
    Rect frame = cell.inset(-kFieldMargin, -kFieldPadding);
    const double top = std::max(frame.y, rowBox.y), bottom = std::min(frame.bottom(), rowBox.bottom());
    frame.y = top;
    frame.h = bottom - top;
    offsetInRow = top - rowBox.y;
    return frame;
}

bool sameTexts(const columns::Columns &a, const columns::Columns &b) {
    return std::ranges::equal(a, b, [](const columns::ColumnPtr &x, const columns::ColumnPtr &y) {
        return x->id() == y->id() && x->pattern() == y->pattern();
    });
}

JL_COMPONENT_END
