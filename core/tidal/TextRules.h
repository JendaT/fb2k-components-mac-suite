//
//  TextRules.h
//
//  Small text operations with NSString's rules: a search never ends in the
//  middle of a composed character, so "/" isn't found in "/" + U+0301
//

#pragma once

#include "common/Text.h"

JL_COMPONENT_BEGIN(tidal)

/// The code point at the byte offset `at`, which then moves behind it. A byte
/// that is no UTF-8 is U+FFFD.
char32_t readCharacter(std::string_view s, std::size_t &at);

/// Without a byte order mark at the start, which stringWithUTF8String: drops.
std::string_view withoutByteOrderMark(std::string_view s);

bool containsText(std::string_view s, std::string_view needle);
bool beginsWith(std::string_view s, std::string_view prefix, unsigned flags = 0);
std::vector<std::string_view> splitText(std::string_view s, std::string_view separator);   // keeps empty parts
std::string replaceText(std::string_view s, std::string_view from, std::string_view to);

/// compare: as a negative number, 0 or a positive one. Accents count as the
/// characters they are made of. A few unequal pairs sort the other way round
/// than in Foundation: a letter before an accented one against that letter with
/// an accent ("e\u00EB" and "\u00E9"), loose accents, Hangul in single letters.
int compareText(std::string_view a, std::string_view b);

/// The words between whitespace and line breaks, with one space between them.
std::string collapseSpaces(std::string_view s);

/// \s of a regular expression. Foundation's whitespace has U+200B too.
bool isPatternSpace(char32_t c);

/// Without \s at the end.
std::string_view trimPatternSpace(std::string_view s);

/// At most `units` UTF-16 units. Half of a surrogate pair at the end becomes U+FFFD.
std::string cutUtf16(std::string_view s, std::size_t units);

/// capitalizedString: "HARMONIC MINOR" is "Harmonic Minor".
std::string capitalized(std::string_view s);

JL_COMPONENT_END
