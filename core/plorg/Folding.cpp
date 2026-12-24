//
//  Folding.cpp
//  foo_plorg
//
//  When two spellings mean the same. See Folding.h.
//

#include "plorg/Folding.h"

#include "common/Text.h"

#include <algorithm>
#include <cstddef>
#include <utility>

JL_COMPONENT_BEGIN(plorg)

namespace {

// A byte order mark in front of non-ASCII text has never been part of the
// result, and stored ids rely on that.
std::string_view withoutByteOrderMark(std::string_view s) {
    const std::string_view mark = "\xEF\xBB\xBF";
    return s.starts_with(mark) ? s.substr(mark.size()) : s;
}

std::string foldedASCII(std::string_view s) {
    std::string out = text::lowerAscii(s);
    std::replace(out.begin(), out.end(), '[', '(');
    std::replace(out.begin(), out.end(), ']', ')');
    return out;
}

void unifyQuotes(std::string &s) {
    static const std::pair<std::string_view, std::string_view> kQuotes[] = {
        {"\u2018", "'"}, {"\u2019", "'"}, {"\u201C", "\""}, {"\u201D", "\""},
    };
    for (const auto &[quote, plain] : kQuotes) {
        size_t from = 0;
        // text::find leaves a quote alone that a mark is attached to; it is slow, so look for the bytes first.
        while (s.find(quote, from) != std::string::npos) {
            const auto match = text::find(s, quote, 0, from);
            if (!match) break;
            s.replace(match->at, match->length, plain);
            from = match->at + plain.size();
        }
    }
}

// Every white space character as " ". Ends at a NUL.
std::string plainSpaces(std::string_view s) {
    std::string out;
    out.reserve(s.size());
    for (size_t i = 0; i < s.size();) {
        const unsigned char lead = static_cast<unsigned char>(s[i]);
        if (lead == 0) break;
        const size_t length = lead < 0x80 ? 1 : lead < 0xE0 ? 2 : lead < 0xF0 ? 3 : 4;
        char32_t c = length == 1 ? lead : lead & (0xFFu >> (length + 1));
        for (size_t k = 1; k < length; k++) c = (c << 6) | (static_cast<unsigned char>(s[i + k]) & 0x3Fu);
        if (text::isWhitespace(c, text::TrimSet::WhitespaceAndNewlines)) out += ' ';
        else out.append(s.substr(i, length));
        i += length;
    }
    return out;
}

} // namespace

bool isASCII(std::string_view s) {
    return std::all_of(s.begin(), s.end(), [](char c) { return static_cast<unsigned char>(c) < 0x80; });
}

std::string composedPath(std::string_view path) {
    if (isASCII(path) || !text::isValidUtf8(path)) return std::string(path);
    return text::normalize(withoutByteOrderMark(path), text::Form::Composed);
}

std::string foldPath(std::string_view path) {
    if (isASCII(path) || !text::isValidUtf8(path)) return text::lowerAscii(path);
    // Decompose, fold case, compose: NFD and NFC input meet in one form.
    const std::string decomposed = text::normalize(withoutByteOrderMark(path), text::Form::Decomposed);
    return text::normalize(text::fold(decomposed, text::FoldCase), text::Form::Composed);
}

std::string collapsedSpaces(std::string_view s) {
    std::string out;
    out.reserve(s.size());
    for (char c : s) {
        if (!text::isWhitespace(static_cast<unsigned char>(c), text::TrimSet::Ascii)) out += c;
        else if (!out.empty() && out.back() != ' ') out += ' ';
    }
    if (!out.empty() && out.back() == ' ') out.pop_back();
    return out;
}

std::string foldTag(std::string_view tag) {
    if (isASCII(tag) || !text::isValidUtf8(tag)) return collapsedSpaces(foldedASCII(tag));
    std::string folded =
        text::fold(withoutByteOrderMark(tag), text::FoldCase | text::FoldDiacritics | text::FoldWidth);
    unifyQuotes(folded);
    return collapsedSpaces(foldedASCII(plainSpaces(folded)));
}

JL_COMPONENT_END
