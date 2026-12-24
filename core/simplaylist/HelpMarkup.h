//
//  HelpMarkup.h
//  foo_simplaylist_mac
//
//  The tiny markup of the Preferences pages' (?) texts (P11-1, D353), parsed into lines and runs, which
//  UI/SimPlaylistPrefsCards.mm turns into the popover's attributed text. Line by line:
//    "# Heading"    a short bold heading;
//    "- item"       a bullet, shown as "•", a tab and the item, with a hanging indent;
//    "1. step"      a numbered step, shown as "1.", a tab and the step, with a hanging indent;
//    an empty line  a gap before the next line (no empty line is shown);
//    anything else  a paragraph.
//  Inside a line:
//    `code`              set in a monospaced font on a subtle tint, its contents as they are;
//    [text](https://...) a link (http or https only, no space in the address);
//    \ before ASCII punctuation shows that character as it is (\` \[ \\); so does a marker that doesn't close, a lone
//    backtick or a [ with no (address) after it.
//  escape() makes a text show exactly as it is, for one filled in at run time (the profile folder's paths in Try JL
//  Shell's (?)). plainText() is the text the popover holds: what VoiceOver reads and a copy gives.
//
//  Pure C++: no SDK, no Foundation. Tested by tests/HelpMarkupTests.cpp.
//

#pragma once

#include "common/Base.h"

#include <cstddef>
#include <string>
#include <string_view>
#include <utility>
#include <vector>

JL_COMPONENT_BEGIN(simplaylist)
namespace help_markup {

enum class LineKind { Paragraph, Heading, Bullet, Numbered };
enum class RunKind { Text, Code, Link };

struct Run {
    RunKind kind = RunKind::Text;
    std::string text;
    std::string url;  // a link's address; empty otherwise
};

struct Line {
    LineKind kind = LineKind::Paragraph;
    std::string marker;      // a bullet's "•", a numbered step's "1."; empty otherwise
    bool gapBefore = false;  // an empty line before it in the source; never on the first line
    std::vector<Run> runs;
};

// U+2022, a typographic bullet (not an emoji).
inline constexpr const char *kBullet = "\xE2\x80\xA2";

namespace detail {

inline bool isAsciiPunctuation(char c) {
    return (c >= '!' && c <= '/') || (c >= ':' && c <= '@') || (c >= '[' && c <= '`') || (c >= '{' && c <= '~');
}

inline void appendText(std::vector<Run> &runs, std::string_view text) {
    if (text.empty()) return;
    if (!runs.empty() && runs.back().kind == RunKind::Text) {
        runs.back().text += text;
    } else {
        runs.push_back({RunKind::Text, std::string(text), {}});
    }
}

inline bool isLinkAddress(std::string_view url) {
    const bool https = url.substr(0, 8) == "https://" && url.size() > 8;
    const bool http = url.substr(0, 7) == "http://" && url.size() > 7;
    return (https || http) && url.find_first_of(" \t") == std::string_view::npos;
}

// "12. " at a line's start: the marker's length ("12." is 3), or 0.
inline std::size_t numberedMarker(std::string_view line) {
    std::size_t digits = 0;
    while (digits < line.size() && line[digits] >= '0' && line[digits] <= '9') digits++;
    if (digits == 0 || digits + 1 >= line.size() || line[digits] != '.' || line[digits + 1] != ' ') return 0;
    return digits + 1;
}

inline std::vector<Run> parseRuns(std::string_view s) {
    std::vector<Run> runs;
    std::size_t i = 0;
    while (i < s.size()) {
        const char c = s[i];
        if (c == '\\' && i + 1 < s.size() && isAsciiPunctuation(s[i + 1])) {
            appendText(runs, s.substr(i + 1, 1));
            i += 2;
            continue;
        }
        if (c == '`') {
            const std::size_t close = s.find('`', i + 1);
            if (close != std::string_view::npos && close > i + 1) {
                runs.push_back({RunKind::Code, std::string(s.substr(i + 1, close - i - 1)), {}});
                i = close + 1;
                continue;
            }
        }
        if (c == '[') {
            const std::size_t middle = s.find("](", i + 1);
            const std::size_t close = middle == std::string_view::npos ? middle : s.find(')', middle + 2);
            if (close != std::string_view::npos) {
                const std::string_view label = s.substr(i + 1, middle - i - 1);
                const std::string_view url = s.substr(middle + 2, close - middle - 2);
                if (!label.empty() && label.find_first_of("[]`") == std::string_view::npos && isLinkAddress(url)) {
                    runs.push_back({RunKind::Link, std::string(label), std::string(url)});
                    i = close + 1;
                    continue;
                }
            }
        }
        appendText(runs, s.substr(i, 1));
        i++;
    }
    return runs;
}

}  // namespace detail

inline std::vector<Line> parse(std::string_view source) {
    std::vector<Line> lines;
    bool gap = false;
    std::size_t start = 0;
    while (start <= source.size()) {
        std::size_t end = source.find('\n', start);
        if (end == std::string_view::npos) end = source.size();
        std::string_view text = source.substr(start, end - start);
        start = end + 1;
        if (text.empty()) {
            gap = !lines.empty();
            continue;
        }
        Line line;
        line.gapBefore = gap;
        gap = false;
        if (text.substr(0, 2) == "# ") {
            line.kind = LineKind::Heading;
            text.remove_prefix(2);
        } else if (text.substr(0, 2) == "- ") {
            line.kind = LineKind::Bullet;
            line.marker = kBullet;
            text.remove_prefix(2);
        } else if (const std::size_t marker = detail::numberedMarker(text)) {
            line.kind = LineKind::Numbered;
            line.marker = std::string(text.substr(0, marker));
            text.remove_prefix(marker + 1);
        }
        line.runs = detail::parseRuns(text);
        lines.push_back(std::move(line));
    }
    return lines;
}

// A line as the popover shows it: a bullet's or a step's marker and a tab, then its runs' text.
inline std::string lineText(const Line &line) {
    std::string out;
    if (!line.marker.empty()) out += line.marker + "\t";
    for (const Run &run : line.runs) out += run.text;
    return out;
}

// The popover's text: each line's text, one line per paragraph, joined by "\n".
inline std::string plainText(std::string_view source) {
    std::string out;
    bool first = true;
    for (const Line &line : parse(source)) {
        if (!first) out += '\n';
        first = false;
        out += lineText(line);
    }
    return out;
}

// text marked so that it shows as it is: a backslash before each backslash, backtick and square bracket, and before
// the marker of a line that would read as a heading, a bullet or a numbered step. A text with no empty line, and not
// starting or ending with a line break, comes back from plainText(escape(text)) unchanged.
inline std::string escape(std::string_view text) {
    std::string out;
    out.reserve(text.size());
    std::size_t i = 0;
    while (i < text.size()) {
        if (i == 0 || text[i - 1] == '\n') {
            const std::string_view rest = text.substr(i);
            if (rest.substr(0, 2) == "# " || rest.substr(0, 2) == "- ") {
                out += '\\';
                out += rest[0];
                i++;
                continue;
            }
            if (const std::size_t marker = detail::numberedMarker(rest)) {
                out.append(rest.substr(0, marker - 1));  // the digits, then the escaped full stop
                out += "\\.";
                i += marker;
                continue;
            }
        }
        const char c = text[i];
        if (c == '\\' || c == '`' || c == '[' || c == ']') out += '\\';
        out += c;
        i++;
    }
    return out;
}

}  // namespace help_markup
JL_COMPONENT_END
