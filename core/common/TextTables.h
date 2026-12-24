#pragma once
#include "common/Base.h"
// Only for Text.cpp. TextTables.cpp is written by tools/make_text_tables.mm.
JL_BEGIN
namespace text::tables {
enum Property : std::uint16_t {
    Decomposable = 1 << 0,         // has a canonical decomposition, Hangul syllables included
    GraphemeExtend = 1 << 1,       // the marks that searching and folding look at
    NonBase = 1 << 2,              // the marks that composed characters are made of; a few more than GraphemeExtend
    Letter = 1 << 3,
    Cased = 1 << 4,
    CaseIgnorable = 1 << 5,
    HasFold = 1 << 6,
    OddLower = 1 << 7,             // to several characters, or a distance that few share: look in the table
    OddUpper = 1 << 8,
    OddFold = 1 << 9,
    Pictographic = 1 << 10,
    EmojiExtend = 1 << 11,         // Grapheme_Extend or a skin tone
    SpacingMark = 1 << 12,
    Prepend = 1 << 13,
    Space = 1 << 14,               // whitespaceCharacterSet
    SpaceOrNewline = 1 << 15,      // whitespaceAndNewlineCharacterSet
};
struct Entry {
    std::int32_t lower, upper, fold;       // to be added to the character
    std::uint16_t properties;
    std::uint8_t combiningClass;
};
struct OddMapping { char32_t from; std::uint16_t at, length; };           // a run in kSequences
struct Pair { char16_t mark, base, composed; };
// Characters that decide how Foundation searches, see Finder::isCollated: digits and three scripts, or those of no script.
struct SearchRange { char32_t first, last; bool isCollated; };
struct CharacterRange { char32_t first, last; };
struct WidePair { char32_t mark, base, composed; };

// Both lookups have two stages: a block number for each run of characters, then the block. Nothing lies between
// kGapStart and kGapEnd, nor from kLimit on, so the first stage leaves these out.
constexpr unsigned kEntryShift = 7, kDecompositionShift = 6;
constexpr char32_t kGapStart = 0x34000, kGapEnd = 0xE0000, kLimit = 0xE0200;

extern const std::uint8_t kEntryBlock[], kEntryNumber[];
extern const Entry kEntries[];
extern const std::uint8_t kDecompositionBlock[];
extern const std::uint16_t kDecomposition[];                               // offset in kSequences * 4 + length - 1
extern const char32_t kSequences[];
extern const std::span<const OddMapping> kOddLower, kOddUpper, kOddFold;       // sorted by from
extern const std::span<const Pair> kPairs;                                 // sorted by mark, then base
extern const std::span<const WidePair> kWidePairs;
extern const std::span<const SearchRange> kSearchRanges;                   // sorted
// What ICU's collation compares when Foundation searches with it and ignores case. kIgnored has characters without any
// weight of their own. kSameLetters has other characters below kSameLettersEnd that stand for something else there
// than for their folded form, as \u00E6 does for "ae"; or that keep their mark, as \u0439 does.
constexpr char32_t kSameLettersEnd = 0x3400;
extern const std::span<const CharacterRange> kIgnored;                     // sorted
extern const std::span<const OddMapping> kSameLetters;                     // sorted by from
extern const char16_t kNarrow[0xF0];                                       // for U+FF00 to U+FFEF
extern const char16_t kWindows1250[0x80];                                  // for the bytes from 0x80
}
JL_END
