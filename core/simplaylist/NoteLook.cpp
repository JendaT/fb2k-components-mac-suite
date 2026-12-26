//
//  NoteLook.cpp
//  foo_simplaylist_mac
//

#include "simplaylist/NoteLook.h"

#include <algorithm>
#include <cmath>

JL_COMPONENT_BEGIN(simplaylist)

namespace {

constexpr NoteStyle kStyles[] = {
    {"plain", "Plain"},         {"sticky", "Sticky Note"},  {"heading", "Heading"},
    {"highlight", "Highlight"}, {"important", "Important"}, {"quiet", "Quiet"},
};

constexpr const char *kLostMark = "\u26A0\uFE0E ", *kPlainMark = "\u270E\uFE0E ";

constexpr double kStickyMargin = 5;   // the row's, around the paper: its shadow stays in the row
constexpr double kStickyPadding = 8;  // the paper's, around the words
constexpr double kStickyCorner = 14;
constexpr double kStickyMaxWidth = 250;

// Each line break is a space.
std::string onOneLine(std::string_view words) {
    std::string out;
    out.reserve(words.size());
    for (size_t i = 0; i < words.size(); i++) {
        const std::string_view rest = words.substr(i);
        if (rest[0] >= '\n' && rest[0] <= '\r') {
            out += ' ';
        } else if (rest.starts_with("\xC2\x85")) {
            out += ' ';
            i += 1;
        } else if (rest.starts_with("\xE2\x80\xA8") || rest.starts_with("\xE2\x80\xA9")) {
            out += ' ';
            i += 2;
        } else {
            out += rest[0];
        }
    }
    return out;
}

// A narrow panel narrows the paper.
std::optional<StickyPaper> stickyPaper(const Rect &row, double left) {
    const double width = std::min(kStickyMaxWidth, row.right() - kStickyMargin - left);
    if (width <= 2 * kStickyPadding + kStickyCorner) return {};
    const Rect paper{left, row.y + kStickyMargin, width, row.h - 2 * kStickyMargin};
    const double right = paper.right(), bottom = paper.bottom();
    StickyPaper out;
    out.clip = {left, row.y, row.right() - left, row.h};
    out.sheet = {Point{left, paper.y}, Point{right, paper.y}, Point{right, bottom - kStickyCorner}, Point{right - kStickyCorner, bottom},
                 Point{left, bottom}};
    out.fold = {Point{right, bottom - kStickyCorner}, Point{right - kStickyCorner, bottom - kStickyCorner}, Point{right - kStickyCorner, bottom}};
    out.lines = {left + kStickyPadding, paper.y + kStickyPadding, width - kStickyPadding - kStickyCorner, paper.h - 2 * kStickyPadding};
    return out;
}

}  // namespace

std::span<const NoteStyle> noteStyles() { return kStyles; }

std::string noteToolTip(const ShownNote &note) {
    return note.lost ? note.words + "\n\nThe track this note was next to is no longer here" : note.words;
}

Font stickyNoteFont(int64_t displaySize) { return textFont(ui::rowFontSize(sizeVariant(displaySize)), 500); }

double noteHeight(std::string_view style, DisplayStyle in, double rowHeight, int64_t displaySize, double stickyLine) {
    if (style == "sticky") return 3 * std::ceil(stickyLine) + 2 * (kStickyPadding + kStickyMargin);
    return in == kDisplayStyleRows ? rowsHeaderHeight(displaySize) : rowHeight;
}

std::optional<PaintNote> notePaint(const ShownNote &note, const Rect &row, double left, int64_t displaySize) {
    if (row.right() - 4 <= left) return {};
    PaintNote out;
    out.mark = note.lost ? kLostMark : "";
    if (note.style == "sticky") {
        out.sticky = stickyPaper(row, left);
        if (!out.sticky) return {};
        out.words = note.words;
        out.font = stickyNoteFont(displaySize);
        return out;
    }
    const bool highlight = note.style == "highlight", important = note.style == "important", quiet = note.style == "quiet";
    out.rule = note.style == "heading";
    const Rect band{left, row.y + 2, row.right() - 4 - left, row.h - 4};
    if (highlight) {
        out.fills.push_back({.box = band, .radius = 5, .mark = MarkFill{MarkColour::Playing, 0.22, false}, .ink = {}});
        left += 8;
    } else if (important) {
        out.fills.push_back({.box = band, .mark = {}, .ink = {Role::Red, 0.10, 0}});
        out.fills.push_back({.box = {left, band.y, 3, band.h}, .mark = {}, .ink = {Role::Red, {}, 0}});
        left += 10;
    }
    if (!note.lost && !out.rule && !highlight && !important && !quiet) out.mark = kPlainMark;
    out.words = onOneLine(note.words);
    out.font = textFont(ui::rowFontSize(sizeVariant(displaySize)), out.rule || important ? 600 : 400);
    out.markInk = {Role::SecondaryText, {}, 0};
    out.ink = quiet ? out.markInk : Ink{};
    out.row = row;
    out.left = left;
    return out;
}

JL_COMPONENT_END
