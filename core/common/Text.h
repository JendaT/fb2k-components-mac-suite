#pragma once
#include "common/Base.h"
JL_BEGIN
namespace text {
// UTF-8 and UTF-16
bool isValidUtf8(std::string_view s);
std::string replaceInvalidUtf8(std::string_view s);                 // U+FFFD for each bad sequence
// What -[NSString initWithBytes:length:encoding:] makes of it, for text that keys and scrobbles were made from: without a
// leading U+FEFF, and U+FFFD for a byte A9 on its own, the Latin-1 copyright sign. Nothing if it is no UTF-8 even so.
std::optional<std::string> decodeLikeNSString(std::string_view bytes);
std::optional<std::u16string> toUtf16(std::string_view s);          // nullopt if invalid
std::string fromUtf16(std::u16string_view s);                       // lone surrogate becomes U+FFFD
std::size_t utf16Length(std::string_view s);                        // what -[NSString length] gives
std::size_t byteOffsetOfUtf16(std::string_view s, std::size_t units);   // never inside a character
std::string_view prefixUtf16(std::string_view s, std::size_t units);
std::size_t nextCharacter(std::string_view s, std::size_t at);      // composed character boundaries
std::size_t previousCharacter(std::string_view s, std::size_t at);

// Unicode. Tables are frozen from macOS (see "Text tables").
enum class Form { Composed, Decomposed };                           // NFC, NFD
std::string normalize(std::string_view s, Form form);
enum FoldFlags : unsigned { FoldCase = 1, FoldDiacritics = 2, FoldWidth = 4 };
std::string fold(std::string_view s, unsigned flags);               // stringByFoldingWithOptions:locale:nil
std::string lower(std::string_view s);
std::string upper(std::string_view s);
struct Match { std::size_t at, length; };                           // bytes of the haystack
// Foundation searches in another way if the needle begins with a digit or a Devanagari, Bengali or Gujarati letter:
// FoldCase then ignores marks and width too, and takes "\u2019" for "'" and "\u00E6" for "ae". This way is followed only
// in part for those three scripts, for characters from U+3400 on and without FoldCase: TextFoundationTests.mm has a list.
std::optional<Match> find(std::string_view haystack, std::string_view needle, unsigned flags, std::size_t from = 0);   // rangeOfString:, normalization-aware
std::vector<Match> findAll(std::string_view haystack, std::string_view needle, unsigned flags);   // each behind the one before; the text is read once
// stringByReplacingOccurrencesOfString:, so a quote with a mark on it stays. replaceAll goes by the bytes.
std::string replaceLikeNSString(std::string_view s, std::string_view from, std::string_view to, unsigned flags = 0);
bool equalFolded(std::string_view a, std::string_view b, unsigned flags);
int compareNumeric(std::string_view a, std::string_view b, unsigned flags);   // digit runs as numbers, no locale

// Sets as Foundation has them
enum class TrimSet { Whitespace, WhitespaceAndNewlines, Ascii };
std::string_view trim(std::string_view s, TrimSet set = TrimSet::WhitespaceAndNewlines);
bool isWhitespace(char32_t c, TrimSet set);

// ASCII only, for keys, schemes, header names, extensions
char lowerAscii(char c);
std::string lowerAscii(std::string_view s);
bool equalsAsciiCase(std::string_view a, std::string_view b);
bool startsWithAsciiCase(std::string_view s, std::string_view prefix);

std::vector<std::string_view> split(std::string_view s, std::string_view separator);   // keeps empty parts
std::string join(std::span<const std::string> parts, std::string_view separator);
std::string replaceAll(std::string_view s, std::string_view from, std::string_view to);
std::string counted(std::int64_t n, std::string_view one, std::string_view many);      // "1 track", "3 tracks"

// Old encodings: Traktor files, tags
std::string fromLatin1(ByteView s);
std::string fromWindows1250(ByteView s);
}
JL_END
