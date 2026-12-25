#include "simplaylist/StatusViews.h"
#include "common/UiMetrics.h"
#include "simplaylist/IconGlyphs.h"
JL_COMPONENT_BEGIN(simplaylist)
namespace status {
namespace {
constexpr double kBarHeight = 2;

double lineHeight(const TextMetrics& m) { return std::ceil(m.ascent + m.descent) + 1; }
std::string glyphOf(Icon icon) {
    const char* glyph = iconGlyph(static_cast<std::uint32_t>(icon));
    return glyph ? glyph : "";
}

// ---- The pill
constexpr double kPillPadding = 8, kPillGlyphGap = 4, kPillBarInset = 8, kPillBarBottom = 3, kPillMinBar = 48;
const Font kPillText{.role = FontRole::Small, .size = ui::kStatusBarFontSize, .weight = 400, .fixedDigits = true};
const Font kPillGlyph{.role = FontRole::Small, .size = ui::kStatusBarFontSize, .weight = 400};

// The top of a line whose capitals are centred in the height.
double topCentringCaps(const TextMetrics& m, double height) { return std::round((height + m.capHeight) / 2 - m.ascent); }

// ---- A row of the list
constexpr double kSideInset = 12, kGlyphSlot = 16, kGlyphGap = 6;
constexpr double kColumnGap = 8, kMaxColumnShare = 0.5;            // the right column: progress over time
constexpr double kTitleTop = 2, kDetailTop = 17, kBarBottom = 2;
const Font kTitle{.role = FontRole::Body, .size = 12, .weight = 400};
const Font kSmall{.role = FontRole::Small, .size = 11, .weight = 400};
const Font kProgress{.role = FontRole::Small, .size = 11, .weight = 400, .fixedDigits = true};

ListRow messageRow(std::string text, bool centred) {
    ListRow row;
    row.message = true;
    row.centred = centred;
    row.title = text;
    row.spoken = std::move(text);
    return row;
}
}

Tint glyphTint(State state) { return state == State::Succeeded ? Tint::Good : state == State::Failed ? Tint::Bad : Tint::SecondaryText; }
Tint barTint(State state) { return state == State::Succeeded ? Tint::Good : state == State::Failed ? Tint::Bad : Tint::Accent; }

BarPiece barPiece(const jl::Rect& track, double fraction, State state) {
    jl::Rect done = track;
    done.w = std::round(track.w * std::clamp(fraction, 0.0, 1.0));
    return {track, done, barTint(state)};
}

double pillWidth(const Line& line, TextMeasurer& measurer) {
    double content = 0;
    if (const std::string glyph = glyphOf(line.icon); !glyph.empty()) content += std::ceil(measurer.measure(glyph, kPillGlyph).width);
    if (!line.text.empty()) {
        if (content > 0) content += kPillGlyphGap;
        content += std::ceil(measurer.measure(line.text, kPillText).width);
    }
    if (barFraction(line.done, line.total)) content = std::max(content, kPillMinBar);
    return kPillPadding + content + kPillPadding;
}

PillPlan pillPlan(Size bounds, const Line& line, bool stale, TextMeasurer& measurer) {
    PillPlan plan;
    plan.radius = std::min(bounds.w, bounds.h) / 2;
    plan.border = jl::Rect{0, 0, bounds.w, bounds.h}.inset(0.5, 0.5);
    plan.borderRadius = plan.radius - 0.5;

    // With the bar, the text is centred above it.
    const auto fraction = barFraction(line.done, line.total);
    const double barTop = bounds.h - kPillBarBottom - kBarHeight, band = fraction ? barTop : bounds.h;
    double x = kPillPadding;
    const double right = bounds.w - kPillPadding;
    if (std::string glyph = glyphOf(line.icon); !glyph.empty()) {
        const TextMetrics m = measurer.measure(glyph, kPillGlyph);
        const double width = std::ceil(m.width);
        if (line.text.empty()) x = std::round((bounds.w - width) / 2);   // alone, in the middle
        plan.glyph = TextPiece{std::move(glyph), {x, topCentringCaps(m, band), width, m.height}, kPillGlyph, glyphTint(line.state)};
        x += width + kPillGlyphGap;
    }
    if (!line.text.empty() && right > x) {
        const TextMetrics m = measurer.measure(line.text, kPillText);
        plan.text = TextPiece{line.text, {x, topCentringCaps(m, band), right - x, lineHeight(m)}, kPillText, stale ? Tint::SecondaryText : Tint::Text};
    }
    if (fraction) plan.bar = barPiece({kPillBarInset, barTop, bounds.w - 2 * kPillBarInset, kBarHeight}, *fraction, line.state);
    return plan;
}

bool capsuleContains(const jl::Rect& box, Point at) {
    if (!box.contains(at)) return false;
    const double radius = std::min(box.w, box.h) / 2;
    const double left = box.x + radius, right = box.right() - radius;
    const double dx = at.x - (at.x < left ? left : at.x > right ? right : at.x);
    const double dy = at.y - std::clamp(at.y, box.y + radius, box.bottom() - radius);
    return dx * dx + dy * dy <= radius * radius;
}

std::string pillSpoken(const Line& line) { return line.text.empty() ? stateWord(line.state) : line.text + ", " + stateWord(line.state); }

bool PillModel::show(const Line& line, bool stale) {
    const bool changed = !hasContent_ || !(line == line_) || stale != stale_;
    line_ = line;
    stale_ = stale;
    showsLine_ = hasContent_ = true;
    return changed;
}
bool PillModel::opensList(double pressTime, bool secondary) {
    const double closing = std::exchange(closingPress_, 0);
    return !secondary && !(closing > 0 && pressTime == closing);
}

std::vector<ListRow> listRows(const std::vector<Item>& items, const std::function<std::string(std::int64_t)>& clock) {
    if (items.empty()) return {messageRow("No operations to show.", true)};
    std::vector<ListRow> rows;
    const ItemRows counts = itemRows(items.size());
    for (std::size_t i = 0; i < counts.items; ++i) {
        const Item& item = items[i];
        const ItemText text = itemText(item);
        ListRow row;
        row.state = item.state;
        row.glyph = glyphOf(text.glyph);
        row.title = item.title;
        row.detail = item.detail;
        row.progress = text.progress;
        row.time = timeLine(text, text.clockMs ? clock(*text.clockMs) : std::string());
        row.bar = barFraction(item.done, item.total);
        // Without a clock time the time is the state's word again: said once.
        for (const std::string& part : {row.title, row.detail, std::string(text.stateWord), row.progress, text.clockMs ? row.time : std::string()}) {
            if (part.empty()) continue;
            if (!row.spoken.empty()) row.spoken += ", ";
            row.spoken += part;
        }
        rows.push_back(std::move(row));
    }
    if (counts.more > 0) rows.push_back(messageRow(moreRowText(counts.more), false));
    return rows;
}

Size listSize(std::size_t rows) {
    return {kListWidth, std::min(static_cast<double>(std::max<std::size_t>(rows, 1)) * kListRowHeight + 2 * kListInset, kListMaxHeight)};
}

ListRowPlan listRowPlan(Size bounds, const ListRow& row, TextMeasurer& measurer) {
    ListRowPlan plan;
    constexpr double kTextX = kSideInset + kGlyphSlot + kGlyphGap;
    const TextMetrics smallText = measurer.measure(row.title, kSmall);
    if (row.message) {
        const double x = row.centred ? kSideInset : kTextX, height = lineHeight(smallText);
        plan.texts.push_back({row.title, {x, std::round((bounds.h - height) / 2), bounds.w - kSideInset - x, height}, kSmall, Tint::SecondaryText, row.centred ? Align::Centre : Align::Left});
        return plan;
    }
    if (!row.glyph.empty()) {
        const TextMetrics m = measurer.measure(row.glyph, kTitle);
        plan.glyph = TextPiece{row.glyph, {kSideInset + std::round((kGlyphSlot - m.width) / 2), std::round((bounds.h - m.height) / 2), m.width, m.height}, kTitle, glyphTint(row.state)};
    }

    // The right column, as wide as its wider line.
    const TextMetrics progress = measurer.measure(row.progress, kProgress), time = measurer.measure(row.time, kSmall);
    const double wanted = std::ceil(std::max(row.progress.empty() ? 0 : progress.width, row.time.empty() ? 0 : time.width));
    const double column = std::min(wanted, std::floor(bounds.w * kMaxColumnShare)), columnX = bounds.w - kSideInset - column;
    if (column > 0) {
        if (!row.progress.empty()) plan.texts.push_back({row.progress, {columnX, kTitleTop, column, lineHeight(progress)}, kProgress, Tint::SecondaryText, Align::Right});
        if (!row.time.empty()) plan.texts.push_back({row.time, {columnX, kDetailTop, column, lineHeight(time)}, kSmall, Tint::SecondaryText, Align::Right});
    }

    const double right = column > 0 ? columnX - kColumnGap : bounds.w - kSideInset;
    if (right > kTextX) {
        const double height = lineHeight(measurer.measure(row.title, kTitle));
        const double top = row.detail.empty() ? std::round((bounds.h - height) / 2) : kTitleTop;
        plan.texts.push_back({row.title, {kTextX, top, right - kTextX, height}, kTitle, Tint::Text});
        if (!row.detail.empty()) plan.texts.push_back({row.detail, {kTextX, kDetailTop, right - kTextX, lineHeight(smallText)}, kSmall, Tint::SecondaryText});
    }
    if (row.bar) plan.bar = barPiece({kSideInset, bounds.h - kBarBottom - kBarHeight, bounds.w - 2 * kSideInset, kBarHeight}, *row.bar, row.state);
    return plan;
}

}  // namespace status
JL_COMPONENT_END
