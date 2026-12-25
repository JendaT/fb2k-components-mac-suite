#include "common/tests/Check.h"
#include "common/tests/TextSamples.h"
#include "common/Text.h"

using namespace jl;
using namespace jl::text;
using test::TextSamples;

namespace {
std::string bytes(std::initializer_list<int> values) {
    std::string s;
    for (const int v : values) s += static_cast<char>(v);
    return s;
}
std::string found(std::string_view haystack, std::string_view needle, unsigned flags = 0, std::size_t from = 0) {
    const auto m = text::find(haystack, needle, flags, from);
    return m ? std::to_string(m->at) + "+" + std::to_string(m->length) : "nothing";
}
std::string characters(std::string_view s) {
    std::string lengths;
    for (std::size_t at = 0; at < s.size();) {
        const std::size_t next = nextCharacter(s, at);
        CHECK_EQ(previousCharacter(s, next), at);
        if (next <= at) return lengths + "stuck";
        lengths += std::to_string(next - at) + " ";
        at = next;
    }
    return lengths;
}

struct Digest {
    std::uint64_t value = 0xCBF29CE484222325;
    void add(std::string_view s) {
        for (const char c : s) add(static_cast<unsigned char>(c));
        add(std::uint64_t{0x100});
    }
    void add(std::uint64_t n) { value = (value ^ n) * 0x100000001B3; }
};
}

TEST(validUtf8) {
    CHECK(isValidUtf8(""));
    CHECK(isValidUtf8("\u017Elu\u0165 \u6771 \U0001F600"));
    const std::string bad[] = {bytes({0x80}), bytes({0xC0, 0x80}), bytes({0xC1, 0xBF}), bytes({0xE0, 0x9F, 0xBF}), bytes({0xED, 0xA0, 0x80}),
        bytes({0xF0, 0x8F, 0xBF, 0xBF}), bytes({0xF4, 0x90, 0x80, 0x80}), bytes({0xF5, 0x80}), bytes({'a', 0xC3}), bytes({0xE2, 0x82}), bytes({0xFF})};
    for (const std::string& s : bad) {
        CHECK(!isValidUtf8(s));
        CHECK(!toUtf16(s));
        CHECK(isValidUtf8(replaceInvalidUtf8(s)));
    }
    CHECK(isValidUtf8(bytes({0xED, 0x9F, 0xBF})));
    CHECK(isValidUtf8(bytes({0xF4, 0x8F, 0xBF, 0xBF})));
}

TEST(replacesEachBadSequenceOnce) {
    CHECK_EQ(replaceInvalidUtf8("a" + bytes({0xE2, 0x82}) + "b"), "a\uFFFDb");
    CHECK_EQ(replaceInvalidUtf8(bytes({0xE2, 0x82, 0xE2, 0x82, 0xAC})), "\uFFFD\u20AC");
    CHECK_EQ(replaceInvalidUtf8(bytes({0xED, 0xA0, 0x80})), "\uFFFD\uFFFD\uFFFD");
    CHECK_EQ(replaceInvalidUtf8(bytes({0xF0, 0x9F, 0x98})), "\uFFFD");
    CHECK_EQ(replaceInvalidUtf8(bytes({0x80, 0x80})), "\uFFFD\uFFFD");
}

TEST(utf16) {
    CHECK(toUtf16("\U0001F600a") == std::u16string(u"\U0001F600a"));
    CHECK_EQ(fromUtf16(u"\u017E\U0001F600"), "\u017E\U0001F600");
    const char16_t lone[] = {0xD83D, u'a', 0xDE00, 0xD83D};
    CHECK_EQ(fromUtf16({lone, 4}), "\uFFFDa\uFFFD\uFFFD");
    CHECK_EQ(utf16Length("a\u017E\u6771\U0001F600"), 5);
    CHECK_EQ(byteOffsetOfUtf16("\u017E\U0001F600b", 1), 2);
    CHECK_EQ(byteOffsetOfUtf16("\u017E\U0001F600b", 2), 2);
    CHECK_EQ(byteOffsetOfUtf16("\u017E\U0001F600b", 3), 6);
    CHECK_EQ(byteOffsetOfUtf16("\u017E\U0001F600b", 99), 7);
    CHECK_EQ(prefixUtf16("\U0001F600", 1), "");
    CHECK_EQ(utf16Length("a" + bytes({0xE2, 0x82}) + "b"), 3);
}

TEST(composedCharacters) {
    CHECK_EQ(characters("abc"), "1 1 1 ");
    CHECK_EQ(characters("e\u0301x"), "3 1 ");
    CHECK_EQ(characters("\r\n"), "1 1 ");
    CHECK_EQ(characters("\U0001F468\u200D\U0001F469\u200D\U0001F466!"), "18 1 ");
    CHECK_EQ(characters("\U0001F44D\U0001F3FD\U0001F1E8\U0001F1FF\U0001F1F8\U0001F1F0"), "8 8 8 ");
    CHECK_EQ(characters("1\uFE0F\u20E3"), "7 ");
    CHECK_EQ(characters("\u1112\u1161\u11AB\uAC00"), "9 3 ");
    CHECK_EQ(characters("\u0915\u094D\u0937\u0915"), "9 3 ");
    CHECK_EQ(characters("\uF862abcde"), "7 1 ");
    CHECK_EQ(nextCharacter("", 0), 0);
    CHECK_EQ(nextCharacter("ab", 7), 2);
    CHECK_EQ(previousCharacter("ab", 7), 1);
    CHECK_EQ(previousCharacter("ab", 0), 0);
    CHECK_EQ(nextCharacter("\u017E", 1), 2);
}

TEST(brokenTextIsReadToItsEnd) {
    TextSamples random(3);
    for (int i = 0; i < 20000; ++i) {
        std::string s = TextSamples::utf8(random.text());
        for (int k = 0; k < 3 && !s.empty(); ++k) s[random.below(static_cast<std::uint32_t>(s.size()))] = static_cast<char>(random.below(256));
        for (std::size_t at = 0; at < s.size();) {
            const std::size_t next = nextCharacter(s, at);
            if (next <= at || next > s.size()) {
                CHECK(next > at && next <= s.size());
                break;
            }
            at = next;
        }
        for (std::size_t at = s.size(); at > 0;) {
            const std::size_t previous = previousCharacter(s, at);
            if (previous >= at) {
                CHECK(previous < at);
                break;
            }
            at = previous;
        }
        const std::string clean = replaceInvalidUtf8(s);
        CHECK(utf16Length(s) == utf16Length(clean));
        CHECK(fold(s, 7) == fold(clean, 7));
        CHECK(lower(s) == lower(clean));
        CHECK(normalize(s, Form::Composed) == normalize(clean, Form::Composed));
        CHECK(equalFolded(s, clean, 0));
        const std::size_t from = random.below(static_cast<std::uint32_t>(s.size() + 2));
        if (const auto m = text::find(s, clean.substr(0, 3), 3, from)) CHECK(m->at >= from && m->at + m->length <= s.size());
        CHECK(trim(s).size() <= s.size());
    }
}

TEST(normalization) {
    CHECK_EQ(normalize("e\u0301", Form::Composed), "\u00E9");
    CHECK_EQ(normalize("\u00E9", Form::Decomposed), "e\u0301");
    CHECK_EQ(normalize("\u212B", Form::Composed), "\u00C5");
    CHECK_EQ(normalize("q\u0307\u0323", Form::Composed), "q\u0323\u0307");
    CHECK_EQ(normalize("\u1112\u1161\u11AB", Form::Composed), "\uD55C");
    CHECK_EQ(normalize("\uD55C", Form::Decomposed), "\u1112\u1161\u11AB");
    CHECK_EQ(normalize("\u0301", Form::Composed), "\u0301");
}

// What Foundation gets wrong is kept: names on both sides have to stay the same.
TEST(normalizationDefects) {
    CHECK_EQ(normalize("\U00010437\u0308", Form::Composed), "\u04DF");
    CHECK_EQ(normalize("\u1107\u1176", Form::Composed), "\uBE60");
    CHECK_EQ(normalize("\u1100\u1161\u11A7", Form::Composed), "\uAC00");
    CHECK_EQ(normalize("\u1113\u1161", Form::Composed), "\uD7A4");
    // Half a surrogate pair in Foundation.
    CHECK_EQ(normalize("\u1113\u1164\u11AF", Form::Composed), "\uFFFD");
}

TEST(folding) {
    CHECK_EQ(fold("Bj\u00F6rk", 7), "bjork");
    CHECK_EQ(fold("Stra\u00DFe", 7), "strasse");
    CHECK_EQ(fold("\u0141\u00F3d\u017A \u00D8\u00C6\u0110", 7), "\u0142odz \u00F8\u00E6\u0111");
    CHECK_EQ(fold("\u0419 \u304C", 7), "\u0438 \u304C");
    CHECK_EQ(fold("\u0130", FoldCase), "i\u0307");
    CHECK_EQ(fold("\u13A0\u1C80", FoldCase), "\uAB70\u1C80");
    CHECK_EQ(fold("\uFB01\u03C2", FoldCase), "fi\u03C3");
    CHECK_EQ(fold("\uFF21\uFF76", FoldWidth), "A\u30AB");
    CHECK_EQ(fold("E\u0301\u0323X", FoldDiacritics), "EX");
    CHECK_EQ(fold("E\u0301", FoldCase), "e\u0301");
    CHECK_EQ(fold("ABC", 0), "ABC");
    CHECK_EQ(fold("ABC", FoldDiacritics), "ABC");
}

TEST(upperAndLower) {
    CHECK_EQ(lower("P\u0158\u00CDLI\u0160 ABC"), "p\u0159\u00EDli\u0161 abc");
    CHECK_EQ(upper("stra\u00DFe \uFB03"), "STRASSE FFI");
    CHECK_EQ(lower("\u039F\u0394\u039F\u03A3 \u03A3\u0391"), "\u03BF\u03B4\u03BF\u03C2 \u03C3\u03B1");
    CHECK_EQ(lower("\u0130"), "i\u0307");
    CHECK_EQ(lower("ABC"), "abc");
    CHECK_EQ(upper("abc1"), "ABC1");
}

TEST(finding) {
    CHECK_EQ(found("hello", "l"), "2+1");
    CHECK_EQ(found("hello", "l", 0, 3), "3+1");
    CHECK_EQ(found("hello", "L"), "nothing");
    CHECK_EQ(found("Hello", "hE", FoldCase), "0+2");
    CHECK_EQ(found("hello", ""), "nothing");
    CHECK_EQ(found("", "a"), "nothing");
    CHECK_EQ(found("abc", "a", 0, 3), "nothing");
    CHECK_EQ(found("abc", "abcd"), "nothing");
    CHECK_EQ(found("a/\u0301b", "/"), "nothing");
    CHECK_EQ(found("a/\u0301b", "/", FoldDiacritics), "1+3");
    CHECK_EQ(found("x\u00E9y", "e\u0301"), "1+2");
    CHECK_EQ(found("xe\u0301y", "\u00E9"), "1+3");
    CHECK_EQ(found("Stra\u00DFe", "SS", FoldCase), "4+2");
    CHECK_EQ(found("Stra\u00DFe", "S\u00DF", FoldCase), "nothing");
    CHECK_EQ(found("\u017Dlut\u00FD k\u016F\u0148", "KUN", FoldCase | FoldDiacritics), "8+5");
    CHECK_EQ(found("\U0001F468\u200D\U0001F469", "\U0001F468"), "0+4");          // before a joiner, as in Foundation
    CHECK_EQ(found("\u017Ea\u017Ea", "\u017E", 0, 1), "3+2");
}

TEST(findingNumbers) {
    CHECK_EQ(found("Caf\u00E9 1999 \u00E9", "1999"), "6+4");
    CHECK_EQ(found("7 caf\u00E9s", "7 CAFES", FoldCase), "0+8");
    CHECK_EQ(found("7 caf\u00E9s", "7 cafes", FoldDiacritics), "nothing");
    CHECK_EQ(found("7 caf\u00E9s", "7 cafe", FoldCase), "0+7");
    CHECK_EQ(found("Caf\u00E9 (90\u2019s Mix)", "90's mix", FoldCase), "7+10");
    CHECK_EQ(found("Caf\u00E9 (90's Mix)", "90\u2019s Mix", FoldCase), "7+8");
    CHECK_EQ(found("Caf\u00E9 (90\u2019s Mix)", "90's Mix"), "nothing");
    CHECK_EQ(found("Caf\u00E9 (7\u201D Mix)", "7\" Mix", FoldCase), "7+8");
    CHECK_EQ(found("Jos\u00E9 (2011\u00A0Remaster)", "2011 Remaster", FoldCase), "7+14");
    CHECK_EQ(found("\u00E9 2011\u00ADRemaster", "2011Remaster", FoldCase), "3+14");
    CHECK_EQ(found("\u00E9 2011\u200BRemaster", "2011Remaster", FoldCase), "3+15");
    CHECK_EQ(found("\u00E9 1\u2026", "1...", FoldCase), "3+4");
    CHECK_EQ(found("\u00E9 1\u2026", "1.", FoldCase), "nothing");              // ends inside a character
    CHECK_EQ(found("\u00E9 1\u00E6 1\u0142 1\u00BA 1\u2122", "1TM", FoldCase), "15+4");
    CHECK_EQ(found("\u00E9 1\u00E6", "1ae", FoldCase), "3+3");
    CHECK_EQ(found("\u00E9 1\u0142", "1l", FoldCase), "3+3");
    CHECK_EQ(found("\u00E9 1\u00BA", "1o", FoldCase), "3+3");
    CHECK_EQ(found("\u00E9 1\u0439", "1\u0438", FoldCase), "nothing");         // a letter of its own
    CHECK_EQ(found("\u00E9 1\u0439", "1\u0418\u0306", FoldCase), "3+3");
    CHECK_EQ(found("\u00E9 90s", "90's", FoldCase), "nothing");
    CHECK_EQ(found("x\u0903y", "\u0903", FoldCase), "nothing");
}

TEST(comparing) {
    CHECK(equalFolded("\u00E9", "e\u0301", 0));
    CHECK(!equalFolded("\u00C9", "e\u0301", 0));
    CHECK(equalFolded("\u00C9", "e\u0301", FoldCase));
    CHECK(equalFolded("\u00C9X", "ex", FoldCase | FoldDiacritics));
    CHECK(equalFolded("abc", "ABC", FoldCase));
    CHECK(!equalFolded("abc", "ABC", 0));
    CHECK(!equalFolded("abc", "ab", FoldCase));
    CHECK(equalFolded("", "", 0));
    CHECK_EQ(compareNumeric("track 9", "track 10", 0), -1);
    CHECK_EQ(compareNumeric("track 010", "track 10", 0), 0);
    CHECK_EQ(compareNumeric("Track 2", "track 1", FoldCase), 1);
    CHECK_EQ(compareNumeric("a", "ab", 0), -1);
}

TEST(trimming) {
    CHECK_EQ(trim(" \t\n a b \u00A0\u3000\r\n"), "a b");
    CHECK_EQ(trim("\n a \n", TrimSet::Whitespace), "\n a \n");
    CHECK_EQ(trim("\u00A0 a\v\f", TrimSet::Ascii), "\u00A0 a");
    CHECK_EQ(trim("  "), "");
    CHECK_EQ(trim(""), "");
}

TEST(ascii) {
    CHECK_EQ(lowerAscii("AZ[\u00C9"), "az[\u00C9");
    CHECK(equalsAsciiCase("HTTP", "http"));
    CHECK(!equalsAsciiCase("HTTP", "https"));
    CHECK(startsWithAsciiCase("HTTPS://", "https:"));
    CHECK(!startsWithAsciiCase("ht", "https:"));
}

TEST(pieces) {
    CHECK((split("a,,b,", ",") == std::vector<std::string_view>{"a", "", "b", ""}));
    CHECK((split("", ",") == std::vector<std::string_view>{""}));
    CHECK((split("ab", "") == std::vector<std::string_view>{"ab"}));
    const std::vector<std::string> parts = {"a", "", "b"};
    CHECK_EQ(join(parts, "::"), "a::::b");
    CHECK_EQ(join({}, ","), "");
    CHECK_EQ(replaceAll("aaa", "aa", "b"), "ba");
    CHECK_EQ(replaceAll("abc", "", "x"), "abc");
    CHECK_EQ(counted(1, "track", "tracks"), "1 track");
    CHECK_EQ(counted(0, "track", "tracks"), "0 tracks");
    CHECK_EQ(counted(-1, "track", "tracks"), "-1 tracks");
}

TEST(oldEncodings) {
    const std::uint8_t text[] = {'a', 0x9E, 0xE9, 0x81};
    CHECK_EQ(fromWindows1250(text), "a\u017E\u00E9\uFFFD");
    CHECK_EQ(fromLatin1(text), "a\u009E\u00E9\u0081");
}

// The digests were recorded on the Mac, where TextFoundationTests compares the same texts with Foundation.
TEST(sameOnEveryPlatform) {
    Digest every;
    for (char32_t c = 1; c < 0x110000; ++c) {
        if (c >= 0xD800 && c < 0xE000) continue;
        const std::string s = TextSamples::utf8({c});
        every.add(fold(s, 7));
        every.add(fold(s, FoldCase));
        every.add(lower(s));
        every.add(upper(s));
        every.add(normalize(s, Form::Composed));
        every.add(normalize(s, Form::Decomposed));
        every.add(std::uint64_t{isWhitespace(c, TrimSet::Whitespace)} * 2 + isWhitespace(c, TrimSet::WhitespaceAndNewlines));
    }
    CHECK_EQ(every.value, 0x19AF370ACDDFE799);

    Digest random;
    for (int i = 0; i < 100000; ++i) {
        TextSamples samples(static_cast<std::uint64_t>(i));
        const std::u32string s = samples.text();
        const std::string a = TextSamples::utf8(s), b = TextSamples::utf8(samples.like(s));
        for (unsigned flags = 0; flags < 8; ++flags) {
            random.add(fold(a, flags));
            const auto m = text::find(a, b, flags);
            random.add(m ? m->at * 1000 + m->length : 999);
            random.add(static_cast<std::uint64_t>(compareNumeric(a, b, flags) + 1));
            random.add(std::uint64_t{equalFolded(a, b, flags)});
        }
        random.add(lower(a));
        random.add(upper(a));
        random.add(normalize(a, Form::Composed));
        random.add(normalize(a, Form::Decomposed));
        for (std::size_t at = 0; at < a.size(); at = nextCharacter(a, at)) random.add(at);
        for (std::size_t at = a.size(); at > 0; at = previousCharacter(a, at)) random.add(at);
    }
    CHECK_EQ(random.value, 0x2CE33C3FCA5FBD8F);

    Digest marksAndNumbers;
    for (int i = 0; i < 30000; ++i) {
        TextSamples samples(static_cast<std::uint64_t>(i));
        const std::u32string s = samples.longClusters();
        const std::string a = TextSamples::utf8(s), b = TextSamples::utf8(samples.likeClusters(s));
        for (unsigned flags = 0; flags < 8; ++flags) {
            marksAndNumbers.add(fold(a, flags));
            const auto m = text::find(a, b, flags);
            marksAndNumbers.add(m ? m->at * 1000 + m->length : 999);
            marksAndNumbers.add(static_cast<std::uint64_t>(compareNumeric(a, b, flags) + 1));
        }
        const auto [hay, needle] = TextSamples(static_cast<std::uint64_t>(i)).numbered();
        const auto m = text::find(TextSamples::utf8(hay), TextSamples::utf8(needle), FoldCase);
        marksAndNumbers.add(m ? m->at * 1000 + m->length : 999);
    }
    CHECK_EQ(marksAndNumbers.value, 0x22631A7064A90EA7);
}

TEST(decodedAsNSStringDoes) {
    const auto decoded = [](std::string_view s) { return text::decodeLikeNSString(s).value_or("(nothing)"); };
    CHECK_EQ(decoded(""), "");
    CHECK_EQ(decoded("Ji\u0159\u00ED"), "Ji\u0159\u00ED");
    CHECK_EQ(decoded("\uFEFFa\uFEFF"), "a\uFEFF");
    CHECK_EQ(decoded("\uFEFF\uFEFFa"), "\uFEFFa");
    CHECK_EQ(decoded("\xA9 1999"), "\uFFFD 1999");
    CHECK_EQ(decoded("\uFEFF\u00E9\xA9"), "\u00E9\uFFFD");
    CHECK_EQ(decoded("\u00A9"), "\u00A9");
    for (const char* bad : {"\xE9", "a\xAE", "\xA9\xE9", "\xC3", "\xED\xA0\x80"}) CHECK_EQ(decoded(bad), "(nothing)");
}

namespace {
std::vector<std::pair<std::size_t, std::size_t>> pairs(const std::vector<text::Match>& matches) {
    std::vector<std::pair<std::size_t, std::size_t>> out;
    for (const text::Match& m : matches) out.emplace_back(m.at, m.length);
    return out;
}
std::vector<std::pair<std::size_t, std::size_t>> oneByOne(std::string_view s, std::string_view needle, unsigned flags) {
    std::vector<std::pair<std::size_t, std::size_t>> out;
    for (std::size_t from = 0; const auto m = text::find(s, needle, flags, from); from = m->at + m->length) {
        if (m->length == 0) break;
        out.emplace_back(m->at, m->length);
    }
    return out;
}
}

TEST(allMatches) {
    CHECK(text::findAll("abc", "", 0).empty() && text::findAll("", "a", 0).empty());
    CHECK_EQ(text::findAll("aaaa", "aa", 0).size(), 2u);
    CHECK_EQ(text::findAll("aAaA", "a", 0).size(), 2u);
    CHECK_EQ(text::findAll("aAa\u00E1", "a", text::FoldCase).size(), 3u);
    CHECK_EQ(text::findAll("aAa\u00E1", "a", text::FoldCase | text::FoldDiacritics).size(), 4u);
    int found = 0;
    for (std::uint64_t i = 0; i < 20000; ++i) {
        test::TextSamples samples(i);
        const std::u32string hay = samples.text() + samples.text() + samples.text();
        const std::string s = test::TextSamples::utf8(hay);
        const std::string needle = hay.empty() ? "1" : test::TextSamples::utf8(hay.substr(samples.below(static_cast<std::uint32_t>(hay.size())), 1 + samples.below(2)));
        const std::string repeated = s + needle + s + needle;
        for (unsigned flags = 0; flags < 8; ++flags) {
            const auto all = pairs(text::findAll(repeated, needle, flags));
            found += static_cast<int>(all.size());
            if (all != oneByOne(repeated, needle, flags)) CHECK_EQ(test::TextSamples::utf8(hay) + " | " + needle + " | " + std::to_string(flags), "the same matches");
        }
    }
    CHECK(found > 100000);
}

TEST(replacingLikeNSString) {
    CHECK_EQ(text::replaceLikeNSString("a\u2019b\u2019\u0301c", "\u2019", "'"), "a'b\u2019\u0301c");   // the marked one stays
    CHECK_EQ(text::replaceLikeNSString("a&amp;amp;b", "&amp;", "&"), "a&amp;b");
    CHECK_EQ(text::replaceLikeNSString("A\u00E1a", "a", "", text::FoldCase | text::FoldDiacritics), "");
    CHECK_EQ(text::replaceLikeNSString("\u00E9", "", "x"), "\u00E9");
    // Read once: with a search from the start for each of them this takes minutes.
    std::string s;
    for (int i = 0; i < 100000; ++i) s += "\u00E9'1";
    CHECK_EQ(text::replaceLikeNSString(s, "'", "").size(), 300000u);
    CHECK_EQ(text::replaceLikeNSString(s, "1", "", text::FoldCase).size(), 300000u);
}
