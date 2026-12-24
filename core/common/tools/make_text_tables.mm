// Writes core/common/TextTables.cpp from what Foundation, CoreFoundation and ICU on this Mac say about each
// character. The set and mapping functions of CoreFoundation used here are exported but not in its headers.
//
//   clang++ -std=c++20 -fobjc-arc -I core core/common/tools/make_text_tables.mm -framework Foundation -o <program>
//   <program> > core/common/TextTables.cpp
//
// A newer macOS may change results, and with them keys that components have stored.

#import <Foundation/Foundation.h>
#include <algorithm>
#include <array>
#include <cstdio>
#include <cstdlib>
#include <dlfcn.h>
#include <map>
#include <set>
#include <tuple>
#include "common/TextTables.h"

using namespace jl::text::tables;

// Values from CFUniChar.h and ICU's uchar.h.
enum CFSet : uint32_t {
    LetterSet = 5, LowercaseSet = 6, UppercaseSet = 7, NonBaseSet = 8, DecomposableSet = 9,
    HasLowercaseSet = 103, HasCaseFoldingSet = 106, CaseIgnorableSet = 109, GraphemeExtendSet = 110
};
enum CFCase : uint32_t { ToLower = 0, ToUpper = 1, ToFold = 3 };
enum { UGraphemeExtend = 11, UEmojiModifier = 59, UExtendedPictographic = 64, UGraphemeClusterBreak = 0x1012 };
enum { Common = 0, Bengali = 4, Devanagari = 10, Gujarati = 15 };
enum { UBreakSpacingMark = 10, UBreakPrepend = 11 };

extern "C" {
bool CFUniCharIsMemberOf(UTF32Char c, uint32_t set);
const void* CFUniCharGetUnicodePropertyDataForPlane(uint32_t type, uint32_t plane);
CFIndex CFUniCharMapCaseTo(UTF32Char c, UTF16Char* out, CFIndex size, uint32_t type, uint32_t flags, const uint8_t* language);
CFIndex CFUniCharDecomposeCharacter(UTF32Char c, UTF32Char* out, CFIndex size);
CFIndex CFUniCharCompatibilityDecompose(UTF32Char* text, CFIndex length, CFIndex size);
bool CFUniCharPrecompose(const UTF16Char* text, CFIndex length, CFIndex* consumed, UTF16Char* out, CFIndex size, CFIndex* filled);
}

namespace {
using Text32 = std::u32string;

[[noreturn]] void fail(const char* what, unsigned at) {
    std::fprintf(stderr, "%s at U+%04X\n", what, at);
    std::exit(1);
}
bool isSurrogate(char32_t c) { return c >= 0xD800 && c < 0xE000; }
char32_t squeezed(char32_t c) { return c >= kGapEnd ? c - kGapEnd + kGapStart : c; }

std::vector<UTF16Char> units(const Text32& s) {
    std::vector<UTF16Char> out;
    for (char32_t c : s) {
        if (c > 0xFFFF) {
            out.push_back(UTF16Char(0xD7C0 + (c >> 10)));
            out.push_back(UTF16Char(0xDC00 + (c & 0x3FF)));
        } else out.push_back(UTF16Char(c));
    }
    return out;
}
Text32 characters(const UTF16Char* p, CFIndex n) {
    Text32 out;
    for (CFIndex i = 0; i < n; ++i) {
        if (CFStringIsSurrogateHighCharacter(p[i]) && i + 1 < n) {
            out += char32_t(CFStringGetLongCharacterForSurrogatePair(p[i], p[i + 1]));
            ++i;
        } else out += char32_t(p[i]);
    }
    return out;
}
unsigned combiningClass(char32_t c) {
    const auto* data = static_cast<const uint8_t*>(CFUniCharGetUnicodePropertyDataForPlane(0, c >> 16));
    if (!data) return 0;
    const unsigned block = data[(c >> 8) & 0xFF];
    return block ? data[256 + (block - 1) * 256 + (c & 0xFF)] : 0;
}
Text32 caseMapped(char32_t c, CFCase type) {
    UTF16Char out[8];
    return characters(out, CFUniCharMapCaseTo(c, out, 8, type, 0, nullptr));
}
Text32 decomposed(char32_t c) {
    UTF32Char out[16];
    const CFIndex n = CFUniCharDecomposeCharacter(c, out, 16);
    return Text32(reinterpret_cast<char32_t*>(out), size_t(n));
}
// 0 if the two don't compose.
char32_t composed(char32_t base, char32_t mark) {
    if ((base > 0xFFFF) != (mark > 0xFFFF)) return 0;      // Foundation cuts such a base to 16 bits: see compose()
    const auto in = units({base, mark});
    UTF16Char out[8];
    CFIndex used = 0, filled = 0;
    CFUniCharPrecompose(in.data(), CFIndex(in.size()), &used, out, 8, &filled);
    const Text32 got = characters(out, filled);
    return got.size() == 1 ? got[0] : 0;
}

bool staysComposed(char32_t c) {
    const auto in = units({c});
    NSString* s = [[NSString alloc] initWithCharacters:in.data() length:in.size()];
    return [s.precomposedStringWithCanonicalMapping isEqualToString:s];
}

// What the collation of ICU takes for equal when only its first level counts, which leaves out case, marks and width.
class Letters {
public:
    explicit Letters(void* icu) {
        const auto open = reinterpret_cast<void* (*)(const char*, int*)>(dlsym(icu, "ucol_open"));
        const auto setStrength = reinterpret_cast<void (*)(void*, int)>(dlsym(icu, "ucol_setStrength"));
        key_ = reinterpret_cast<int32_t (*)(void*, const UTF16Char*, int32_t, uint8_t*, int32_t)>(dlsym(icu, "ucol_getSortKey"));
        if (!open || !setStrength || !key_) fail("ICU's collation is missing", 0);
        int error = 0;
        collator_ = open("root@collation=search", &error);
        if (error > 0) fail("ICU's collation doesn't open", 0);
        setStrength(collator_, 0);
        // The first character of each key, if possible one that has no simpler form. That of a radical is
        // the ideograph.
        std::set<std::string> settled;
        for (char32_t c = 1; c < kLimit; ++c) {
            if (isSurrogate(c) || (c >= 0xE000 && c < 0xF900) || (c >= kGapStart && c < kGapEnd)) continue;
            const std::string k = key({c});
            if (k.empty() || settled.contains(k)) continue;
            const bool isFolded = folded({c}) == Text32{c} && !(c >= 0x2E80 && c < 0x2FE0) && (isKana(c) || compatible(c) == Text32{c});
            if (isFolded) settled.insert(k);
            if (isFolded || !first_.contains(k)) first_[k] = c;
        }
        for (char32_t a = 'a'; a <= 'z'; ++a) for (char32_t b = 'a'; b <= 'z'; ++b) two_.emplace(key({a, b}), Text32{a, b});
    }
    bool isIgnored(char32_t c) const { return key({c}).empty(); }
    Text32 of(char32_t c) const {
        const std::string k = key({c});
        const char32_t first = first_.at(k);
        if (const auto it = two_.find(k); it != two_.end()) return it->second;
        if (first < 0x80) return {first};
        for (char32_t whole : {first, c}) {
            Text32 parts;
            for (char32_t part : folded(compatible(whole))) if (!isIgnored(part)) parts += first_.at(key({part}));
            if (parts.size() > 1 && key(parts) == k) return parts;
        }
        return {first};
    }
    static Text32 folded(const Text32& s) {
        return characters([string(s) stringByFoldingWithOptions:NSCaseInsensitiveSearch | NSDiacriticInsensitiveSearch
                                                                   | NSWidthInsensitiveSearch locale:nil]);
    }

private:
    static NSString* string(const Text32& s) {
        const auto in = units(s);
        return [[NSString alloc] initWithCharacters:in.data() length:in.size()];
    }
    static Text32 characters(NSString* s) {
        std::vector<UTF16Char> out(s.length);
        [s getCharacters:out.data() range:NSMakeRange(0, s.length)];
        return ::characters(out.data(), CFIndex(out.size()));
    }
    static bool isKana(char32_t c) { return c >= 0x3040 && c < 0x3100; }       // the voiced ones have no simpler one
    static Text32 compatible(char32_t c) { return characters(string({c}).decomposedStringWithCompatibilityMapping); }
    std::string key(const Text32& s) const {
        const auto in = units(s);
        uint8_t out[512];
        const int32_t n = key_(collator_, in.data(), int32_t(in.size()), out, sizeof out);
        if (n < 1 || n > int32_t(sizeof out)) fail("a sort key doesn't fit", s[0]);
        return {reinterpret_cast<char*>(out), size_t(n - 1)};
    }
    void* collator_;
    int32_t (*key_)(void*, const UTF16Char*, int32_t, uint8_t*, int32_t);
    std::map<std::string, char32_t> first_;
    std::map<std::string, Text32> two_;
};

struct Sequences {
    Text32 all;
    size_t add(const Text32& s) {
        size_t at = all.find(s);
        if (at == Text32::npos) {
            at = all.size();
            all += s;
        }
        return at;
    }
};

template <class T> struct TwoStages {
    std::vector<size_t> numbers;
    std::vector<T> blocks;
    TwoStages(const std::vector<T>& values, unsigned shift) {
        std::map<std::vector<T>, size_t> known;
        const size_t size = size_t(1) << shift;
        for (size_t i = 0; i < values.size(); i += size) {
            const std::vector<T> block(values.begin() + long(i), values.begin() + long(i + size));
            const auto [it, isNew] = known.emplace(block, known.size());
            if (isNew) blocks.insert(blocks.end(), block.begin(), block.end());
            numbers.push_back(it->second);
        }
        if (known.size() > 256) fail("too many blocks for a byte", 0);
    }
};

size_t total = 0;
template <class C> void print(const char* type, size_t size, const char* name, const C& values) {
    std::printf("const %s %s[%zu] = {\n", type, name, size_t(std::size(values)));
    std::string line;
    for (auto v : values) {
        char number[16];
        std::snprintf(number, sizeof number, uint32_t(v) < 10 ? "%u," : "0x%X,", uint32_t(v));
        if (line.size() + std::strlen(number) > 116) {
            std::printf("    %s\n", line.c_str());
            line.clear();
        }
        line += number;
    }
    std::printf("    %s\n};\n", line.c_str());
    total += std::size(values) * size;
}
void printOdd(const char* name, const std::vector<OddMapping>& values) {
    std::printf("static const OddMapping %sData[] = {\n", name);
    for (const auto& v : values) std::printf("    {0x%X, %u, %u},\n", unsigned(v.from), v.at, v.length);
    std::printf("};\nconst std::span<const OddMapping> %s = %sData;\n", name, name);
    total += values.size() * sizeof(OddMapping);
}
}

int main() {
    @autoreleasepool {
        void* icu = dlopen("/usr/lib/libicucore.dylib", RTLD_LAZY);
        const auto has = reinterpret_cast<int8_t (*)(int32_t, int)>(dlsym(icu, "u_hasBinaryProperty"));
        const auto valueOf = reinterpret_cast<int32_t (*)(int32_t, int)>(dlsym(icu, "u_getIntPropertyValue"));
        const auto version = reinterpret_cast<void (*)(uint8_t*)>(dlsym(icu, "u_getUnicodeVersion"));
        const auto isDigit = reinterpret_cast<int8_t (*)(int32_t)>(dlsym(icu, "u_isdigit"));
        const auto scriptOf = reinterpret_cast<int32_t (*)(int32_t, int*)>(dlsym(icu, "uscript_getScript"));
        if (!has || !valueOf || !version || !isDigit || !scriptOf) fail("ICU is missing", 0);
        uint8_t unicode[4];
        version(unicode);

        NSCharacterSet* spaces = NSCharacterSet.whitespaceCharacterSet;
        NSCharacterSet* spacesAndNewlines = NSCharacterSet.whitespaceAndNewlineCharacterSet;
        Sequences sequences;
        std::vector<OddMapping> oddLower, oddUpper, oddFold;
        using Key = std::tuple<int32_t, int32_t, int32_t, uint16_t, uint8_t>;
        std::map<Key, uint8_t> known{{Key{}, 0}};
        std::vector<Key> entries{Key{}};
        std::vector<uint8_t> entryOf(kGapStart + (kLimit - kGapEnd));
        std::vector<uint16_t> decompositionOf(entryOf.size());
        std::set<char32_t> bases, marks;
        std::vector<SearchRange> searchRanges;

        // A distance that few characters share goes to the table of odd mappings, so that an entry's number fits a byte.
        std::map<std::pair<CFCase, int32_t>, int> uses;
        for (char32_t c = 0; c < 0x110000; ++c) {
            if (isSurrogate(c)) continue;
            for (CFCase type : {ToLower, ToUpper, ToFold}) {
                const Text32 to = caseMapped(c, type);
                if (to.size() == 1) ++uses[{type, int32_t(to[0]) - int32_t(c)}];
            }
        }

        for (char32_t c = 0; c < 0x110000; ++c) {
            if (isSurrogate(c)) continue;
            uint16_t p = 0;
            const auto mapping = [&](CFCase type, Property isOdd, std::vector<OddMapping>& oddOnes) -> int32_t {
                const Text32 to = caseMapped(c, type);
                if (to.empty()) fail("a character vanishes", c);
                const int32_t distance = int32_t(to[0]) - int32_t(c);
                if (to.size() == 1 && uses[{type, distance}] > 3) return distance;
                oddOnes.push_back({c, uint16_t(sequences.add(to)), uint16_t(to.size())});
                p |= isOdd;
                return 0;
            };
            if (CFUniCharIsMemberOf(c, HasLowercaseSet) || CFUniCharIsMemberOf(c, HasCaseFoldingSet)) p |= HasFold;
            const int32_t lower = mapping(ToLower, OddLower, oddLower);
            const int32_t upper = mapping(ToUpper, OddUpper, oddUpper);
            const int32_t fold = p & HasFold ? mapping(ToFold, OddFold, oddFold) : 0;
            const bool isDecomposable = CFUniCharIsMemberOf(c, DecomposableSet);
            if (isDecomposable) p |= Decomposable;
            if (CFUniCharIsMemberOf(c, GraphemeExtendSet)) p |= GraphemeExtend;
            if (CFUniCharIsMemberOf(c, NonBaseSet)) p |= NonBase;
            if (CFUniCharIsMemberOf(c, LetterSet)) p |= Letter;
            if (CFUniCharIsMemberOf(c, LowercaseSet) || CFUniCharIsMemberOf(c, UppercaseSet)) p |= Cased;
            if (CFUniCharIsMemberOf(c, CaseIgnorableSet)) p |= CaseIgnorable;
            if (has(int32_t(c), UExtendedPictographic)) p |= Pictographic;
            if (has(int32_t(c), UGraphemeExtend) || has(int32_t(c), UEmojiModifier)) p |= EmojiExtend;
            if (valueOf(int32_t(c), UGraphemeClusterBreak) == UBreakSpacingMark) p |= SpacingMark;
            if (valueOf(int32_t(c), UGraphemeClusterBreak) == UBreakPrepend) p |= Prepend;
            if ([spaces longCharacterIsMember:c]) p |= Space;
            if ([spacesAndNewlines longCharacterIsMember:c]) p |= SpaceOrNewline;

            int error = 0;
            const int32_t script = scriptOf(int32_t(c), &error);
            const bool isCollated = isDigit(int32_t(c)) || script == Devanagari || script == Bengali || script == Gujarati;
            if (isCollated || script == Common) {
                if (!searchRanges.empty() && searchRanges.back().last + 1 == c && searchRanges.back().isCollated == isCollated)
                    searchRanges.back().last = c;
                else searchRanges.push_back({c, c, isCollated});
            }
            const Key key{lower, upper, fold, p, uint8_t(combiningClass(c))};
            if ((c >= kGapStart && c < kGapEnd) || c >= kLimit) {
                if (key != Key{}) fail("a character in the gap has properties", c);
                continue;
            }
            const auto [it, isNew] = known.emplace(key, uint8_t(entries.size()));
            if (isNew) entries.push_back(key);
            if (entries.size() > 256) fail("too many entries for a byte", c);
            entryOf[squeezed(c)] = it->second;

            if (!isDecomposable || (c >= 0xAC00 && c <= 0xD7A3)) continue;
            const Text32 to = decomposed(c);
            const size_t at = sequences.add(to);
            if (to.empty() || to.size() > 4 || at >= 1 << 14) fail("a decomposition doesn't fit", c);
            decompositionOf[squeezed(c)] = uint16_t(at * 4 + to.size() - 1);
            if (at == 0 && to.size() == 1) fail("an offset means nothing", c);
            // What composes to c can only be its last character and the composed form of those before it.
            if (to.size() > 1) {
                marks.insert(to.back());
                bases.insert(to[0]);
                bases.insert(c);
            }
        }

        // Some vowels of Kirat Rai compose only when Foundation has taken them apart itself.
        std::map<std::pair<char32_t, char32_t>, char32_t> vowels;
        for (char32_t c : bases) {
            if (!CFUniCharIsMemberOf(c, DecomposableSet) || c < 0x10000) continue;
            const Text32 parts = decomposed(c);
            char32_t whole = parts[0];
            for (size_t i = 1; i < parts.size(); ++i) {
                const Text32 upTo = parts.substr(0, i + 1);
                for (char32_t other : bases)
                    if (CFUniCharIsMemberOf(other, DecomposableSet) && decomposed(other) == upTo && staysComposed(other)
                        && !composed(whole, parts[i])) vowels[{whole, parts[i]}] = other;
                if (vowels.contains({whole, parts[i]})) whole = vowels[{whole, parts[i]}];
            }
        }

        std::vector<Pair> pairs;
        std::vector<WidePair> widePairs;
        for (char32_t mark : marks) {
            for (char32_t base : bases) {
                char32_t c = composed(base, mark);
                if (const auto it = vowels.find({base, mark}); !c && it != vowels.end()) c = it->second;
                if (!c) continue;
                if (c > 0xFFFF || base > 0xFFFF || mark > 0xFFFF) widePairs.push_back({mark, base, c});
                else pairs.push_back({char16_t(mark), char16_t(base), char16_t(c)});
            }
        }

        const Letters letters(icu);
        std::vector<CharacterRange> ignored;
        std::vector<OddMapping> sameLetters;
        for (char32_t c = 1; c < kLimit; ++c) {
            if (isSurrogate(c) || (c >= 0xE000 && c < 0xF900) || (c >= kGapStart && c < kGapEnd)) continue;
            if (letters.isIgnored(c)) {
                if (!ignored.empty() && ignored.back().last + 1 == c) ignored.back().last = c;
                else ignored.push_back({c, c});
                continue;
            }
            if (c >= kSameLettersEnd) continue;
            const Text32 to = letters.of(c), folded = Letters::folded({c});
            // Text.cpp takes apart what still has a mark after folding.
            if (to == folded && !std::any_of(folded.begin(), folded.end(), [](char32_t f) { return CFUniCharIsMemberOf(f, DecomposableSet); })) continue;
            if (c < 0x80) fail("an ASCII character stands for another", c);
            sameLetters.push_back({c, uint16_t(sequences.add(to)), uint16_t(to.size())});
        }
        if (sequences.all.size() > 0xFFFF) fail("the sequences are too long", 0);

        std::array<char16_t, 0xF0> narrow;
        for (unsigned i = 0; i < narrow.size(); ++i) {
            UTF32Char c = 0xFF00 + i;
            CFUniCharCompatibilityDecompose(&c, 1, 1);
            narrow[i] = char16_t(c);
        }
        std::array<char16_t, 0x80> windows1250;
        for (unsigned i = 0; i < windows1250.size(); ++i) {
            const uint8_t byte = uint8_t(0x80 + i);
            NSString* s = [[NSString alloc] initWithBytes:&byte length:1 encoding:NSWindowsCP1250StringEncoding];
            windows1250[i] = s.length == 1 ? [s characterAtIndex:0] : 0xFFFD;
        }

        const NSOperatingSystemVersion os = NSProcessInfo.processInfo.operatingSystemVersion;
        std::printf("// macOS %ld.%ld.%ld, Unicode %d.%d. Written by tools/make_text_tables.mm: don't edit.\n",
                    long(os.majorVersion), long(os.minorVersion), long(os.patchVersion), unicode[0], unicode[1]);
        std::printf("#include \"common/TextTables.h\"\nJL_BEGIN\nnamespace text::tables {\n");
        const TwoStages<uint8_t> entry(entryOf, kEntryShift);
        const TwoStages<uint16_t> decomposition(decompositionOf, kDecompositionShift);
        print("std::uint8_t", 1, "kEntryBlock", entry.numbers);
        print("std::uint8_t", 1, "kEntryNumber", entry.blocks);
        std::printf("const Entry kEntries[%zu] = {\n", entries.size());
        for (const auto& [lower, upper, fold, p, combining] : entries)
            std::printf("    {%d, %d, %d, 0x%X, %u},\n", lower, upper, fold, p, combining);
        std::printf("};\n");
        total += entries.size() * sizeof(Entry);
        print("std::uint8_t", 1, "kDecompositionBlock", decomposition.numbers);
        print("std::uint16_t", 2, "kDecomposition", decomposition.blocks);
        print("char32_t", 4, "kSequences", sequences.all);
        printOdd("kOddLower", oddLower);
        printOdd("kOddUpper", oddUpper);
        printOdd("kOddFold", oddFold);
        std::string line;
        std::printf("static const Pair kPairsData[] = {\n");
        for (size_t i = 0; i < pairs.size(); ++i)
            std::printf("%s{0x%X, 0x%X, 0x%X},%s", i % 4 ? " " : "    ", pairs[i].mark, pairs[i].base, pairs[i].composed,
                        i % 4 == 3 || i + 1 == pairs.size() ? "\n" : "");
        std::printf("};\nconst std::span<const Pair> kPairs = kPairsData;\nstatic const WidePair kWidePairsData[] = {\n");
        for (const auto& w : widePairs)
            std::printf("    {0x%X, 0x%X, 0x%X},\n", unsigned(w.mark), unsigned(w.base), unsigned(w.composed));
        std::printf("};\nconst std::span<const WidePair> kWidePairs = kWidePairsData;\n");
        total += pairs.size() * sizeof(Pair) + widePairs.size() * sizeof(WidePair);
        std::printf("static const SearchRange kSearchRangesData[] = {\n");
        for (const auto& r : searchRanges)
            std::printf("    {0x%X, 0x%X, %s},\n", unsigned(r.first), unsigned(r.last), r.isCollated ? "true" : "false");
        std::printf("};\nconst std::span<const SearchRange> kSearchRanges = kSearchRangesData;\n");
        total += searchRanges.size() * sizeof(SearchRange);
        std::printf("static const CharacterRange kIgnoredData[] = {\n");
        for (const auto& r : ignored) std::printf("    {0x%X, 0x%X},\n", unsigned(r.first), unsigned(r.last));
        std::printf("};\nconst std::span<const CharacterRange> kIgnored = kIgnoredData;\n");
        total += ignored.size() * sizeof(CharacterRange);
        printOdd("kSameLetters", sameLetters);
        print("char16_t", 2, "kNarrow", narrow);
        print("char16_t", 2, "kWindows1250", windows1250);
        std::printf("}\nJL_END\n");
        std::fprintf(stderr, "%zu bytes of tables: entries %zu (%zu blocks), decompositions %zu, sequences %zu, pairs %zu + %zu, search ranges %zu, odd %zu %zu %zu, ignored %zu, same letters %zu\n",
                     total, entries.size(), entry.blocks.size() >> kEntryShift, decomposition.blocks.size() >> kDecompositionShift,
                     sequences.all.size(), pairs.size(), widePairs.size(), searchRanges.size(), oddLower.size(), oddUpper.size(), oddFold.size(),
                     ignored.size(), sameLetters.size());
    }
}
