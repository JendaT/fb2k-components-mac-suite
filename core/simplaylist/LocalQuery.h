//
//  LocalQuery.h
//  foo_simplaylist_mac
//
//  What the search field's text means to the Local source (unified-search design 5.5, S30, U1-2): the text trimmed and
//  collapsed; whether it is foobar2000 query syntax; artist:/album:/title:/year:/genre: prefixes made into clauses, and bpm:
//  into ranges; the query the core's index runs; the words SimPlaylist's own index matches; whether a search may narrow
//  the last one's hits; and the label a Show writes.
//
//  The rules, in order (parse):
//  - Syntax: a field reference (a % then a non-space, a later %), an operator keyword in capitals standing alone
//    (AND OR NOT HAS IS EQUAL GREATER LESS MISSING PRESENT DURING BEFORE AFTER SINCE), SORT followed by BY,
//    ASCENDING or DESCENDING, or the whole text ALL. Keywords count in capitals only, so "love is all" stays words.
//    Syntax runs as typed, on the core's index whatever the engine setting; prefixes inside it aren't converted.
//  - Prefixed: any artist:, album:, title:, year:, genre: or bpm: token (the name in any case) with a value. The value is
//    the rest of the token, a double-quoted run (spaces kept, the closing quote optional), or, when the token ends at the
//    colon, the next token. A prefix with no value (typing "artist:" so far) is dropped, but the text stays
//    Local's alone (localOnly), so no other source searches for a prefix half typed. Text with a clause, any prefix but
//    bpm:, runs on the core's index too, as clauses joined by AND: `artist HAS "v"` (year: is date), and every other word
//    as `"<the own index's eight fields>" HAS "w"`.
//    bpm: is no clause (S48): a number or a range (TagValues::bpmRange), whole BPMs, that the Local source compares itself
//    on either engine, so both give one answer; several must all hold. One that is no number finds nothing. The rest of
//    such a text is searched as it would be alone, but on the core's index as the words of a Prefixed one.
//  - Words: anything else. On the core's index the text runs as typed, less any dropped prefix: U1-0's # search_bare
//    found the core's bare words search more fields than artist, album and title. On the own index each word, folded,
//    is a substring to find.
//  - Empty: nothing left to search.
//  A double quote can't be quoted in the syntax (U1-0's # search_quote: no rule parsed and matched), and a plain value
//  in quotes is taken as it is, so a value or word is split at its double quotes and each piece becomes its own clause,
//  or its own word: a little wider than the text, never narrower.
//
//  Header-only, no SDK and no Foundation. Folding (lowercase, no diacritics) is the Integration side's, through
//  CoreFoundation: it folds each of parse()'s words for the own index and narrows(). parse() takes the text as typed.
//  Tested by tests/LocalQueryTests.cpp; compiled as plain C++ by Scripts/check_sdk_free.sh.
//

#pragma once

#include "TagValues.h"
#include "common/Base.h"

#include <cstddef>
#include <optional>
#include <string>
#include <string_view>
#include <vector>

JL_COMPONENT_BEGIN(simplaylist)
namespace LocalQuery {

enum class Kind { Empty, Words, Prefixed, Syntax };
enum class Field { Artist, Album, Title, Year, Genre };

struct Clause {
    Field field = Field::Artist;
    std::string value;  // as typed, quotes removed; never empty
};

struct Parsed {
    Kind kind = Kind::Empty;
    std::string text;                // Syntax: normalize()'s; Words: that less any dropped prefix; else empty
    std::vector<Clause> clauses;     // Prefixed only
    std::vector<TagValues::BpmRange> bpm;  // Prefixed only: each bpm:'s (S48)
    std::vector<std::string> words;  // Words and Prefixed: the tokens that aren't clauses, split at double quotes
    bool prefix = false;             // any prefix in it, with a value or not; never with Syntax
};

// The fields the own index joins for a track, and that a Prefixed query's words are matched in (S30).
inline constexpr const char *kWordFields =
    "%artist% %album artist% %album% %title% %composer% %performer% %genre% %date%";

inline bool isAsciiSpace(unsigned char c) {
    return c == ' ' || c == '\t' || c == '\n' || c == '\r' || c == '\f' || c == '\v';
}

// The text trimmed of ASCII white space at both ends, each run of it inside made one space.
inline std::string normalize(std::string_view text) {
    std::string out;
    out.reserve(text.size());
    bool pendingSpace = false;
    for (unsigned char c : text) {
        if (isAsciiSpace(c)) {
            pendingSpace = !out.empty();
            continue;
        }
        if (pendingSpace) out += ' ';
        pendingSpace = false;
        out += (char)c;
    }
    return out;
}

// What a Show's origin and the band show for the text: the text as typed, trimmed and collapsed (the router cuts it).
inline std::string searchLabel(std::string_view text) { return normalize(text); }

namespace detail {

// normalize()'s text in tokens: runs between spaces, a double-quoted run (spaces kept) staying inside its token. An
// unclosed quote runs to the end.
inline std::vector<std::string> tokens(const std::string &text) {
    std::vector<std::string> out;
    std::string current;
    bool quoted = false;
    for (char c : text) {
        if (c == '"') quoted = !quoted;
        if (c == ' ' && !quoted) {
            if (!current.empty()) out.push_back(current);
            current.clear();
            continue;
        }
        current += c;
    }
    if (!current.empty()) out.push_back(current);
    return out;
}

inline bool fieldReference(const std::string &text) {
    for (size_t open = text.find('%'); open != std::string::npos; open = text.find('%', open + 1)) {
        if (open + 1 >= text.size() || text[open + 1] == '%' || isAsciiSpace((unsigned char)text[open + 1])) continue;
        if (text.find('%', open + 1) != std::string::npos) return true;
    }
    return false;
}

inline bool operatorKeyword(const std::string &token) {
    static constexpr const char *kKeywords[] = {"AND",     "OR",      "NOT",     "HAS",    "IS",
                                                "EQUAL",   "GREATER", "LESS",    "MISSING", "PRESENT",
                                                "DURING",  "BEFORE",  "AFTER",   "SINCE"};
    for (const char *keyword : kKeywords) {
        if (token == keyword) return true;
    }
    return false;
}

// The field a token's prefix names, none for bpm:, and where its value starts; or false.
inline bool prefix(const std::string &token, std::optional<Field> &field, size_t &valueAt) {
    static constexpr struct {
        const char *name;
        std::optional<Field> field;
    } kPrefixes[] = {{"artist:", Field::Artist}, {"album:", Field::Album}, {"title:", Field::Title},
                     {"year:", Field::Year},     {"genre:", Field::Genre}, {"bpm:", std::nullopt}};
    for (const auto &entry : kPrefixes) {
        const size_t length = std::char_traits<char>::length(entry.name);
        if (token.size() < length) continue;
        bool same = true;
        for (size_t i = 0; i < length && same; i++) {
            const unsigned char c = (unsigned char)token[i];
            same = (c >= 'A' && c <= 'Z' ? c + ('a' - 'A') : c) == (unsigned char)entry.name[i];
        }
        if (same) {
            field = entry.field;
            valueAt = length;
            return true;
        }
    }
    return false;
}

// A value or word split at its double quotes, each piece trimmed, empty pieces dropped.
inline std::vector<std::string> pieces(std::string_view text) {
    std::vector<std::string> out;
    size_t begin = 0;
    while (begin <= text.size()) {
        size_t end = text.find('"', begin);
        if (end == std::string_view::npos) end = text.size();
        std::string piece = normalize(text.substr(begin, end - begin));
        if (!piece.empty()) out.push_back(std::move(piece));
        begin = end + 1;
    }
    return out;
}

inline const char *fieldName(Field field) {
    switch (field) {
        case Field::Artist: return "artist";
        case Field::Album: return "album";
        case Field::Title: return "title";
        case Field::Year: return "date";
        case Field::Genre: return "genre";
    }
    return "title";
}

}  // namespace detail

inline bool isSyntax(const std::string &normalized) {
    if (normalized == "ALL") return true;
    if (detail::fieldReference(normalized)) return true;
    const std::vector<std::string> tokens = detail::tokens(normalized);
    for (size_t i = 0; i < tokens.size(); i++) {
        if (detail::operatorKeyword(tokens[i])) return true;
        if (tokens[i] == "SORT" && i + 1 < tokens.size() &&
            (tokens[i + 1] == "BY" || tokens[i + 1] == "ASCENDING" || tokens[i + 1] == "DESCENDING")) {
            return true;
        }
    }
    return false;
}

inline Parsed parse(std::string_view typed) {
    Parsed parsed;
    parsed.text = normalize(typed);
    if (parsed.text.empty()) return parsed;
    if (isSyntax(parsed.text)) {
        parsed.kind = Kind::Syntax;
        return parsed;
    }
    const std::vector<std::string> tokens = detail::tokens(parsed.text);
    std::string kept;  // the tokens with a word in them, for Words' text
    for (size_t i = 0; i < tokens.size(); i++) {
        std::optional<Field> field;
        size_t valueAt = 0;
        if (!detail::prefix(tokens[i], field, valueAt)) {
            std::vector<std::string> pieces = detail::pieces(tokens[i]);
            if (pieces.empty()) continue;
            for (std::string &word : pieces) parsed.words.push_back(std::move(word));
            if (!kept.empty()) kept += ' ';
            kept += tokens[i];
            continue;
        }
        parsed.prefix = true;
        std::string_view value = std::string_view(tokens[i]).substr(valueAt);
        if (value.empty() && i + 1 < tokens.size()) {
            std::optional<Field> nextField;
            size_t nextAt = 0;
            if (!detail::prefix(tokens[i + 1], nextField, nextAt)) value = tokens[++i];
        }
        for (std::string &piece : detail::pieces(value)) {
            if (field) {
                parsed.clauses.push_back(Clause{*field, std::move(piece)});
            } else {
                parsed.bpm.push_back(TagValues::bpmRange(piece));
            }
        }
    }
    if (!parsed.clauses.empty() || !parsed.bpm.empty()) {
        parsed.kind = Kind::Prefixed;
        parsed.text.clear();
    } else if (!parsed.words.empty()) {
        parsed.kind = Kind::Words;
        parsed.text = kept;
    } else {
        parsed.text.clear();
    }
    return parsed;
}

// The query the core's index runs: Syntax and Words their text, Prefixed clauses joined by AND, Empty nothing. bpm: is not
// in it, so for a bpm: alone it is empty.
inline std::string build(const Parsed &parsed) {
    if (parsed.kind != Kind::Prefixed) return parsed.text;
    std::string out;
    const auto append = [&out](const std::string &left, const std::string &value) {
        if (!out.empty()) out += " AND ";
        out += left;
        out += " HAS \"";
        out += value;
        out += '"';
    };
    for (const Clause &clause : parsed.clauses) append(detail::fieldName(clause.field), clause.value);
    for (const std::string &word : parsed.words) append(std::string("\"") + kWordFields + "\"", word);
    return out;
}

// Whether the text runs on the core's index whatever the engine setting (S30): it does for syntax and for any clause, and a
// bpm: is none.
inline bool needsCore(const Parsed &parsed) { return parsed.kind == Kind::Syntax || !parsed.clauses.empty(); }

// Whether only Local understands the text: syntax, or any prefix, bpm: included (S48), before its value is typed too. No
// other source searches it.
inline bool localOnly(const Parsed &parsed) { return parsed.kind == Kind::Syntax || parsed.prefix; }

// Whether next's hits on the own index are all among prev's, so next may search prev's hits alone: every word of prev
// is inside some word of next (a track holding the longer word holds the shorter). Both are Words texts' words, folded;
// an empty word is skipped by the index, and here too. False when prev has no word.
inline bool narrows(const std::vector<std::string> &prev, const std::vector<std::string> &next) {
    bool any = false;
    for (const std::string &p : prev) {
        if (p.empty()) continue;
        any = true;
        bool inside = false;
        for (const std::string &n : next) {
            if (n.find(p) != std::string::npos) {
                inside = true;
                break;
            }
        }
        if (!inside) return false;
    }
    return any;
}

}  // namespace LocalQuery
JL_COMPONENT_END
