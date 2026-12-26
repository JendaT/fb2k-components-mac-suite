#pragma once

//
// jl_markdown_core.h - the Markdown that the suite's guides (docs/*.md) and
// release notes are written in, as blocks the suite popover can draw.
//
// Not all of Markdown: headings, paragraphs, lists, tables, code, rules,
// images from docs/images/, links, bold, italic. Comments are dropped.
// Anything else stays text; HTML is never interpreted.
//
// In jl_dep, like jl_dependency_core.h. No Foundation or SDK: unit tested
// standalone.
//

#include "common/Base.h"

#include <algorithm>
#include <cctype>
#include <cstring>
#include <string>
#include <vector>

JL_COMPONENT_BEGIN(dependency)

struct MdRun {
    std::string text;
    bool bold = false;
    bool italic = false;
    bool code = false;
    std::string link;               // https URL; empty for plain text
};
using MdText = std::vector<MdRun>;

struct MdCell {
    MdText text;
    std::string image;              // a file in docs/images/; the text is then its description
};

enum class MdKind { Heading, Paragraph, Item, Code, Table, Image, Rule };

struct MdBlock {
    MdKind kind = MdKind::Paragraph;
    int level = 0;                  // Heading: 1 to 6. Item: 0 for the outer list
    std::string marker;             // Item: "1." in a numbered list, else empty
    MdText text;                    // Image: its description
    std::string image;              // Image: a file in docs/images/
    std::string code;               // Code: the lines as written
    std::vector<std::vector<MdCell>> rows;   // Table: the first row is its header
};

namespace md {

inline bool startsWith(const std::string &s, size_t at, const char *what) {
    return s.compare(at, std::char_traits<char>::length(what), what) == 0;
}

inline std::string trim(const std::string &s) {
    size_t a = 0, b = s.size();
    while (a < b && std::isspace(static_cast<unsigned char>(s[a]))) a++;
    while (b > a && std::isspace(static_cast<unsigned char>(s[b - 1]))) b--;
    return s.substr(a, b - a);
}

// A picture the popover loads: docs/images/<name> or docs/images/<folder>/<name>,
// a PNG, JPEG or WebP. The name goes into a URL, hence the plain characters.
inline std::string imageFile(const std::string &target) {
    const std::string head = "images/";
    if (target.compare(0, head.size(), head) != 0) return "";
    const std::string name = target.substr(head.size());
    const size_t slash = name.find('/');
    if (name.empty() || name.size() > 100 || name[0] == '.' || slash == 0) return "";
    if (slash != std::string::npos && (slash + 1 == name.size() || name[slash + 1] == '.' || name.find('/', slash + 1) != std::string::npos)) return "";
    for (char c : name) {
        if (!std::isalnum(static_cast<unsigned char>(c)) && c != '-' && c != '_' && c != '.' && c != '/') return "";
    }
    const size_t dot = name.rfind('.');
    const std::string type = dot == std::string::npos ? "" : name.substr(dot);
    return type == ".png" || type == ".jpg" || type == ".jpeg" || type == ".webp" ? name : "";
}

// Where a link in docs/ leads: https links as they are, others to the file
// on GitHub; "" for an anchor and for any other scheme
inline std::string linkURL(const std::string &target, const std::string &repo) {
    if (startsWith(target, 0, "https://")) return target;
    if (target.empty() || target[0] == '#' || target[0] == '/' || target.find(':') != std::string::npos) return "";
    std::vector<std::string> path = { "docs" };
    size_t from = 0;
    while (from <= target.size()) {
        const size_t to = std::min(target.find('/', from), target.size());
        const std::string part = target.substr(from, to - from);
        if (part == "..") {
            if (path.empty()) return "";
            path.pop_back();
        } else if (!part.empty() && part != ".") {
            path.push_back(part);
        }
        from = to + 1;
    }
    std::string url = "https://github.com/" + repo + "/blob/main";
    for (const std::string &part : path) url += "/" + part;
    return url;
}

// "[label](target)" at `at`; the end is one past the ")"
inline bool linkAt(const std::string &s, size_t at, std::string &label, std::string &target, size_t &end) {
    if (at >= s.size() || s[at] != '[') return false;
    int depth = 0;
    size_t close = at;
    for (; close < s.size(); close++) {
        if (s[close] == '\\') close++;
        else if (s[close] == '[') depth++;
        else if (s[close] == ']' && --depth == 0) break;
    }
    if (close + 1 >= s.size() || s[close + 1] != '(') return false;
    const size_t last = s.find(')', close + 2);
    if (last == std::string::npos) return false;
    label = s.substr(at + 1, close - at - 1);
    target = trim(s.substr(close + 2, last - close - 2));
    target = target.substr(0, target.find(' '));    // without a "title"
    end = last + 1;
    return true;
}

inline bool wordAt(const std::string &s, size_t at) {
    return at < s.size() && (std::isalnum(static_cast<unsigned char>(s[at])) || (s[at] & 0x80));
}

inline bool spaceAt(const std::string &s, size_t at) {
    return at >= s.size() || std::isspace(static_cast<unsigned char>(s[at]));
}

// Whether the mark at `at` (n characters) can open or close emphasis. "_"
// inside a word is a letter: foo_jl_bpm.
inline bool canOpen(const std::string &s, size_t at, size_t n) {
    return !spaceAt(s, at + n) && !(s[at] == '_' && at > 0 && wordAt(s, at - 1));
}
inline bool canClose(const std::string &s, size_t at, size_t n) {
    return at > 0 && !spaceAt(s, at - 1) && !(s[at] == '_' && wordAt(s, at + n));
}

inline size_t closing(const std::string &s, size_t from, char mark, size_t n) {
    for (size_t i = from; i + n <= s.size(); i++) {
        if (s[i] == '\\') { i++; continue; }
        if (s[i] == '`') {
            const size_t end = s.find('`', i + 1);
            if (end != std::string::npos) i = end;
            continue;
        }
        if (s[i] != mark) continue;
        size_t run = 1;
        while (i + run < s.size() && s[i + run] == mark) run++;
        if ((run == n || run == 3) && canClose(s, i, run)) return i;
        i += run - 1;
    }
    return std::string::npos;
}

inline void add(MdText &out, const MdRun &style, const std::string &text) {
    if (text.empty()) return;
    if (!out.empty() && !out.back().code && !style.code && out.back().bold == style.bold &&
        out.back().italic == style.italic && out.back().link == style.link) {
        out.back().text += text;
        return;
    }
    MdRun run = style;
    run.text = text;
    out.push_back(run);
}

inline void inlineInto(MdText &out, const std::string &s, MdRun style, const std::string &repo) {
    char boldMark = 0, italicMark = 0;
    for (size_t i = 0; i < s.size();) {
        const char c = s[i];
        if (c == '\\' && i + 1 < s.size() && std::ispunct(static_cast<unsigned char>(s[i + 1]))) {
            add(out, style, std::string(1, s[i + 1]));
            i += 2;
            continue;
        }
        if (c == '`') {
            size_t n = 1;
            while (i + n < s.size() && s[i + n] == '`') n++;
            const size_t end = s.find(std::string(n, '`'), i + n);
            if (end != std::string::npos) {
                MdRun code = style;
                code.code = true;
                add(out, code, s.substr(i + n, end - i - n));
                i = end + n;
                continue;
            }
            add(out, style, std::string(n, '`'));
            i += n;
            continue;
        }
        const bool picture = c == '!' && i + 1 < s.size() && s[i + 1] == '[';
        if (picture || (c == '[' && style.link.empty())) {
            std::string label, target;
            size_t end = 0;
            if (linkAt(s, picture ? i + 1 : i, label, target, end)) {
                // A picture in running text shows as its description
                MdRun inner = style;
                if (!picture) inner.link = linkURL(target, repo);
                inlineInto(out, label, inner, repo);
                i = end;
                continue;
            }
        }
        if (style.link.empty() && startsWith(s, i, "https://") && (i == 0 || !wordAt(s, i - 1))) {
            size_t end = i;
            while (end < s.size() && !spaceAt(s, end) && s[end] != '<' && s[end] != '>' && s[end] != ')' && s[end] != '"') end++;
            while (end > i && (s[end - 1] == '.' || s[end - 1] == ',' || s[end - 1] == ';' || s[end - 1] == ':')) end--;
            MdRun link = style;
            link.link = s.substr(i, end - i);
            add(out, link, link.link);
            i = end;
            continue;
        }
        if (c == '*' || c == '_') {
            size_t n = 1;
            while (n < 3 && i + n < s.size() && s[i + n] == c) n++;
            // Closing first: "***" may end both
            if (canClose(s, i, n) && ((n >= 2 && boldMark == c) || (n != 2 && italicMark == c))) {
                if (n >= 2 && boldMark == c) { style.bold = false; boldMark = 0; }
                if (n != 2 && italicMark == c) { style.italic = false; italicMark = 0; }
                i += n;
                continue;
            }
            const bool wantsBold = n >= 2, wantsItalic = n != 2;
            if (canOpen(s, i, n) && !(wantsBold && boldMark) && !(wantsItalic && italicMark) &&
                closing(s, i + n, c, n) != std::string::npos) {
                if (wantsBold) { style.bold = true; boldMark = c; }
                if (wantsItalic) { style.italic = true; italicMark = c; }
                i += n;
                continue;
            }
            add(out, style, std::string(n, c));
            i += n;
            continue;
        }
        size_t end = i + 1;
        while (end < s.size() && !std::strchr("\\`![*_h", s[end])) end++;
        add(out, style, s.substr(i, end - i));
        i = end;
    }
}

inline MdText inlineText(const std::string &s, const std::string &repo) {
    MdText out;
    inlineInto(out, s, MdRun{}, repo);
    return out;
}

// A cell or paragraph that is a picture and nothing else
inline bool pictureOnly(const std::string &s, std::string &description, std::string &file) {
    std::string target;
    size_t end = 0;
    if (!startsWith(s, 0, "![") || !linkAt(s, 1, description, target, end) || end != s.size()) return false;
    file = imageFile(target);
    return !file.empty();
}

inline std::vector<std::string> cells(const std::string &line) {
    std::vector<std::string> out;
    std::string cell;
    bool code = false;
    const std::string s = trim(line);
    for (size_t i = s.empty() || s[0] != '|' ? 0 : 1; i < s.size(); i++) {
        if (s[i] == '\\' && i + 1 < s.size() && s[i + 1] == '|') {
            cell += '|';
            i++;
        } else if (s[i] == '|' && !code) {
            out.push_back(trim(cell));
            cell.clear();
        } else {
            if (s[i] == '`') code = !code;
            cell += s[i];
        }
    }
    if (!trim(cell).empty()) out.push_back(trim(cell));
    return out;
}

inline bool separatorRow(const std::string &line) {
    const std::string s = trim(line);
    return s.find("--") != std::string::npos && s.find('|') != std::string::npos &&
           s.find_first_not_of("|-: ") == std::string::npos;
}

inline bool rule(const std::string &s) {
    return s.size() >= 3 && (s[0] == '-' || s[0] == '*' || s[0] == '_') && s.find_first_not_of(s[0]) == std::string::npos;
}

// "- text", "* text", "12. text": the marker's length with its space, or 0
inline size_t itemMark(const std::string &s) {
    if (s.size() > 2 && (s[0] == '-' || s[0] == '*' || s[0] == '+') && s[1] == ' ') return 2;
    size_t n = 0;
    while (n < s.size() && n < 4 && std::isdigit(static_cast<unsigned char>(s[n]))) n++;
    return n > 0 && n + 1 < s.size() && s[n] == '.' && s[n + 1] == ' ' ? n + 2 : 0;
}

inline int headingLevel(const std::string &s) {
    size_t n = 0;
    while (n < s.size() && s[n] == '#') n++;
    return n >= 1 && n <= 6 && n < s.size() && s[n] == ' ' ? static_cast<int>(n) : 0;
}

} // namespace md

inline std::vector<MdBlock> parseMarkdown(const std::string &markdown, const std::string &repo) {
    // Comments are notes to the guides' authors
    std::string source;
    for (size_t from = 0; from < markdown.size();) {
        const size_t open = std::min(markdown.find("<!--", from), markdown.size());
        const size_t close = markdown.find("-->", open);
        source += markdown.substr(from, open - from);
        from = close == std::string::npos ? markdown.size() : close + 3;
    }

    std::vector<std::string> lines;
    for (size_t from = 0; from < source.size();) {
        const size_t to = std::min(source.find('\n', from), source.size());
        std::string line = source.substr(from, to - from);
        if (!line.empty() && line.back() == '\r') line.pop_back();
        lines.push_back(line);
        from = to + 1;
    }

    std::vector<MdBlock> out;
    MdBlock open;                   // the paragraph or list item being read
    std::string words;
    bool reading = false;
    auto finish = [&] {
        if (!reading) return;
        reading = false;
        std::string description, file;
        if (open.kind == MdKind::Paragraph && md::pictureOnly(words, description, file)) {
            open.kind = MdKind::Image;
            open.image = file;
            words = description;
        }
        open.text = md::inlineText(words, repo);
        if (!open.text.empty() || open.kind == MdKind::Image) out.push_back(open);
    };
    auto begin = [&](MdKind kind, const std::string &text) {
        finish();
        open = MdBlock{};
        open.kind = kind;
        words = text;
        reading = true;
    };

    for (size_t i = 0; i < lines.size(); i++) {
        const std::string &line = lines[i];
        const std::string s = md::trim(line);
        const size_t indent = line.find_first_not_of(" \t") == std::string::npos ? 0 : line.find_first_not_of(" \t");
        if (s.empty()) {
            finish();
            continue;
        }
        if (md::startsWith(s, 0, "```")) {
            finish();
            MdBlock block;
            block.kind = MdKind::Code;
            for (i++; i < lines.size() && !md::startsWith(md::trim(lines[i]), 0, "```"); i++) {
                if (!block.code.empty()) block.code += '\n';
                block.code += lines[i];
            }
            out.push_back(block);
            continue;
        }
        if (const int level = md::headingLevel(s)) {
            finish();
            MdBlock block;
            block.kind = MdKind::Heading;
            block.level = level;
            block.text = md::inlineText(md::trim(s.substr(level)), repo);
            out.push_back(block);
            continue;
        }
        if (md::rule(s)) {
            finish();
            MdBlock block;
            block.kind = MdKind::Rule;
            out.push_back(block);
            continue;
        }
        if (s[0] == '|' && i + 1 < lines.size() && md::separatorRow(lines[i + 1])) {
            finish();
            MdBlock block;
            block.kind = MdKind::Table;
            size_t columns = 0;
            for (size_t r = i; r < lines.size() && !md::trim(lines[r]).empty() && md::trim(lines[r])[0] == '|'; r++) {
                i = r;
                if (r > 0 && block.rows.size() == 1 && md::separatorRow(lines[r])) continue;
                std::vector<MdCell> row;
                for (const std::string &text : md::cells(lines[r])) {
                    MdCell cell;
                    std::string description, file;
                    if (md::pictureOnly(text, description, file)) {
                        cell.image = file;
                        cell.text = md::inlineText(description, repo);
                    } else {
                        cell.text = md::inlineText(text, repo);
                    }
                    row.push_back(cell);
                }
                if (block.rows.empty()) columns = row.size();
                row.resize(columns);        // as GitHub does with a longer or shorter row
                block.rows.push_back(row);
            }
            if (columns > 0) out.push_back(block);
            continue;
        }
        if (const size_t mark = md::itemMark(s)) {
            const std::string marker = md::trim(s.substr(0, mark));
            begin(MdKind::Item, md::trim(s.substr(mark)));
            open.level = indent >= 2 ? 1 : 0;
            if (std::isdigit(static_cast<unsigned char>(marker[0]))) open.marker = marker;
            continue;
        }
        if (reading) words += " " + s;
        else begin(MdKind::Paragraph, s);
    }
    finish();
    return out;
}

inline std::string plainText(const MdText &text) {
    std::string out;
    for (const MdRun &run : text) out += run.text;
    return out;
}

// A guide as the popover shows it: without its title, which the popover's
// header has, and without the link back to the README
inline std::vector<MdBlock> guideBlocks(const std::string &source, const std::string &repo) {
    const std::string readme = "https://github.com/" + repo + "/blob/main/README.md";
    std::vector<MdBlock> out;
    for (const MdBlock &b : parseMarkdown(source, repo)) {
        if (out.empty() && b.kind == MdKind::Heading && b.level == 1) continue;
        if (b.kind == MdKind::Paragraph && b.text.size() == 1 && b.text[0].link == readme) continue;
        if (b.kind == MdKind::Rule && (out.empty() || out.back().kind == MdKind::Rule)) continue;
        out.push_back(b);
    }
    while (!out.empty() && out.back().kind == MdKind::Rule) out.pop_back();
    return out;
}

// A release's notes without what the release script puts around them: its
// title, "What's New", and from the rule on how to install
inline std::vector<MdBlock> notesBlocks(const std::string &source, const std::string &repo) {
    std::vector<MdBlock> out;
    for (const MdBlock &b : parseMarkdown(source, repo)) {
        if (b.kind == MdKind::Rule) break;
        if (b.kind == MdKind::Heading) {
            const std::string title = plainText(b.text);
            if (b.level <= 2 || title == "What's New" || title == "What\xE2\x80\x99s New") continue;
            if (title == "Installation" || title == "Requirements") break;
        }
        out.push_back(b);
    }
    return out;
}

JL_COMPONENT_END

namespace jl_dep = jl::dependency;
