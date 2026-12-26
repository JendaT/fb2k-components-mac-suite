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
constexpr double kStickyButton = 18;
constexpr double kStickyTag = 26;        // a note folded away over its track
constexpr double kStickyOverRight = 52;  // from the panel's right edge, where the durations usually are
constexpr double kFoldedMargin = 2;      // the row's, around a paper folded away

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

double marginOf(const NoteLook &look) { return look.collapsed ? kFoldedMargin : kStickyMargin; }

double paperHeight(const NoteLook &look, double stickyLine) { return look.lines * stickyLineHeight(stickyLine) + 2 * kStickyPadding; }

}  // namespace

std::span<const NoteStyle> noteStyles() { return kStyles; }

std::string noteToolTip(const ShownNote &note) {
    return note.lost ? note.words + "\n\nThe track this note was next to is no longer here" : note.words;
}

Font stickyNoteFont(int64_t displaySize) { return textFont(ui::rowFontSize(sizeVariant(displaySize)), 500); }

double noteHeight(const ShownNote &note, DisplayStyle in, double rowHeight, int64_t displaySize, double stickyLine) {
    if (note.isSticky() && !note.look.collapsed) return paperHeight(note.look, stickyLine) + 2 * kStickyMargin;
    return in == kDisplayStyleRows ? rowsHeaderHeight(displaySize) : rowHeight;
}

double stickyLineHeight(double stickyLine) { return std::ceil(stickyLine); }

Rect stickyPaperInRow(const Rect &row, double left, const NoteLook &look) {
    const double margin = marginOf(look), width = std::min((double)look.width, row.right() - kStickyMargin - left);
    if (width <= 2 * kStickyButton) return {};
    return {left, row.y + margin, width, row.h - 2 * margin};
}

Rect stickyPaperOver(const Rect &track, double left, double right, double bottom, const NoteLook &look, double stickyLine, int place) {
    right -= kStickyOverRight + place * (kStickyTag + 4);
    if (look.collapsed) {
        const double height = std::min(track.h - 4, 20.0);
        if (right - kStickyTag < left) return {};
        return {right - kStickyTag, track.y + std::floor((track.h - height) / 2), kStickyTag, height};
    }
    const double width = std::min((double)look.width, right - left);
    if (width <= 2 * kStickyButton) return {};
    const double height = paperHeight(look, stickyLine);
    return {right - width, std::max(0.0, std::min(track.y + 2, bottom - height - 3)), width, height};
}

Rect stickyCorner(const Rect &paper, bool over) {
    return {over ? paper.x : paper.right() - kStickyCorner, paper.bottom() - kStickyCorner, kStickyCorner, kStickyCorner};
}

Rect stickyButton(const Rect &paper) { return {paper.right() - kStickyButton, paper.y, kStickyButton, kStickyButton}; }

NotePart stickyPartAt(const Rect &paper, const NoteLook &look, bool over, Point at) {
    if (paper.empty() || !paper.contains(at)) return NotePart::Beside;
    if (look.collapsed || stickyButton(paper).contains(at)) return NotePart::Button;
    return stickyCorner(paper, over).contains(at) ? NotePart::Corner : NotePart::Body;
}

std::optional<PaintNote> stickyPaint(const ShownNote &note, const Rect &paper, bool over, int64_t displaySize, double stickyLine) {
    if (paper.empty()) return {};
    const NoteLook &look = note.look;
    const double left = paper.x, right = paper.right(), top = paper.y, bottom = paper.bottom();
    const double fold = look.collapsed ? 0 : kStickyCorner, foldLeft = over ? fold : 0, foldRight = over ? 0 : fold;
    PaintNote out;
    out.font = stickyNoteFont(displaySize);
    StickyPaper &sticky = out.sticky.emplace();
    if (!over) {
        const double margin = marginOf(look);
        sticky.clip = Rect{left, top - margin, paper.w + kStickyMargin, paper.h + 2 * margin};
    }
    sticky.shadow = {0, -1, look.collapsed ? 1.0 : 3.0, {{0, 0, 0, 0.35}}};
    sticky.sheet = {Point{left, top}, Point{right, top}, Point{right, bottom - foldRight}, Point{right - foldRight, bottom},
                    Point{left + foldLeft, bottom}, Point{left, bottom - foldLeft}};
    if (over && look.collapsed) {
        const double middle = std::floor(paper.centre().y);
        for (int i = 0; i < 3; i++) sticky.writing.push_back({left + 6, middle - 4 + i * 4, i == 2 ? 8.0 : 14.0, 1});
        return out;
    }
    if (!look.collapsed) {
        const double outer = over ? left : right, inner = over ? left + fold : right - fold;
        sticky.fold = {Point{outer, bottom - fold}, Point{inner, bottom - fold}, Point{inner, bottom}};
    }

    const Point button = stickyButton(paper).centre();
    const double x = std::floor(button.x) + 0.5, y = std::floor(look.collapsed ? paper.centre().y : button.y) + 0.5;
    sticky.sign.push_back({Point{x - 3.5, y}, Point{x + 3.5, y}});
    if (look.collapsed) sticky.sign.push_back({Point{x, y - 3.5}, Point{x, y + 3.5}});

    out.mark = note.lost ? kLostMark : "";
    out.words = look.collapsed ? onOneLine(note.words) : note.words;
    const double textLeft = left + (over ? kStickyCorner : kStickyPadding);
    const double height = (look.collapsed ? 1 : look.lines) * stickyLineHeight(stickyLine);
    const double textTop = look.collapsed ? top + std::floor((paper.h - height) / 2) : top + kStickyPadding;
    sticky.lines = {textLeft, textTop, right - kStickyButton - textLeft, height};
    return out;
}

std::optional<PaintNote> notePaint(const ShownNote &note, const Rect &row, double left, int64_t displaySize, double stickyLine) {
    if (note.isSticky()) return stickyPaint(note, stickyPaperInRow(row, left, note.look), false, displaySize, stickyLine);
    if (row.right() - 4 <= left) return {};
    PaintNote out;
    out.mark = note.lost ? kLostMark : "";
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
