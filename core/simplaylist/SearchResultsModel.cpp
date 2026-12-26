//
//  SearchResultsModel.cpp
//  foo_simplaylist_mac
//

#include "SearchResultsModel.h"

#include "HostText.h"
#include "TagEditRules.h"
#include "common/Numbers.h"

#include <algorithm>
#include <cmath>

JL_COMPONENT_BEGIN(simplaylist)

namespace {

using SearchRowVerbs::Verb;
using SearchSession::ItemType;
using SearchSession::RowState;

constexpr double kSideInset = 12;
constexpr double kRowInset = 20;  // a row's text and Show all, under their section's title
constexpr double kGap = 8;
constexpr double kBadgePadding = 4;
constexpr double kBadgeHeight = 14;
constexpr double kBarHeight = 8;
constexpr double kShortBar = 32;  // where a duration will be
constexpr double kSelectionInset = 4;
constexpr double kStaleAlpha = 0.4;
constexpr double kSelectedSecondaryAlpha = 0.85;

const Font kRowFont{.role = FontRole::Body};
const Font kSectionFont{.role = FontRole::Small, .weight = 600};
const Font kSourceFont{.role = FontRole::Body, .size = 12, .weight = 700};
const Font kDurationFont{.role = FontRole::Small, .fixedDigits = true};
const Font kBadgeFont{.role = FontRole::Body, .size = 9, .weight = 700};

std::string shownText(const std::string &text) {
    // Sources hand C strings on: a text ends at its first zero.
    return readHostText(std::string_view(text.c_str())).value_or("");
}

// A row's, which is drawn on one line: a line break or tab in a tag or a source's text becomes a space.
std::string lineText(const std::string &text) { return TagEdit::withoutControls(shownText(text)); }

// Nothing for a box with no width: no text, not even an ellipsis.
void addText(SearchResultLine &line, std::vector<SearchResultRun> runs, const Font &font, const Rect &box) {
    if (box.w > 0) line.texts.push_back({std::move(runs), font, box});
}

Rect between(const Rect &line, double left, double right) {
    return {left, line.y, right - left, line.h};
}

std::string twoDigits(int64_t n) {
    return (n < 10 ? "0" : "") + std::to_string(n);
}

}  // namespace

SearchResultItem searchResultItem(const SearchSession::LayoutItem &layout, const std::optional<SearchSession::RowData> &row) {
    SearchResultItem item;
    item.type = layout.type;
    item.state = layout.state;
    item.source = static_cast<int64_t>(layout.source);
    item.section = SearchSession::sectionTitle(layout.section);
    item.usable = SearchSession::usable(layout);
    if (layout.type != ItemType::Row) {
        item.title = shownText(layout.text);
    } else if (row) {
        item.title = lineText(row->title);
        item.subtitle = lineText(row->subtitle);
        item.detail = lineText(row->detail);
        item.duration = row->duration;
        item.badge = lineText(row->badge);
        item.badgeNote = shownText(row->badgeNote);
    }
    return item;
}

void SearchResultsModel::setItems(std::vector<SearchResultItem> items) {
    m_items = std::move(items);
    m_dragFrom = kNone;
    if (!usable(m_selected)) m_selected = kNone;
}

bool SearchResultsModel::usable(int64_t index) const {
    return index >= 0 && index < static_cast<int64_t>(m_items.size()) && m_items[static_cast<size_t>(index)].usable;
}

bool SearchResultsModel::select(int64_t index, bool byUser) {
    const int64_t selected = usable(index) ? index : kNone;
    const bool moved = selected != m_selected;
    m_selected = selected;
    if (moved) m_events.selectionChanged();
    if (selected == kNone) return false;
    m_events.selectionShown(selected, moved);
    if (byUser) m_events.selected(selected);
    return true;
}

bool SearchResultsModel::selectFirstUsable() {
    for (size_t i = 0; i < m_items.size(); i++) {
        if (m_items[i].usable) return select(static_cast<int64_t>(i), true);
    }
    return false;
}

bool SearchResultsModel::selectFirstUsableOf(int64_t source) {
    for (size_t i = 0; i < m_items.size(); i++) {
        if (m_items[i].usable && m_items[i].source == source) return select(static_cast<int64_t>(i), true);
    }
    return selectFirstUsable();
}

void SearchResultsModel::activate(int64_t index) {
    select(index, true);
    perform(Verb::Return, index);
}

void SearchResultsModel::perform(Verb verb, int64_t index) {
    if (usable(index)) m_events.verb(verb, index);
}

// Up from the first goes to the field, Down past the last stays.
void SearchResultsModel::moveSelection(int direction) {
    if (m_selected == kNone) {
        if (direction < 0) {
            m_events.toField();
        } else {
            selectFirstUsable();
        }
        return;
    }
    const auto count = static_cast<int64_t>(m_items.size());
    int64_t next = m_selected + direction;
    while (next >= 0 && next < count && !usable(next)) next += direction;
    if (next >= 0 && next < count) {
        select(next, true);
    } else if (direction < 0) {
        m_events.toField();
    }
}

// The first usable item of the source before or after the selected one's that has one; stays at the ends (S46).
void SearchResultsModel::moveToSource(int direction) {
    if (m_selected == kNone) return;
    const auto sourceOf = [&](int64_t index) { return m_items[static_cast<size_t>(index)].source; };
    const int64_t from = sourceOf(m_selected);
    int64_t found = kNone;
    for (int64_t i = m_selected + direction; i >= 0 && i < static_cast<int64_t>(m_items.size()); i += direction) {
        if (sourceOf(i) == from || !usable(i)) continue;
        if (found != kNone && sourceOf(found) != sourceOf(i)) break;
        found = i;
        if (direction > 0) break;  // going back, on to that source's first
    }
    if (found != kNone) select(found, true);
}

bool SearchResultsModel::key(const KeyInput &key) {
    if (key.modifiers & (ModPrimary | ModMacControl)) return false;
    const bool alt = (key.modifiers & ModAlt) != 0;
    switch (key.key) {
        case Key::Up: moveSelection(-1); return true;
        case Key::Down: moveSelection(1); return true;
        case Key::Left:
        case Key::Right:
            if (key.modifiers & (ModShift | ModAlt)) return false;
            moveToSource(key.key == Key::Right ? 1 : -1);
            return true;
        case Key::Escape: m_events.toField(); return true;
        case Key::Return: perform(alt ? Verb::Show : Verb::Return, m_selected); return true;
        case Key::Character:
            if (alt || (key.text != "q" && key.text != "Q")) return false;
            perform(Verb::Queue, m_selected);
            return true;
        default: return false;
    }
}

void SearchResultsModel::press(const PointerInput &pointer) {
    m_dragFrom = kNone;
    const int64_t index = itemAt(pointer.at);
    if (index == kNone) return;
    const SearchResultItem &item = m_items[static_cast<size_t>(index)];
    if (item.type == ItemType::SourceHeader) {
        m_events.markSource(item.source);
        return;
    }
    if (!item.usable) return;
    m_events.takeFocus();
    select(index, true);
    if (pointer.clicks >= 2) {
        perform(Verb::Return, index);
        return;
    }
    m_dragFrom = index;
    m_pressedAt = pointer.at;
}

void SearchResultsModel::drag(const PointerInput &pointer) {
    if (m_dragFrom == kNone) return;
    if (std::hypot(pointer.at.x - m_pressedAt.x, pointer.at.y - m_pressedAt.y) < kDragDistance) return;
    const int64_t index = m_dragFrom;
    m_dragFrom = kNone;
    m_events.drag(index);
}

double SearchResultsModel::contentHeight() const {
    return m_items.empty() ? 0 : kPadding + static_cast<double>(m_items.size()) * kLineHeight + kPadding;
}

Rect SearchResultsModel::frameOf(int64_t index) const {
    if (index < 0 || index >= static_cast<int64_t>(m_items.size())) return {};
    return {0, kPadding + static_cast<double>(index) * kLineHeight, m_width, kLineHeight};
}

int64_t SearchResultsModel::itemAt(Point point) const {
    if (!(point.x >= 0 && point.x < m_width && point.y >= kPadding)) return kNone;
    const int64_t index = num::toInt64(std::floor((point.y - kPadding) / kLineHeight));
    return index < static_cast<int64_t>(m_items.size()) ? index : kNone;
}

double SearchResultsModel::textTop(const Rect &box, double textHeight) {
    return box.y + std::floor((box.h - std::ceil(textHeight)) / 2);
}

// The duration at the right end, the badge left of it.
SearchResultsModel::RightParts SearchResultsModel::rightParts(const SearchResultItem &item, const Rect &line,
                                                              TextMeasurer &measurer) const {
    RightParts out;
    double right = line.w - kSideInset;
    if (const std::string duration = durationText(item.duration); !duration.empty()) {
        const double width = std::ceil(measurer.measure(duration, kDurationFont).width);
        out.duration = {right - width, line.y, width, line.h};
        right -= width + kGap;
    }
    if (!item.badge.empty()) {
        const double width = std::ceil(measurer.measure(item.badge, kBadgeFont).width) + 2 * kBadgePadding;
        out.badge = {right - width, line.y + std::floor((line.h - kBadgeHeight) / 2), width, kBadgeHeight};
    }
    return out;
}

void SearchResultsModel::planRow(const SearchResultItem &item, const Rect &line, bool selectedText, SearchResultLine &out,
                                 TextMeasurer &measurer) const {
    const double alpha = item.state == RowState::Stale ? kStaleAlpha : 1;
    const auto primary = selectedText ? SearchResultColour::SelectedText : SearchResultColour::Text;
    const auto secondary = selectedText ? SearchResultColour::SelectedText : SearchResultColour::SecondaryText;
    const double secondaryAlpha = alpha * (selectedText ? kSelectedSecondaryAlpha : 1);

    const RightParts parts = rightParts(item, line, measurer);
    double right = line.w - kSideInset;
    if (parts.duration) {
        // A point more, so that rounding never cuts it.
        addText(out, {{durationText(item.duration), secondary, secondaryAlpha}}, kDurationFont,
                between(line, parts.duration->x, parts.duration->right() + 1));
        right = parts.duration->x - kGap;
    }
    if (parts.badge) {
        out.badge = parts.badge->inset(0.5, 0.5);
        out.badgeLook = {"", secondary, secondaryAlpha};
        addText(out, {{item.badge, secondary, secondaryAlpha}}, kBadgeFont,
                {parts.badge->x + kBadgePadding, parts.badge->y, parts.badge->w - kBadgePadding, parts.badge->h});
        right = parts.badge->x - kGap;
    }
    std::string more = item.subtitle;
    if (!item.detail.empty()) more += (more.empty() ? "" : " \u00B7 ") + item.detail;
    std::vector<SearchResultRun> runs;
    if (!item.title.empty()) runs.push_back({item.title, primary, alpha});
    if (!more.empty()) runs.push_back({"   " + more, secondary, secondaryAlpha});
    if (!runs.empty()) addText(out, std::move(runs), kRowFont, between(line, kRowInset, right));
}

void SearchResultsModel::planBars(const Rect &line, bool showAll, SearchResultLine &out) const {
    const double y = line.y + std::floor((line.h - kBarHeight) / 2);
    const double title = std::max(0.0, std::min(showAll ? 90.0 : 200.0, (line.w - kRowInset - kSideInset) * 0.45));
    out.bars.push_back({kRowInset, y, title, kBarHeight});
    if (showAll || line.w < kRowInset + title + 2 * kGap + kShortBar + kSideInset) return;
    out.bars.push_back({line.w - kSideInset - kShortBar, y, kShortBar, kBarHeight});
}

std::vector<SearchResultLine> SearchResultsModel::plan(const Rect &dirty, bool focused, TextMeasurer &measurer) const {
    std::vector<SearchResultLine> out;
    for (int64_t i = 0; i < static_cast<int64_t>(m_items.size()); i++) {
        const Rect line = frameOf(i);
        if (!intersects(line, dirty)) continue;
        const SearchResultItem &item = m_items[static_cast<size_t>(i)];
        SearchResultLine shown;
        shown.index = i;
        if (i == m_selected) shown.selection = line.inset(kSelectionInset, 1);
        const bool selectedText = i == m_selected && focused;
        const auto whole = [&](double left, const Font &font, SearchResultColour colour) {
            if (!item.title.empty()) addText(shown, {{item.title, colour, {}}}, font, between(line, left, line.w - kSideInset));
        };
        const bool filled = item.state == RowState::Filled, waiting = item.state == RowState::Placeholder;
        switch (item.type) {
            case ItemType::SourceHeader: whole(kSideInset, kSourceFont, SearchResultColour::Text); break;
            case ItemType::SectionTitle: whole(kSideInset, kSectionFont, SearchResultColour::SecondaryText); break;
            case ItemType::Row:
                if (filled || item.state == RowState::Stale) planRow(item, line, selectedText, shown, measurer);
                if (waiting) planBars(line, false, shown);
                break;
            case ItemType::ShowAll:
                if (filled) whole(kRowInset, kRowFont, selectedText ? SearchResultColour::SelectedText : SearchResultColour::Link);
                if (waiting) planBars(line, true, shown);
                break;
        }
        out.push_back(std::move(shown));
    }
    return out;
}

std::vector<SearchResultToolTip> SearchResultsModel::toolTips(TextMeasurer &measurer) const {
    std::vector<SearchResultToolTip> out;
    for (size_t i = 0; i < m_items.size(); i++) {
        const SearchResultItem &item = m_items[i];
        if (item.type != ItemType::Row || item.badge.empty() || item.badgeNote.empty()) continue;
        const auto index = static_cast<int64_t>(i);
        if (const auto badge = rightParts(item, frameOf(index), measurer).badge) out.push_back({index, *badge, item.badgeNote});
    }
    return out;
}

std::vector<SearchResultHeard> SearchResultsModel::heard() const {
    std::vector<SearchResultHeard> out;
    for (size_t i = 0; i < m_items.size(); i++) {
        const auto index = static_cast<int64_t>(i);
        if (m_items[i].usable) out.push_back({index, labelOf(m_items[i]), frameOf(index)});
    }
    return out;
}

std::string SearchResultsModel::durationText(double seconds) {
    if (!(seconds > 0)) return "";
    const int64_t total = num::toInt64(std::round(seconds));
    const int64_t hours = total / 3600, minutes = total % 3600 / 60, rest = total % 60;
    if (hours > 0) return std::to_string(hours) + ":" + twoDigits(minutes) + ":" + twoDigits(rest);
    return std::to_string(minutes) + ":" + twoDigits(rest);
}

std::string SearchResultsModel::labelOf(const SearchResultItem &item) {
    if (!item.usable) return "";
    if (item.type == ItemType::ShowAll) return item.title;
    std::string out;
    for (const std::string *part : {&item.title, &item.subtitle, &item.section}) {
        if (part->empty()) continue;
        if (!out.empty()) out += ", ";
        out += *part;
    }
    return out;
}

JL_COMPONENT_END
