//
//  FileInfoText.cpp
//  foo_simplaylist_mac
//

#include "FileInfoText.h"

#include "HostText.h"
#include "common/Text.h"

#include <algorithm>
#include <cmath>

JL_COMPONENT_BEGIN(simplaylist)
namespace fileinfo {

namespace {

constexpr const char *kLineSeparator = "\u2028";
constexpr double kNameMin = 48;
constexpr double kNameMax = 160;
constexpr double kNameGap = 12;
constexpr double kButtonGap = 4;

// Tags may hold bytes that aren't text: such a value shows as nothing.
std::string readable(std::string_view bytes) {
    return readHostText(bytes).value_or("");
}

// Leaves a control character alone that a combining mark follows, as the two are one character to the Mac's text search.
std::string replaced(std::string_view text, std::string_view from, std::string_view to) {
    std::string out;
    size_t start = 0;
    for (size_t at; (at = text.find(from, start)) != std::string_view::npos; start = at + from.size()) {
        const size_t after = at + from.size();
        const unsigned char next = after < text.size() ? static_cast<unsigned char>(text[after]) : 0;
        const size_t nextLength = next < 0x80 ? 1 : next < 0xE0 ? 2 : next < 0xF0 ? 3 : 4;
        const bool match = nextLength == 1 || text::find(text.substr(at, from.size() + nextLength), from, 0).has_value();
        out.append(text, start, at - start);
        out += match ? to : from;
    }
    return out.append(text, start);
}

// A value on the screen: its line breaks keep it in the row's paragraph, and a tab can't jump past the tab stop.
std::string inOneParagraph(const std::string &value) {
    std::string text = replaced(value, "\r\n", kLineSeparator);
    text = replaced(text, "\n", kLineSeparator);
    text = replaced(text, "\r", kLineSeparator);
    return replaced(text, "\t", " ");
}

double nameColumn(const FileInfoView &view, const Font &font, TextMeasurer &measurer) {
    double widest = kNameMin;
    for (const Section &section : view.sections) {
        for (const Row &row : section.rows) widest = std::max(widest, std::ceil(measurer.measure(readable(row.name), font).width));
    }
    return std::min(widest, kNameMax) + kNameGap;
}

class Writer {
public:
    void add(RunKind kind, std::string_view text, const ParagraphLook &paragraph) {
        if (text.empty()) return;
        const size_t length = text::utf16Length(text);
        if (!m_out.runs.empty() && m_out.runs.back().kind == kind && m_out.runs.back().paragraph == paragraph) {
            m_out.runs.back().range.length += length;
        } else {
            m_out.runs.push_back({kind, {m_length, length}, paragraph});
        }
        m_out.text += text;
        m_length += length;
    }
    void cut(size_t from, std::string whole) { m_out.cuts.push_back({{from, m_length - from}, std::move(whole)}); }
    size_t length() const { return m_length; }

    FileInfoText finish() {
        if (m_out.text.ends_with('\n')) {
            m_out.text.pop_back();
            if (--m_out.runs.back().range.length == 0) m_out.runs.pop_back();
        }
        return std::move(m_out);
    }

private:
    FileInfoText m_out;
    size_t m_length = 0;  // of the text, in UTF-16 units
};

}  // namespace

ui::SizeVariant sizeVariantOf(int64_t stored) {
    return static_cast<ui::SizeVariant>(std::clamp<int64_t>(stored, 0, 2));
}

Font fontOf(RunKind kind, ui::SizeVariant size) {
    if (kind == RunKind::Title) return {.role = FontRole::Body, .size = ui::headerFontSize(size), .weight = 600};
    return {.role = FontRole::Body, .size = ui::rowFontSize(size), .italic = kind == RunKind::Notice};
}

Role colourOf(RunKind kind) {
    return kind == RunKind::Title || kind == RunKind::Value ? Role::Text : Role::SecondaryText;
}

Font captionFont(ui::SizeVariant size) {
    return {.role = FontRole::Body, .size = ui::headerFontSize(size)};
}

Font emptyTextFont() {
    return {.role = FontRole::Body, .size = 13};
}

FileInfoText fileInfoText(const FileInfoView &view, ui::SizeVariant size, TextMeasurer &measurer) {
    const ParagraphLook row{.after = 3, .indent = nameColumn(view, fontOf(RunKind::Name, size), measurer)};
    Writer out;
    if (!view.notice.empty()) out.add(RunKind::Notice, readable(view.notice) + "\n", {.after = 6});
    for (const Section &section : view.sections) {
        out.add(RunKind::Title, readable(section.title) + "\n", {.before = out.length() > 0 ? 10.0 : 0.0, .after = 4});
        for (const Row &each : section.rows) {
            out.add(RunKind::Name, readable(each.name) + "\t", row);
            for (size_t i = 0; i < each.values.size(); i++) {
                if (i > 0) out.add(RunKind::Value, kLineSeparator, row);
                const ShownValue shown = shownValue(each.values[i]);
                const size_t from = out.length();
                out.add(RunKind::Value, inOneParagraph(readable(shown.text)), row);
                if (shown.more == 0) continue;
                out.add(RunKind::More, " " + moreText(shown.more), row);
                out.cut(from, readable(each.values[i]));
            }
            out.add(RunKind::Value, "\n", row);
        }
    }
    return out.finish();
}

std::string FileInfoText::copied(std::span<const TextRange> selected) const {
    const size_t length = runs.empty() ? 0 : runs.back().range.end();
    std::string out;
    bool first = true;
    for (const TextRange &range : selected) {
        const size_t end = range.length < length ? std::min(length, range.at + range.length) : length;
        size_t at = range.at;
        if (at >= end) continue;
        if (!first) out += "\n";
        first = false;
        const auto plain = [&](size_t from, size_t to) {
            const size_t begin = text::byteOffsetOfUtf16(text, from);
            const std::string_view part = std::string_view(text).substr(begin, text::byteOffsetOfUtf16(text, to) - begin);
            out += replaced(part, kLineSeparator, "\n");
        };
        for (const CutValue &cut : cuts) {
            if (cut.range.end() <= at || cut.range.at >= end) continue;
            if (cut.range.at > at) plain(at, cut.range.at);
            out += cut.whole;
            at = std::min(end, cut.range.end());
        }
        if (at < end) plain(at, end);
    }
    return out;
}

PartsShown partsShown(const FileInfoView &view, bool wantsTopRow) {
    if (!view.emptyText.empty()) return {.emptyText = true};
    return {.topRow = wantsTopRow, .text = true, .copyAll = !view.sections.empty(), .showFile = !view.finderPath.empty()};
}

double emptyTextWidth(double width) {
    return std::max(0.0, width - 2 * kSidePad);
}

PartPlaces placeParts(Size panel, ui::SizeVariant size, bool topRow, double captionHeight, double emptyTextHeight) {
    PartPlaces out;
    const double bar = topRow ? ui::headerHeight(size) : 0;
    out.topRow = {0, 0, panel.w, bar};
    double right = panel.w - kSidePad + 3;  // the symbols are narrower than their buttons
    for (Rect *button : {&out.copyAll, &out.showFile}) {
        *button = {right - kButtonSide, (bar - kButtonSide) / 2, kButtonSide, kButtonSide};
        right -= kButtonSide + kButtonGap;
    }
    const double caption = std::ceil(captionHeight);
    out.caption = {kSidePad, (bar - caption) / 2, std::max(0.0, right - kSidePad), caption};
    out.separator = {0, bar, panel.w, topRow ? 1.0 : 0.0};
    const double top = topRow ? bar + 1 : 0;
    out.text = {0, top, panel.w, std::max(0.0, panel.h - top)};
    out.emptyText = {kSidePad, std::max(0.0, (panel.h - emptyTextHeight) / 2), emptyTextWidth(panel.w), std::ceil(emptyTextHeight)};
    return out;
}

std::vector<MenuItem> contextMenu(bool textSelected, bool canShowFile, std::string_view showFileTitle) {
    const auto item = [](Action action, std::string_view title, bool enabled = true) {
        return MenuItem{.id = static_cast<int>(action), .title = std::string(title), .enabled = enabled};
    };
    return {item(Action::Copy, "Copy", textSelected), item(Action::CopyAll, kCopyAllTitle), item(Action::CopyPath, "Copy Path"),
            MenuItem{.kind = MenuItem::Kind::Separator}, item(Action::ShowFile, showFileTitle, canShowFile)};
}

}  // namespace fileinfo
JL_COMPONENT_END
