#import <Foundation/Foundation.h>
#include <algorithm>
#include "common/tests/Check.h"
#include "common/tests/TextSamples.h"
#include "common/Text.h"

// Text.cpp against Foundation: every character by itself and between others, then random texts.

using namespace jl;
using test::TextSamples;

namespace {
NSString* foundation(const std::u16string& s) {
    return [[NSString alloc] initWithCharacters:reinterpret_cast<const unichar*>(s.data()) length:s.size()];
}
std::string utf8Of(NSString* s) {
    std::u16string units(s.length, u'\0');
    [s getCharacters:reinterpret_cast<unichar*>(units.data()) range:NSMakeRange(0, s.length)];
    return text::fromUtf16(units);
}
std::string shown(const std::u32string& s) {
    std::string out;
    char b[12];
    for (const char32_t c : s) {
        std::snprintf(b, sizeof b, "%04X ", static_cast<unsigned>(c));
        out += b;
    }
    return out;
}
std::string shown(const std::string& s) { return shown(TextSamples::utf32(s)); }

// The first differences of each kind are printed, the others only counted.
struct Tally {
    const char* what;
    int seen = 0, bad = 0;
    void operator()(bool ok, const std::string& detail) {
        ++seen;
        if (ok || ++bad > 5) return;
        std::printf("  %s: %s\n", what, detail.c_str());
    }
    ~Tally() {
        if (bad) std::printf("  %s: %d of %d differ\n", what, bad, seen);
        CHECK_EQ(bad, 0);
        CHECK(seen > 0);
    }
};

NSStringCompareOptions options(unsigned flags) {
    return (flags & text::FoldCase ? NSCaseInsensitiveSearch : 0) | (flags & text::FoldDiacritics ? NSDiacriticInsensitiveSearch : 0)
        | (flags & text::FoldWidth ? NSWidthInsensitiveSearch : 0);
}

struct OneText {
    Tally fold{"fold"}, lower{"lower"}, upper{"upper"}, composed{"composed"}, decomposed{"decomposed"}, length{"length"},
        next{"nextCharacter"}, previous{"previousCharacter"}, trim{"trim"};

    void check(const std::u32string& s) {
        const std::u16string units = TextSamples::utf16(s);
        const std::string u = text::fromUtf16(units);
        NSString* const ns = foundation(units);
        const auto same = [&](Tally& tally, const std::string& got, NSString* expected, unsigned flags = 0) {
            const std::string e = utf8Of(expected);
            tally(got == e, got == e ? "" : shown(s) + "flags " + std::to_string(flags) + ": got " + shown(got) + "expected " + shown(e));
        };
        for (unsigned flags = 1; flags < 8; ++flags)
            same(fold, text::fold(u, flags), [ns stringByFoldingWithOptions:options(flags) locale:nil], flags);
        same(lower, text::lower(u), ns.lowercaseString);
        same(upper, text::upper(u), ns.uppercaseString);
        same(composed, text::normalize(u, text::Form::Composed), ns.precomposedStringWithCanonicalMapping);
        same(decomposed, text::normalize(u, text::Form::Decomposed), ns.decomposedStringWithCanonicalMapping);
        same(trim, std::string(text::trim(u)), [ns stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet]);
        same(trim, std::string(text::trim(u, text::TrimSet::Whitespace)), [ns stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet]);
        length(text::utf16Length(u) == ns.length, shown(s));

        std::size_t byte = 0, unit = 0;
        for (const char32_t c : s) {
            const std::size_t bytes = c < 0x80 ? 1 : c < 0x800 ? 2 : c < 0x10000 ? 3 : 4;
            const NSRange r = [ns rangeOfComposedCharacterSequenceAtIndex:unit];
            const std::size_t end = text::utf16Length(std::string_view(u).substr(0, text::nextCharacter(u, byte)));
            const std::size_t start = text::utf16Length(std::string_view(u).substr(0, text::previousCharacter(u, byte + bytes)));
            const std::string at = shown(s) + "at unit " + std::to_string(unit) + ": ";
            next(end == NSMaxRange(r), at + std::to_string(end) + ", expected " + std::to_string(NSMaxRange(r)));
            previous(start == r.location, at + std::to_string(start) + ", expected " + std::to_string(r.location));
            byte += bytes;
            unit += c > 0xFFFF ? 2 : 1;
        }
    }
};

// Whether rangeOfString: may hand this needle to ICU, whose rules Text.cpp has only in part: see numbersInTexts and
// numbersThatDiffer. A letter of another script before the digit rules it out; here only Latin ones are looked for.
bool mayUseICU(const std::u32string& needle) {
    for (const char32_t c : needle) {
        if ((c >= U'A' && c <= U'Z') || (c >= U'a' && c <= U'z') || (c >= 0x100 && c < 0x250)) return false;
        if ([NSCharacterSet.decimalDigitCharacterSet longCharacterIsMember:c] || (c >= 0x900 && c < 0xA00)
            || (c >= 0xA80 && c < 0xB00) || (c >= 0xA8E0 && c < 0xA900)) return true;
    }
    return false;
}

struct TwoTexts {
    Tally find{"find"}, equal{"equalFolded"}, numeric{"compareNumeric"};
    int splits = 0;

    void check(const std::u32string& hay, const std::u32string& needle, std::size_t from) {
        const std::u16string hayUnits = TextSamples::utf16(hay), needleUnits = TextSamples::utf16(needle);
        const std::string h = text::fromUtf16(hayUnits), n = text::fromUtf16(needleUnits);
        NSString *const a = foundation(hayUnits), *const b = foundation(needleUnits);
        const std::string both = shown(hay) + "| " + shown(needle);
        const std::size_t fromUnit = text::utf16Length(std::string_view(h).substr(0, from));
        for (unsigned flags = 0; flags < 8; ++flags) {
            const NSRange r = [a rangeOfString:b options:options(flags) range:NSMakeRange(fromUnit, a.length - fromUnit)];
            const auto m = text::find(h, n, flags, from);
            const bool found = r.location != NSNotFound;
            if (found && ((r.location < hayUnits.size() && (hayUnits[r.location] & 0xFC00) == 0xDC00)
                          || (NSMaxRange(r) < hayUnits.size() && (hayUnits[NSMaxRange(r)] & 0xFC00) == 0xDC00))) {
                ++splits;                        // half a character has no place in UTF-8
            } else if (!mayUseICU(needle)) {
                const std::size_t at = m ? text::utf16Length(std::string_view(h).substr(0, m->at)) : 0;
                const std::size_t length = m ? text::utf16Length(std::string_view(h).substr(m->at, m->length)) : 0;
                find(found == m.has_value() && (!found || (at == r.location && length == r.length)),
                     both + "flags " + std::to_string(flags) + " from " + std::to_string(fromUnit) + ": got "
                         + (m ? std::to_string(at) + "+" + std::to_string(length) : "nothing") + ", expected "
                         + (found ? std::to_string(r.location) + "+" + std::to_string(r.length) : "nothing"));
            }
            const NSComparisonResult plain = [a compare:b options:options(flags)];
            equal(text::equalFolded(h, n, flags) == (plain == NSOrderedSame), both + "flags " + std::to_string(flags));
            const NSComparisonResult order = [a compare:b options:options(flags) | NSNumericSearch];
            const int got = text::compareNumeric(h, n, flags);
            numeric(got == static_cast<int>(order), both + "flags " + std::to_string(flags) + ": got " + std::to_string(got) + ", expected " + std::to_string(order));
        }
    }
};

constexpr bool isSurrogate(char32_t c) { return c >= 0xD800 && c < 0xE000; }
}

TEST(everyCharacter) {
    OneText one;
    Tally space{"whitespace"};
    NSCharacterSet* const spaces = NSCharacterSet.whitespaceCharacterSet;
    NSCharacterSet* const all = NSCharacterSet.whitespaceAndNewlineCharacterSet;
    for (char32_t c = 1; c < 0x110000; ++c) {
        if (isSurrogate(c)) continue;
        @autoreleasepool {
            one.check({c});
            space(text::isWhitespace(c, text::TrimSet::Whitespace) == [spaces longCharacterIsMember:c]
                      && text::isWhitespace(c, text::TrimSet::WhitespaceAndNewlines) == [all longCharacterIsMember:c], shown(std::u32string{c}));
        }
    }
}

// Planes 4 to 13, 15 and 16 have no assigned characters but private ones.
TEST(everyCharacterBetweenOthers) {
    OneText one;
    TwoTexts two;
    for (char32_t c = 1; c < 0xE0200; ++c) {
        if (isSurrogate(c) || (c >= 0x34000 && c < 0xE0000) || (c >= 0x3500 && c < 0x4D00) || (c >= 0x4F00 && c < 0x9F00)
            || (c >= 0x17200 && c < 0x18A00) || (c >= 0x20100 && c < 0x2F700) || (c >= 0x30100 && c < 0x33400)) continue;
        @autoreleasepool {
            one.check({U'e', c, 0x301, c, U'Z'});
            one.check({0x915, 0x94D, c, 0x94D, 0x915, 0x200D, c});
            const std::string u = TextSamples::utf8({c});
            two.check({U'x', c, U'y'}, {c}, 0);
            two.check({U'E', c, 0x323, U'y'}, {U'e', c}, 0);
            two.check(TextSamples::utf32(text::upper(u)), TextSamples::utf32(text::lower(u)), 0);
        }
    }
}

TEST(randomTexts) {
    OneText one;
    TwoTexts two;
    for (int i = 0; i < 100000; ++i) {
        @autoreleasepool {
            TextSamples samples(static_cast<std::uint64_t>(i));
            const std::u32string s = samples.text();
            one.check(s);
            const std::u32string other = samples.like(s);
            const std::string u = TextSamples::utf8(s);
            std::size_t from = 0;
            if (!s.empty() && samples.below(4) == 0) from = TextSamples::utf8(s.substr(0, samples.below(static_cast<std::uint32_t>(s.size())))).size();
            two.check(s, other, from);
            two.check(s, samples.varied(s), 0);
        }
    }
    std::printf("  %d of %d matches of Foundation begin or end inside a character\n", two.splits, two.find.seen);
    CHECK(two.splits * 1000 < two.find.seen);
}

TEST(longNumbers) {
    TwoTexts two;
    const std::u32string texts[] = {U"track 7", U"Track 007", U"track 10", U"track 1\u0301", U"18446744073709551615", U"18446744073709551616",
        U"18446744073709551617", U"99999999999999999999999", U"0", U"00", U"", U"a1b2", U"a01b10", U"\u00E91", U"e\u030101", U"\uFF11", U"1"};
    for (const auto& a : texts) for (const auto& b : texts) two.check(a, b, 0);
}

// Titles with numbers in them, which Foundation searches in another way. The letters leave out what is in
// numbersThatDiffer.
TEST(numbersInTexts) {
    const std::u32string letters = U"abcdefgXYZ \u00E1\u00E9\u011B\u0161\u010D\u0159\u017E\u00FD\u00ED\u016F\u00E4\u00F6\u00FC\u00C9\u0160\u017D\u00F1\u00E7 -.,()/&'!#:\u2013\u2019\u201C\u0438\u0416\u03B1";
    Tally find{"find with numbers"};
    test::TextSamples samples(7);
    for (int i = 0; i < 50000; ++i) {
        @autoreleasepool {
            std::u32string hay;
            const std::size_t length = 3 + samples.below(14);
            while (hay.size() < length)
                hay += samples.below(2) ? U'0' + samples.below(10) : letters[samples.below(static_cast<std::uint32_t>(letters.size()))];
            std::string needle = TextSamples::utf8(hay.substr(samples.below(static_cast<std::uint32_t>(length)), 1 + samples.below(5)));
            if (samples.below(3) == 0) needle = text::upper(needle);
            if (samples.below(3) == 0) needle = text::fold(needle, text::FoldDiacritics);
            const std::string h = TextSamples::utf8(hay);
            for (const unsigned flags : {0u, 1u, 2u, 3u}) {
                const NSRange r = [@(h.c_str()) rangeOfString:@(needle.c_str()) options:options(flags)];
                const auto m = text::find(h, needle, flags);
                const std::size_t at = m ? text::utf16Length(std::string_view(h).substr(0, m->at)) : 0;
                const std::size_t size = m ? text::utf16Length(std::string_view(h).substr(m->at, m->length)) : 0;
                find((r.location != NSNotFound) == m.has_value() && (!m || (at == r.location && size == r.length)),
                     h + " | " + needle + " flags " + std::to_string(flags));
            }
        }
    }
}

// What ICU's collation finds and Text.cpp doesn't, or the reverse.
TEST(numbersThatDiffer) {
    struct Case { const char *hay, *needle; unsigned flags; bool foundation, ours; };
    const Case cases[] = {
        {"x\u00B2 \u010D", "2", text::FoldCase, true, false},            // superscript
        {"x\u0662\u010D", "2", 0, true, false},                         // Arabic digit
        {"x1\u0111", "1d", text::FoldCase, true, false},                 // letters with a stroke
        {"x1\u00F8", "1o", text::FoldCase, true, false},
        {"x1\u0439", "1\u0438", text::FoldCase, false, true},           // a letter of its own there
    };
    for (const Case& c : cases) {
        CHECK_EQ([@(c.hay) rangeOfString:@(c.needle) options:options(c.flags)].location != NSNotFound, c.foundation);
        CHECK_EQ(text::find(c.hay, c.needle, c.flags).has_value(), c.ours);
    }
}

TEST(oldEncodings) {
    for (int b = 0; b < 256; ++b) {
        const std::uint8_t byte = static_cast<std::uint8_t>(b);
        NSString* const latin = [[NSString alloc] initWithBytes:&byte length:1 encoding:NSISOLatin1StringEncoding];
        CHECK_EQ(text::fromLatin1({&byte, 1}), utf8Of(latin));
        NSString* const czech = [[NSString alloc] initWithBytes:&byte length:1 encoding:NSWindowsCP1250StringEncoding];
        CHECK_EQ(text::fromWindows1250({&byte, 1}), czech.length ? utf8Of(czech) : std::string("\uFFFD"));
    }
}
