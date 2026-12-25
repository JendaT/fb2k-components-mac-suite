#include "common/Text.h"
#include <algorithm>
#include <cstring>
#include "common/TextTables.h"

// Folding, searching, comparing and composed characters give what Foundation gives, its odd cases included: keys that
// components have stored depend on them. TextFoundationTests.mm compares the two.

JL_BEGIN
namespace text {
namespace {
using namespace tables;
using Index = std::ptrdiff_t;

constexpr char32_t kReplacement = 0xFFFD, kJoiner = 0x200D, kGraphemeJoiner = 0x034F, kFinalSigma = 0x03C2;
constexpr unsigned kEquivalent = 8;              // beside FoldFlags: composed and decomposed text are the same
constexpr int kFoldSize = 64;                    // Foundation folds at most this many characters of one cluster
constexpr char32_t kBareLetterEnd = 0x0510;      // Latin, Greek, Cyrillic: only these lose their marks

struct Char {
    char32_t value;
    Index length;                                // in units of the text it was read from
};

// ---- UTF-8

bool isAscii(std::string_view s) {
    const char* p = s.data();
    std::size_t n = s.size();
    for (; n >= 8; p += 8, n -= 8) {
        std::uint64_t eight;
        std::memcpy(&eight, p, 8);
        if (eight & 0x8080808080808080) return false;
    }
    for (; n; ++p, --n) if (static_cast<unsigned char>(*p) >= 0x80) return false;
    return true;
}

struct Decoded { char32_t value; std::uint8_t length; bool valid; };

// A bad sequence is as long as the part that could have begun a character, at least one byte.
Decoded decode(const char* text, std::size_t left) {
    const auto* p = reinterpret_cast<const unsigned char*>(text);
    const unsigned char a = p[0];
    if (a < 0x80) return {a, 1, true};
    if (a < 0xC2 || a > 0xF4) return {kReplacement, 1, false};
    const auto follows = [&](std::size_t i, unsigned low, unsigned high) { return i < left && p[i] >= low && p[i] <= high; };
    if (a < 0xE0) {
        if (!follows(1, 0x80, 0xBF)) return {kReplacement, 1, false};
        return {static_cast<char32_t>((a & 0x1F) << 6 | (p[1] & 0x3F)), 2, true};
    }
    if (a < 0xF0) {
        if (!follows(1, a == 0xE0 ? 0xA0 : 0x80, a == 0xED ? 0x9F : 0xBF)) return {kReplacement, 1, false};
        if (!follows(2, 0x80, 0xBF)) return {kReplacement, 2, false};
        return {static_cast<char32_t>((a & 0x0F) << 12 | (p[1] & 0x3F) << 6 | (p[2] & 0x3F)), 3, true};
    }
    if (!follows(1, a == 0xF0 ? 0x90 : 0x80, a == 0xF4 ? 0x8F : 0xBF)) return {kReplacement, 1, false};
    if (!follows(2, 0x80, 0xBF)) return {kReplacement, 2, false};
    if (!follows(3, 0x80, 0xBF)) return {kReplacement, 3, false};
    return {static_cast<char32_t>((a & 0x07) << 18 | (p[1] & 0x3F) << 12 | (p[2] & 0x3F) << 6 | (p[3] & 0x3F)), 4, true};
}

void append(std::string& out, char32_t c) {
    if (c < 0x80) {
        out += static_cast<char>(c);
        return;
    }
    char b[4];
    std::size_t n;
    if (c < 0x800) {
        b[0] = static_cast<char>(0xC0 | c >> 6);
        b[1] = static_cast<char>(0x80 | (c & 0x3F));
        n = 2;
    } else if (c < 0x10000) {
        b[0] = static_cast<char>(0xE0 | c >> 12);
        b[1] = static_cast<char>(0x80 | (c >> 6 & 0x3F));
        b[2] = static_cast<char>(0x80 | (c & 0x3F));
        n = 3;
    } else {
        b[0] = static_cast<char>(0xF0 | c >> 18);
        b[1] = static_cast<char>(0x80 | (c >> 12 & 0x3F));
        b[2] = static_cast<char>(0x80 | (c >> 6 & 0x3F));
        b[3] = static_cast<char>(0x80 | (c & 0x3F));
        n = 4;
    }
    out.append(b, n);
}

// The two texts that the algorithms below read. Past either end the character is 0.
class Utf8 {
public:
    explicit Utf8(std::string_view s) : s_(s) {}
    Index size() const { return static_cast<Index>(s_.size()); }
    Char at(Index i) const {
        if (i >= size()) return {0, 1};
        const unsigned char first = static_cast<unsigned char>(s_[static_cast<std::size_t>(i)]);
        if (first < 0x80) return {first, 1};
        const Decoded d = decode(s_.data() + i, static_cast<std::size_t>(size() - i));
        return {d.value, d.length};
    }
    Char before(Index i) const {
        if (i <= 0) return {0, 0};
        Index start = i - 1;
        while (start > 0 && i - start < 4 && isContinuation(start)) --start;
        const Char c = at(start);
        return start + c.length == i ? c : Char{kReplacement, 1};      // a stray continuation byte
    }
    // The start of the character that has the byte i.
    Index align(Index i) const {
        for (Index start = i; start >= 0 && i - start < 4; --start)
            if (!isContinuation(start)) return start + at(start).length > i ? start : i;
        return i;
    }
private:
    bool isContinuation(Index i) const { return (static_cast<unsigned char>(s_[static_cast<std::size_t>(i)]) & 0xC0) == 0x80; }
    std::string_view s_;
};

class Utf16 {
public:
    explicit Utf16(std::string_view s) {
        if (s.size() > std::size(few_)) {
            many_.resize(s.size());
            units_ = many_.data();
        }
        for (std::size_t i = 0; i < s.size();) {
            const Decoded d = decode(s.data() + i, s.size() - i);
            i += d.length;
            if (d.value > 0xFFFF) {
                units_[size_++] = static_cast<char16_t>(0xD7C0 + (d.value >> 10));
                units_[size_++] = static_cast<char16_t>(0xDC00 + (d.value & 0x3FF));
            } else units_[size_++] = static_cast<char16_t>(d.value);
        }
    }
    Utf16(const Utf16&) = delete;
    Utf16& operator=(const Utf16&) = delete;
    Index size() const { return size_; }
    char16_t unit(Index i) const { return i >= 0 && i < size_ ? units_[i] : u'\0'; }
    static bool isHigh(char32_t c) { return (c & 0xFFFFFC00) == 0xD800; }
    static bool isLow(char32_t c) { return (c & 0xFFFFFC00) == 0xDC00; }
    Char at(Index i) const {
        const char16_t a = unit(i);
        if (isHigh(a) && isLow(unit(i + 1))) return {pair(a, unit(i + 1)), 2};
        return {a, 1};
    }
    Char before(Index i) const {
        if (i <= 0) return {0, 0};
        const char16_t b = unit(i - 1);
        if (isLow(b) && isHigh(unit(i - 2))) return {pair(unit(i - 2), b), 2};
        return {b, 1};
    }
private:
    static char32_t pair(char32_t high, char32_t low) { return ((high - 0xD7C0) << 10) + (low - 0xDC00); }
    char16_t few_[256];
    std::vector<char16_t> many_;
    char16_t* units_ = few_;
    Index size_ = 0;
};

// ---- Tables

const Entry& entryOf(char32_t c) {
    if (c >= kGapStart) {
        if (c < kGapEnd || c >= kLimit) return kEntries[0];
        c -= kGapEnd - kGapStart;
    }
    return kEntries[kEntryNumber[kEntryBlock[c >> kEntryShift] << kEntryShift | (c & ((1u << kEntryShift) - 1))]];
}
bool has(char32_t c, unsigned properties) { return (entryOf(c).properties & properties) != 0; }
unsigned classOf(char32_t c) { return entryOf(c).combiningClass; }

using Characters = std::span<const char32_t>;

// `single` holds the result if it is one character that no table has.
Characters mapped(char32_t c, std::int32_t distance, bool isOdd, std::span<const OddMapping> odd, char32_t& single) {
    if (isOdd) {
        const auto* m = std::lower_bound(odd.data(), odd.data() + odd.size(), c, [](const OddMapping& a, char32_t b) { return a.from < b; });
        return {kSequences + m->at, m->length};
    }
    single = static_cast<char32_t>(static_cast<std::int32_t>(c) + distance);
    return {&single, 1};
}

constexpr char32_t kSyllableStart = 0xAC00, kSyllableCount = 11172;
constexpr char32_t kLeadStart = 0x1100, kVowelStart = 0x1161, kTailStart = 0x11A7;
constexpr char32_t kLeadCount = 19, kVowelCount = 21, kTailCount = 28;

// For a character with Decomposable. Returns the length, at most 4, or 0 if it's more than `room`.
int decompose(char32_t c, char32_t* out, int room) {
    if (c - kSyllableStart < kSyllableCount) {
        c -= kSyllableStart;
        const char32_t tail = c % kTailCount;
        const int n = tail ? 3 : 2;
        if (n > room) return 0;
        out[0] = kLeadStart + c / (kVowelCount * kTailCount);
        out[1] = kVowelStart + c / kTailCount % kVowelCount;
        if (tail) out[2] = kTailStart + tail;
        return n;
    }
    if (c >= kGapEnd) c -= kGapEnd - kGapStart;
    const unsigned packed = kDecomposition[kDecompositionBlock[c >> kDecompositionShift] << kDecompositionShift
                                           | (c & ((1u << kDecompositionShift) - 1))];
    const int n = static_cast<int>(packed & 3) + 1;
    if (n > room) return 0;
    std::copy_n(kSequences + (packed >> 2), n, out);
    return n;
}

template <class P> char32_t pairIn(std::span<const P> pairs, char32_t base, char32_t mark) {
    const auto* end = pairs.data() + pairs.size();
    const auto* p = std::lower_bound(pairs.data(), end, 0, [&](const P& a, int) {
        return char32_t{a.mark} != mark ? char32_t{a.mark} < mark : char32_t{a.base} < base;
    });
    return p != end && char32_t{p->mark} == mark && char32_t{p->base} == base ? char32_t{p->composed} : 0;
}
// 0 if the two don't compose. Hangul isn't looked at. Foundation cuts the base to 16 bits when the mark has no more,
// so U+10437 with U+0308 becomes U+04DF.
char32_t compose(char32_t base, char32_t mark) {
    return mark < 0x10000 ? pairIn(kPairs, base & 0xFFFF, mark) : pairIn(kWidePairs, base, mark);
}

// Puts marks in canonical order; those of one class keep theirs, and so does what precedes the first mark.
void sortMarks(char32_t* first, char32_t* end) {
    while (first < end && classOf(*first) == 0) ++first;
    for (char32_t* p = first; p < end; ++p) {
        const char32_t c = *p;
        const unsigned rank = classOf(c);
        char32_t* q = p;
        for (; q > first && classOf(q[-1]) > rank; --q) *q = q[-1];
        *q = c;
    }
}

// ---- Folding

struct Folded {
    int length = 0;                              // 0: the text stays as it is
    Index used = 0;                              // units of the source
    bool cut = false;                            // the cluster has more than fits
};

// Folds the character `first`, which lies at `at`, together with the marks after it.
template <class Source> Folded foldCluster(const Source& text, Index at, Char first, unsigned flags, char32_t* out) {
    char32_t c = first.value;
    if (c == 0) return {};
    Index next = at + first.length;
    int n = 0;
    if (c < 0x80) {
        if ((flags & FoldCase) && c >= 'A' && c <= 'Z') {
            c += 'a' - 'A';
            out[n++] = c;
        }
    } else {
        if ((flags & FoldWidth) && c >= 0xFF00 && c < 0xFF00 + std::size(kNarrow)) {
            c = kNarrow[c - 0xFF00];
            out[0] = c;
            n = 1;
        }
        if ((flags & (FoldDiacritics | kEquivalent)) && has(c, Decomposable)) {
            const char32_t whole = c;
            n = decompose(c, out, kFoldSize);
            c = out[0];
            if ((flags & FoldDiacritics) && c < kBareLetterEnd) n = 1;
            else if (!(flags & kEquivalent)) {
                c = whole;
                n = 0;
            }
        }
        const Entry& entry = entryOf(c);
        if ((flags & FoldCase) && (entry.properties & HasFold)) {
            const bool dropMarks = (flags & FoldDiacritics) && c < kBareLetterEnd;
            char32_t single;
            const Characters to = mapped(c, entry.fold, entry.properties & OddFold, kOddFold, single);
            if (n > 0) --n;
            if (n > 0) std::memmove(out + to.size(), out + 1, static_cast<std::size_t>(n) * sizeof *out);
            char32_t* p = out;
            for (const char32_t m : to) {
                c = m;
                if (dropMarks && has(m, GraphemeExtend)) continue;
                *p++ = m;
                ++n;
            }
        }
    }

    bool cut = false;
    if (flags & (FoldDiacritics | kEquivalent)) {
        const bool drop = (flags & FoldDiacritics) && c < kBareLetterEnd;
        const auto add = [&](char32_t mark) {
            if (!has(mark, Decomposable)) {
                out[n++] = mark;
                return true;
            }
            const int length = decompose(mark, out + n, kFoldSize - n);
            n += length;
            return length > 0;
        };
        if (n == 0) out[0] = c;
        for (bool isFirst = n == 0; ; isFirst = false) {
            if (n >= kFoldSize) {
                cut = true;
                break;
            }
            const Char mark = text.at(next);
            if (mark.value < 0x80 || !has(mark.value, GraphemeExtend)) break;
            if (n == 0) n = 1;
            // A letter of another script loses a Latin, Greek or Cyrillic mark right after it, but none further on.
            if (!drop && !(isFirst && (flags & FoldDiacritics) && mark.value < kBareLetterEnd) && !add(mark.value)) {
                cut = true;
                break;
            }
            next += mark.length;
        }
        if (n > 1) {
            int start = n - 1;
            while (start > 0 && has(out[start], GraphemeExtend)) --start;
            sortMarks(out + start, out + n);
        }
    }
    return {n, next - at, cut};
}

// ---- Composed characters

struct Range { Index start, end; };

bool isRegional(char32_t c) { return c >= 0x1F1E6 && c <= 0x1F1FF; }
bool isJamo(char32_t c) { return c >= 0x1100 && c <= 0x11F9; }
bool isSyllable(char32_t c) { return c >= 0xAC00 && c <= 0xD7AF; }
// Foundation looks for the marks that join consonants only in the first plane, and leaves out the Tamil one.
bool joins(char32_t c) { return c < 0x10000 && (c == kGraphemeJoiner || (classOf(c) == 9 && c != 0x0BCD)); }
bool isHint(char32_t c) { return (c & ~0xFu) == 0xF860; }

// The mark property that decides: NonBase for composed characters, GraphemeExtend for what a search may split.
bool attaches(char32_t c, unsigned mark) {
    if (c < 0x300) return false;
    return has(c, mark) || c == kJoiner || (c >= 0x1F3FB && c <= 0x1F3FF) || (c >= 0xE0020 && c <= 0xE007F) || c == 0xFF9E || c == 0xFF9F
        || (c & ~0xFu) == 0xF870;
}

enum class Hangul { Lead, Vowel, Tail, Open, Closed, Stop };
Hangul hangulOf(char32_t c) {
    if (c < 0x1160) return Hangul::Lead;
    if (c < 0x11A8) return Hangul::Vowel;
    if (c < kSyllableStart) return Hangul::Tail;
    return (c - kSyllableStart) % kTailCount ? Hangul::Closed : Hangul::Open;
}
// The state after going back over c, which is Hangul.
Hangul hangulBefore(Hangul state, char32_t c) {
    switch (state) {
    case Hangul::Vowel:
        if (c < 0x1160) return Hangul::Lead;
        if (isSyllable(c) && hangulOf(c) == Hangul::Open) return Hangul::Open;
        return c > 0x11A2 ? Hangul::Stop : state;
    case Hangul::Tail:
        if (c >= 0x1160 && c <= 0x11A2) return Hangul::Vowel;
        if (isSyllable(c)) return hangulOf(c);
        return c < 0x1160 ? Hangul::Stop : state;
    default: return c < 0x1160 ? Hangul::Lead : Hangul::Stop;
    }
}
Hangul hangulAfter(Hangul state, char32_t c) {
    switch (state) {
    case Hangul::Open:
    case Hangul::Vowel: return c >= 0x1160 && c <= 0x11F9 ? hangulOf(c) : Hangul::Stop;
    case Hangul::Closed:
    case Hangul::Tail: return c >= 0x11A8 && c <= 0x11F9 ? Hangul::Tail : Hangul::Stop;
    default: return c >= 0x11A8 && c <= 0x11F9 ? Hangul::Stop : hangulOf(c);
    }
}

template <class Source> Range baseAndMarks(const Source& text, Index at, unsigned mark) {
    Char c = text.at(at);
    Range r{at, at + c.length};
    while (r.start > 0 && attaches(c.value, mark)) {
        c = text.before(r.start);
        r.start -= c.length;
    }
    if (isJamo(c.value) || isSyllable(c.value)) {
        const Hangul initial = hangulOf(c.value);
        for (Hangul state = initial;;) {
            const Char previous = text.before(r.start);
            if (!isJamo(previous.value) && !isSyllable(previous.value)) break;
            state = hangulBefore(state, previous.value);
            if (state == Hangul::Stop) break;
            r.start -= previous.length;
        }
        for (Hangul state = initial;;) {
            const Char following = text.at(r.end);
            if (!isJamo(following.value) && !isSyllable(following.value)) break;
            state = hangulAfter(state, following.value);
            if (state == Hangul::Stop) break;
            r.end += following.length;
        }
    }
    for (Char m = text.at(r.end); attaches(m.value, mark); m = text.at(r.end)) r.end += m.length;
    return r;
}

// Letters joined by a virama or U+034F, with or without a zero-width joiner.
template <class Source> void addConjuncts(const Source& text, Range& r, unsigned mark) {
    const Char first = text.at(r.start);
    if (first.value != kJoiner && !has(first.value, Letter)) return;
    for (Index at = r.start;;) {
        Char c = text.before(at);
        at -= c.length;
        if (c.value == kJoiner) {
            c = text.before(at);
            at -= c.length;
        }
        if (!joins(c.value) || at <= 0) break;
        at = baseAndMarks(text, at - text.before(at).length, mark).start;
        const char32_t base = text.at(at).value;
        if (base > 0xFFFF || !has(base, Letter)) break;
        r.start = at;
    }
    const Char start = text.at(r.start);
    if (start.value < 0x10000 && r.start + start.length == r.end) return;
    while (r.end < text.size()) {
        const char32_t last = text.before(r.end).value;
        if (last != kJoiner && !joins(last)) break;
        Char c = text.at(r.end);
        if (c.value == kJoiner) {
            r.end += c.length;
            c = text.at(r.end);
        }
        if (!has(c.value, Letter)) break;
        r.end = baseAndMarks(text, r.end, mark).end;
    }
}

// Apple's private characters U+F860 to U+F86F say that the next few characters stand for one of an old encoding.
template <class Source> void addHinted(const Source& text, Range& r, unsigned mark) {
    static constexpr std::uint8_t lengths[16] = {2, 3, 4, 4, 4, 4, 4, 2, 2, 2, 2, 4, 0, 0, 0, 0};
    // Lengths and distances are in units of UTF-16, the hint included.
    const auto units = [](Char c) { return c.value > 0xFFFF ? 2 : 1; };
    Index hint = -1;
    int wanted = 0;
    for (Index at = r.end, distance = 0; at > 0;) {
        const Char c = text.before(at);
        at -= c.length;
        distance += units(c);
        if (distance > 5) break;
        if (at > r.start || !isHint(c.value) || lengths[c.value & 0xF] + 1 < distance) continue;
        hint = at;
        wanted = lengths[c.value & 0xF] + 1;
    }
    if (hint < 0) return;
    int left = wanted;
    for (Index at = hint; left > 0; at += text.at(at).length) {
        if (at >= text.size()) return;
        left -= units(text.at(at));
    }
    Index end = hint + text.at(hint).length;
    for (left = wanted - 1; left > 0;) {
        const Range next = baseAndMarks(text, end, mark);
        for (Index at = end; at < next.end; at += text.at(at).length) left -= units(text.at(at));
        end = left < 0 ? next.start : next.end;          // a character that reaches further stays out
    }
    r = {hint, end};
}

struct EmojiPart {
    Index start = 0, end = 0;
    Index extend = -1, joiner = -1, picture = -1;
};
// One part of an emoji sequence: a picture, or marks, a joiner and a picture. `at` may be anywhere in it.
template <class Source> bool emojiPart(const Source& text, Index at, EmojiPart& out) {
    if (at < 0 || at >= text.size()) return false;
    EmojiPart part;
    Char c = text.at(at);
    part.start = part.end = at + c.length;
    for (Index here = at;;) {
        if (c.value == kJoiner) {
            if (part.extend >= 0 || part.joiner >= 0) break;
            part.joiner = here;
        } else if (has(c.value, EmojiExtend)) part.extend = here;
        else if (has(c.value, Pictographic)) {
            if (part.picture >= 0 || part.joiner >= 0 || part.extend >= 0) break;
            part.picture = here;
        } else break;
        part.start = here;
        if (here == 0) break;
        c = text.before(here);
        here -= c.length;
    }
    if (part.picture >= 0) {
        if (part.extend >= 0 && part.joiner < 0) part.start = part.picture;       // marks of the emoji before
        out = part;
        return true;
    }
    if (part.joiner < 0 && part.extend < 0) return false;
    while (part.picture < 0 && part.end < text.size()) {
        c = text.at(part.end);
        if (c.value == kJoiner) {
            if (part.joiner >= 0) break;
            part.joiner = part.end;
        } else if (has(c.value, EmojiExtend)) {
            if (part.joiner >= 0) break;
        } else if (has(c.value, Pictographic)) part.picture = part.end;
        else break;
        part.end += c.length;
    }
    if (part.picture < 0) return false;
    out = part;
    return true;
}

template <class Source> bool emojiSequence(const Source& text, Index at, Range& out) {
    const auto follows = [](char32_t c) { return c == kJoiner || has(c, EmojiExtend | SpacingMark); };
    Char c = text.at(at);
    Index here = at;
    const Index tailEnd = at + c.length;
    const bool hasTail = follows(c.value);
    while (follows(c.value)) {
        if (here == 0) return false;
        c = text.before(here);
        here -= c.length;
    }

    EmojiPart part;
    Range core{here, here};
    bool hasCore = false, atStart = false;
    while (!atStart && emojiPart(text, here, part)) {
        if (!hasCore) core.end = part.end;
        hasCore = true;
        core.start = part.start;
        atStart = part.start == 0;
        here = part.start - text.before(part.start).length;
        if (part.joiner < 0) break;
    }
    if (hasTail && !hasCore) return false;
    Index start = core.start;
    if (hasCore && (part.extend >= 0 || part.joiner >= 0)) start = core.start = part.picture;
    else {
        bool hasPrefix = false;
        for (Index p = hasCore ? core.start : here + c.length; p > 0;) {
            const Char previous = text.before(p);
            if (!has(previous.value, Prepend)) break;
            p -= previous.length;
            start = p;
            hasPrefix = true;
        }
        if (!hasCore) {
            if (!hasPrefix) return false;
            Index p = here;
            while (p < text.size() && has(text.at(p).value, Prepend)) p += text.at(p).length;
            core = {p, p};
        }
    }
    while (emojiPart(text, core.end, part)) {
        if (hasCore && part.joiner < 0) break;
        hasCore = true;
        core.end = part.end;
    }
    if (!hasCore) return false;
    Index end = hasTail ? std::max(core.end, tailEnd) : core.end;
    for (Char m = text.at(end); follows(m.value); m = text.at(end)) end += m.length;
    out = {start, end};
    return true;
}

// The composed character that has the character at `at`, which is less than the text's size.
template <class Source> Range clusterAt(const Source& text, Index at, unsigned mark) {
    Range r = baseAndMarks(text, at, mark);
    addConjuncts(text, r, mark);
    addHinted(text, r, mark);

    const Char first = text.at(r.start);
    if (isRegional(first.value) && r.start + first.length == r.end) {
        bool isOdd = false;
        for (Index p = r.start;;) {
            const Char c = text.before(p);
            if (!isRegional(c.value)) break;
            p -= c.length;
            isOdd = !isOdd;
        }
        if (isOdd) r.start -= text.before(r.start).length;
        else if (const Char next = text.at(r.end); isRegional(next.value)) r.end += next.length;
    }

    Range emoji;
    if (emojiSequence(text, r.start, emoji) && r.start >= emoji.start && r.end <= emoji.end) r = emoji;

    if (r.start > 0 && text.at(r.start).value == kJoiner && r.start + text.at(r.start).length == r.end) {
        const Range previous = baseAndMarks(text, r.start - text.before(r.start).length, mark);
        if (previous.end == r.start) r.start = previous.start;
    }
    if (const Char next = text.at(r.end); next.value == kJoiner) r.end += next.length;
    return r;
}

// Neither a mark, a joiner nor a hint is near: each character stands for itself.
bool isPlain(std::string_view s, std::size_t at) {
    if (at + 1 < s.size() && static_cast<unsigned char>(s[at + 1]) >= 0x80) return false;
    for (std::size_t i = at > 4 ? at - 4 : 0; i <= at; ++i) if (static_cast<unsigned char>(s[i]) >= 0x80) return false;
    return true;
}

// ---- Searching and comparing

char32_t foldedAscii(char32_t c) { return c >= 'A' && c <= 'Z' ? c + ('a' - 'A') : c; }

// One of the two texts on the way through both. The next character comes from the text or, once a cluster had to be
// folded, from `fold`.
struct Side {
    explicit Side(std::string_view s) : text(s) {}
    Utf16 text;
    Index at = 0, used = 1;
    char32_t c = 0;
    char32_t fold[kFoldSize + 4];
    int length = 0, index = 0;
    Index foldAgainAt = 0;                       // no folding between a cluster that was cut and its end

    void read(bool ignoreCase) {
        if (length) {
            c = fold[index++];
            return;
        }
        c = text.unit(at);
        if (ignoreCase) c = foldedAscii(c);
        used = 1;
    }
    void joinSurrogates() {
        if (!Utf16::isHigh(c) || !Utf16::isLow(text.unit(at + 1))) return;
        c = text.at(at).value;
        used = 2;
    }
    bool mayFold() const { return length == 0 && (foldAgainAt == 0 || foldAgainAt == at); }
    Folded foldHere(unsigned flags) {
        foldAgainAt = 0;
        const Folded f = foldCluster(text, at, {c, used}, flags, fold);
        length = f.length;
        if (length) used = f.used;
        if (f.cut) foldAgainAt = clusterAt(text, at, GraphemeExtend).end;
        return f;
    }
    void take() {
        c = fold[0];
        index = 1;
    }
    void advance() {
        if (length && index == length) length = 0;
        if (!length) at += used;
    }
};

// A mark on one side only is passed over: the other side stays where it is.
void skipMarks(Side& a, Side& b) {
    const bool skipA = a.length == 0 && has(a.c, GraphemeExtend);
    if (skipA) a.c = b.c;
    const bool skipB = b.length == 0 && has(b.c, GraphemeExtend);
    if (skipB) b.c = a.c;
    if (skipA && !skipB) b.at -= b.used;
    if (skipB && !skipA) a.at -= a.used;
}
// False if the rest of the two folded clusters differs before one of them ends.
bool passEqual(Side& a, Side& b) {
    if (!a.length || !b.length) return true;
    while (a.index < a.length && b.index < b.length) {
        if (a.fold[a.index] != b.fold[b.index]) return false;
        ++a.index;
        ++b.index;
    }
    return true;
}

int compareWith(std::string_view first, std::string_view second, unsigned flags, bool numerically) {
    Side a(first), b(second);
    const bool ignoreCase = flags & FoldCase, ignoreMarks = flags & FoldDiacritics;
    const auto order = [](char32_t x, char32_t y) { return x < y ? -1 : 1; };
    const auto isDigit = [](const Side& s) { return s.length == 0 && s.c >= '0' && s.c <= '9'; };
    const auto number = [](Side& s) {
        std::uint64_t n = 0;                     // wraps, as in Foundation
        for (char16_t c = s.text.unit(s.at); c >= '0' && c <= '9'; c = s.text.unit(++s.at)) n = n * 10 + (c - u'0');
        return n;
    };
    while (a.at < a.text.size() && b.at < b.text.size()) {
        a.read(ignoreCase);
        b.read(ignoreCase);
        if (numerically && isDigit(a) && isDigit(b)) {
            const std::uint64_t x = number(a), y = number(b);
            if (x != y) return x < y ? -1 : 1;
            continue;
        }
        if (a.c != b.c) {
            if (a.c < 0x80 && b.c < 0x80 && !ignoreCase) return order(a.c, b.c);
            a.joinSurrogates();
            b.joinSurrogates();
            if (ignoreMarks && a.at > 0) skipMarks(a, b);
            if (a.c != b.c) {
                if (a.mayFold() && a.foldHere(flags).length) a.take();
                if (!a.length && b.length) return order(a.c, b.c);
                if ((!a.length || a.c != b.c) && b.mayFold()) {
                    if (b.foldHere(flags).length) b.take();
                    if (!b.length || a.c != b.c) return order(a.c, b.c);
                }
            }
            if (!passEqual(a, b)) return order(a.fold[a.index], b.fold[b.index]);
        }
        a.advance();
        b.advance();
    }
    if (ignoreMarks) {
        for (Side* s : {&a, &b})
            for (Char c = s->text.at(s->at); s->at < s->text.size() && has(c.value, GraphemeExtend); c = s->text.at(s->at))
                s->at += c.length;
    }
    return a.at < a.text.size() ? 1 : b.at < b.text.size() ? -1 : 0;
}

// ---- Searching as ICU's collation does, with only its first level

struct Letter {
    char32_t value;
    Index start, end;                            // of the character that it comes from
};

struct NoText { Char at(Index) const { return {0, 1}; } };

bool isIgnored(char32_t c) {
    const auto* end = kIgnored.data() + kIgnored.size();
    const auto* r = std::lower_bound(kIgnored.data(), end, c, [](const CharacterRange& a, char32_t b) { return a.last < b; });
    return r != end && c >= r->first;
}
Characters sameLetters(char32_t c) {
    if (c >= kSameLettersEnd) return {};
    const auto* end = kSameLetters.data() + kSameLetters.size();
    const auto* m = std::lower_bound(kSameLetters.data(), end, c, [](const OddMapping& a, char32_t b) { return a.from < b; });
    return m != end && m->from == c ? Characters{kSequences + m->at, m->length} : Characters{};
}

std::vector<Letter> lettersOf(const Utf16& text, Index from) {
    std::vector<Letter> out;
    out.reserve(static_cast<std::size_t>(text.size() - from));
    for (Index i = from; i < text.size();) {
        Char c = text.at(i);
        const Index start = i;
        i += c.length;
        if (c.value >= ' ' && c.value < 0x7F && text.unit(i) < 0x80) {
            out.push_back({foldedAscii(c.value), start, i});
            continue;
        }
        if (isIgnored(c.value)) continue;
        // Some letters are not the same as without their mark, so a mark that follows has to be joined first.
        if (const Char mark = text.at(i); has(mark.value, NonBase)) {
            if (const char32_t whole = compose(c.value, mark.value); whole && !sameLetters(whole).empty()) {
                c.value = whole;
                i += mark.length;
            }
        }
        char32_t folded[kFoldSize + 4];
        Characters letters = sameLetters(c.value);
        if (letters.empty()) {
            const Folded f = foldCluster(NoText{}, 0, {c.value, 1}, FoldCase | FoldDiacritics | FoldWidth | kEquivalent, folded);
            if (!f.length) folded[0] = c.value;
            letters = {folded, static_cast<std::size_t>(std::max(f.length, 1))};
        }
        // What a character from kSameLettersEnd on stands for may lie before it.
        for (const char32_t letter : letters) {
            const Characters same = c.value >= kSameLettersEnd ? sameLetters(letter) : Characters{};
            if (same.empty()) out.push_back({letter, start, i});
            for (const char32_t l : same) out.push_back({l, start, i});
        }
    }
    return out;
}

// a: the haystack's letters from the start of the search on, b: the needle's.
std::optional<Range> findLetters(const Utf16& haystack, std::span<const Letter> a, std::span<const Letter> b) {
    if (b.empty()) return std::nullopt;          // Indic signs alone: for these Foundation gives an empty match at 0
    const auto same = [](const Letter& x, const Letter& y) { return x.value == y.value; };
    for (auto it = a.begin(); (it = std::search(it, a.end(), b.begin(), b.end(), same)) != a.end(); ++it) {
        const auto next = it + static_cast<Index>(b.size());
        if (it != a.begin() && it[-1].start == it->start) continue;
        Index end = next[-1].end;
        for (Char m = haystack.at(end); attaches(m.value, NonBase | GraphemeExtend | SpacingMark); m = haystack.at(end)) end += m.length;
        if (next == a.end() || next->start >= end) return Range{it->start, end};       // else it ends inside a character
    }
    return std::nullopt;
}

class Finder {
public:
    Finder(std::string_view haystack, std::string_view needle, unsigned flags)
        : a_(haystack), b_(needle), flags_(flags | kEquivalent), ignoresCase_(flags & FoldCase), isCollated_(isCollated(b_.text)) {
        if (isCollated_) flags_ = kEquivalent;
    }

    // Each call is a search of its own. A later one may only begin behind the match before.
    std::optional<Range> find(Index from) {
        if (isCollated_ && ignoresCase_) {
            if (!hasLetters_) {
                letters_ = lettersOf(a_.text, from);
                needle_ = lettersOf(b_.text, 0);
                hasLetters_ = true;
            }
            while (passed_ < letters_.size() && letters_[passed_].start < from) ++passed_;
            return findLetters(a_.text, std::span(letters_).subspan(passed_), needle_);
        }
        last_ = {};
        a_.foldAgainAt = 0;
        for (Index start = from; start < a_.text.size(); ++start) {
            // A match can't begin inside a character, but trying there changes what is folded last.
            if (matches(start) && ends(from) && !Utf16::isLow(a_.text.unit(start))) return Range{start, a_.at};
        }
        return std::nullopt;
    }

private:
    // For a needle that begins with a digit or a Devanagari, Bengali or Gujarati letter, characters of no script left
    // out, Foundation asks ICU's collation. There FoldCase ignores marks and width as well: see findLetters. The
    // other flags do nothing. Without FoldCase ICU also takes the digits of all scripts for equal, which is not here.
    static bool isCollated(const Utf16& needle) {
        for (Index i = 0; i < needle.size(); i += needle.at(i).length) {
            const char32_t c = needle.at(i).value;
            const auto* end = kSearchRanges.data() + kSearchRanges.size();
            const auto* r = std::lower_bound(kSearchRanges.data(), end, c, [](const SearchRange& a, char32_t b) { return a.last < b; });
            if (r == end || c < r->first) return false;
            if (r->isCollated) return true;
        }
        return false;
    }

    // What the haystack's side folded last. Foundation goes on inside that cluster when a search starts again in its
    // middle.
    struct Last { Index at = 0, length = 0, used = 0; };

    bool resume() {
        const Index index = a_.at - last_.at + 1;
        if (last_.length <= 0 || a_.at < last_.at || a_.at >= last_.at + last_.used || index >= last_.length) return false;
        a_.index = static_cast<int>(index);
        a_.length = static_cast<int>(last_.length);
        a_.c = a_.fold[index - 1];
        return true;
    }

    bool matches(Index start) {
        const bool ignoreCase = flags_ & FoldCase;
        a_.at = start;
        b_.at = b_.foldAgainAt = 0;
        a_.length = b_.length = 0;
        while (b_.at < b_.text.size()) {
            if (a_.length == 0 && a_.at >= a_.text.size()) return onlyMarksLeft();
            a_.read(ignoreCase);
            b_.read(ignoreCase);
            if (a_.c != b_.c) {
                if (a_.c < 0x80 && b_.c < 0x80) return false;
                a_.joinSurrogates();
                b_.joinSurrogates();
                if ((flags_ & FoldDiacritics) && a_.at > start) skipMarks(a_, b_);
                if (a_.c != b_.c) {
                    if (a_.mayFold()) {
                        if (resume()) a_.foldAgainAt = 0;
                        else {
                            a_.foldHere(flags_);
                            last_ = {a_.at, a_.length, a_.used};
                            if (a_.length) a_.take();
                        }
                    }
                    if (!a_.length && b_.length) return false;
                    if (!b_.length && (!a_.length || a_.c != b_.c)) {
                        if (!b_.mayFold()) return false;
                        b_.foldHere(flags_);
                        if (!b_.length || a_.c != b_.fold[0]) return false;
                        b_.index = 1;
                    }
                }
                if (!passEqual(a_, b_)) return false;
            }
            a_.advance();
            b_.advance();
        }
        return true;
    }

    // The haystack is at its end. What's left of the needle may still be marks that don't count.
    bool onlyMarksLeft() {
        if (!(flags_ & FoldDiacritics) || b_.length) return false;
        for (Char c = b_.text.at(b_.at); b_.at < b_.text.size(); c = b_.text.at(b_.at)) {
            if (!has(c.value, GraphemeExtend)) return false;
            b_.at += c.length;
        }
        return true;
    }

    // Whether the match may end where the haystack is now; moves the end behind marks that don't count.
    bool ends(Index from) {
        const bool ignoreMarks = flags_ & FoldDiacritics;
        if (a_.length) {
            if (!ignoreMarks || a_.fold[0] >= kBareLetterEnd) return false;
            for (; a_.index < a_.length; ++a_.index) {
                const char32_t c = a_.fold[a_.index];
                if (!has(c, c < 0x10000 ? GraphemeExtend : Decomposable)) return false;
            }
            a_.at += a_.used;
        }
        if (a_.at >= a_.text.size()) return true;
        const char32_t next = a_.text.at(a_.at).value;
        if (has(next, GraphemeExtend)) {
            if (!ignoreMarks) return false;
            // The character at the start of the search decides, not the one that has the marks.
            if (next < 0x10000 && a_.text.unit(from) < kBareLetterEnd)
                do ++a_.at; while (a_.at < a_.text.size() && has(a_.text.unit(a_.at), GraphemeExtend));
            return true;
        }
        if (ignoreMarks) return true;
        const char32_t last = a_.text.unit(a_.at - 1);
        if (next != kGraphemeJoiner && last != kJoiner && !isJamo(last) && !joins(last)) return true;
        return a_.at >= clusterAt(a_.text, a_.at - 1, GraphemeExtend).end;
    }

    Side a_, b_;
    unsigned flags_;
    bool ignoresCase_, isCollated_, hasLetters_ = false;
    Last last_;
    std::vector<Letter> letters_, needle_;
    std::size_t passed_ = 0;                     // letters before the search
};

std::string mapCase(std::string_view s, bool toUpper) {
    if (isAscii(s)) {
        std::string out(s);
        for (char& c : out) if (toUpper ? c >= 'a' && c <= 'z' : c >= 'A' && c <= 'Z') c ^= 0x20;
        return out;
    }
    std::string out;
    out.reserve(s.size() + 8);
    const Utf8 text(s);
    for (Index i = 0; i < text.size();) {
        const Char c = text.at(i);
        i += c.length;
        if (c.value < 0x80) {
            const bool isLetter = toUpper ? c.value >= 'a' && c.value <= 'z' : c.value >= 'A' && c.value <= 'Z';
            out += static_cast<char>(isLetter ? c.value ^ 0x20 : c.value);
            continue;
        }
        if (c.value == 0x03A3 && !toUpper && !out.empty()) {
            // Final if the nearest character that isn't ignorable is cased before it, and not after it. The start
            // of the text counts as cased.
            const Utf8 done(out);
            Index before = done.size();
            Char other = done.before(before);
            while (before > other.length && has(other.value, CaseIgnorable)) {
                before -= other.length;
                other = done.before(before);
            }
            Index after = i;
            while (after < text.size() && has(text.at(after).value, CaseIgnorable)) after += text.at(after).length;
            if (has(other.value, Cased | CaseIgnorable) && !(after < text.size() && has(text.at(after).value, Cased))) {
                append(out, kFinalSigma);
                continue;
            }
        }
        const Entry& e = entryOf(c.value);
        char32_t single;
        for (const char32_t m : toUpper ? mapped(c.value, e.upper, e.properties & OddUpper, kOddUpper, single)
                                        : mapped(c.value, e.lower, e.properties & OddLower, kOddLower, single))
            append(out, m);
    }
    return out;
}

// Joins base and marks in place, as far as Unicode has the characters.
void composeRun(std::vector<char32_t>& run) {
    std::size_t kept = 1;
    unsigned lastClass = 0;
    for (std::size_t i = 1; i < run.size(); ++i) {
        const unsigned rank = classOf(run[i]);
        if (lastClass == 0 || rank > lastClass) {
            if (const char32_t c = compose(run[0], run[i])) {
                run[0] = c;
                continue;
            }
            lastClass = rank;
        }
        run[kept++] = run[i];
    }
    run.resize(kept);
}

void removeLast(std::string& s, Index length) { s.resize(s.size() - static_cast<std::size_t>(length)); }
}

// ---- UTF-8 and UTF-16

bool isValidUtf8(std::string_view s) {
    if (isAscii(s)) return true;
    for (std::size_t i = 0; i < s.size();) {
        if (static_cast<unsigned char>(s[i]) < 0x80) {
            ++i;
            continue;
        }
        const Decoded d = decode(s.data() + i, s.size() - i);
        if (!d.valid) return false;
        i += d.length;
    }
    return true;
}

std::string replaceInvalidUtf8(std::string_view s) {
    if (isValidUtf8(s)) return std::string(s);
    std::string out;
    out.reserve(s.size());
    std::size_t copied = 0;
    for (std::size_t i = 0; i < s.size();) {
        const Decoded d = decode(s.data() + i, s.size() - i);
        if (!d.valid) {
            out.append(s, copied, i - copied);
            append(out, kReplacement);
            copied = i + d.length;
        }
        i += d.length;
    }
    return out.append(s, copied);
}

std::optional<std::string> decodeLikeNSString(std::string_view bytes) {
    constexpr std::string_view kMark = "\xEF\xBB\xBF";
    std::string out;
    if (isValidUtf8(bytes)) out = bytes;
    else {
        for (std::size_t i = 0; i < bytes.size();) {
            const auto lead = static_cast<unsigned char>(bytes[i]);
            const bool isSign = lead == 0xA9;
            const std::size_t length = isSign || lead < 0x80 ? 1 : lead < 0xE0 ? 2 : lead < 0xF0 ? 3 : 4;
            if (isSign) append(out, kReplacement);
            else out += bytes.substr(i, length);
            i += length;
        }
        if (!isValidUtf8(out)) return std::nullopt;
    }
    if (out.starts_with(kMark)) out.erase(0, kMark.size());
    return out;
}

std::optional<std::u16string> toUtf16(std::string_view s) {
    std::u16string out;
    out.reserve(s.size());
    for (std::size_t i = 0; i < s.size();) {
        const Decoded d = decode(s.data() + i, s.size() - i);
        if (!d.valid) return std::nullopt;
        i += d.length;
        if (d.value > 0xFFFF) {
            out += static_cast<char16_t>(0xD7C0 + (d.value >> 10));
            out += static_cast<char16_t>(0xDC00 + (d.value & 0x3FF));
        } else out += static_cast<char16_t>(d.value);
    }
    return out;
}

std::string fromUtf16(std::u16string_view s) {
    std::string out;
    out.reserve(s.size());
    for (std::size_t i = 0; i < s.size(); ++i) {
        const char32_t c = s[i];
        if (Utf16::isHigh(c) && i + 1 < s.size() && Utf16::isLow(s[i + 1])) append(out, ((c - 0xD7C0) << 10) + (s[++i] - 0xDC00u));
        else append(out, Utf16::isHigh(c) || Utf16::isLow(c) ? kReplacement : c);
    }
    return out;
}

std::size_t utf16Length(std::string_view s) {
    if (isAscii(s)) return s.size();
    std::size_t n = 0;
    for (std::size_t i = 0; i < s.size();) {
        const Decoded d = decode(s.data() + i, s.size() - i);
        i += d.length;
        n += d.value > 0xFFFF ? 2 : 1;
    }
    return n;
}

std::size_t byteOffsetOfUtf16(std::string_view s, std::size_t units) {
    std::size_t i = 0;
    while (i < s.size()) {
        const Decoded d = decode(s.data() + i, s.size() - i);
        const std::size_t length = d.value > 0xFFFF ? 2 : 1;
        if (length > units) break;
        units -= length;
        i += d.length;
    }
    return i;
}

std::string_view prefixUtf16(std::string_view s, std::size_t units) { return s.substr(0, byteOffsetOfUtf16(s, units)); }

std::size_t nextCharacter(std::string_view s, std::size_t at) {
    if (at >= s.size()) return s.size();
    if (isPlain(s, at)) return at + 1;
    const Utf8 text(s);
    const Index start = text.align(static_cast<Index>(at));
    return static_cast<std::size_t>(std::max(clusterAt(text, start, NonBase).end, start + text.at(start).length));
}

std::size_t previousCharacter(std::string_view s, std::size_t at) {
    if (at == 0 || s.empty()) return 0;
    at = std::min(at, s.size());
    if (isPlain(s, at - 1)) return at - 1;
    const Utf8 text(s);
    const Index start = text.align(static_cast<Index>(at) - 1);
    return static_cast<std::size_t>(std::min(clusterAt(text, start, NonBase).start, start));
}

// ---- Unicode

std::string normalize(std::string_view s, Form form) {
    if (isAscii(s)) return std::string(s);
    std::string out;
    out.reserve(s.size() + s.size() / 8);
    const Utf8 text(s);
    const bool composing = form == Form::Composed;
    const Index size = text.size();
    std::vector<char32_t> run;
    // Below U+0300 nothing combines, and all but the marks' own range is composed already.
    const auto isSettled = [&](Index i) { return i >= size || static_cast<unsigned char>(s[static_cast<std::size_t>(i)]) < (composing ? 0xCC : 0x80); };
    const auto addDecomposed = [&](char32_t c) {
        if (!has(c, Decomposable)) {
            run.push_back(c);
            return;
        }
        char32_t parts[4];
        run.insert(run.end(), parts, parts + decompose(c, parts, 4));
    };
    // Marks of class 0, vowel signs for the most part. 0 if nothing joins; else i moves on.
    const auto joinVowels = [&](char32_t whole, Index& i) {
        char32_t joined = 0;
        for (Char m = text.at(i); has(m.value, NonBase) && classOf(m.value) == 0; m = text.at(i)) {
            whole = compose(whole, m.value);
            if (!whole) break;
            joined = whole;
            i += m.length;
        }
        return joined;
    };

    for (Index i = 0; i < size;) {
        const Char c = text.at(i);
        if (c.value < (composing ? 0x300u : 0x80u) && isSettled(i + c.length)) {
            append(out, c.value);
            i += c.length;
            continue;
        }
        i += c.length;
        run.clear();
        const Entry& entry = entryOf(c.value);
        const bool isMark = entry.combiningClass != 0;
        if ((entry.properties & Decomposable) && !isMark && !(composing && isSyllable(c.value))) addDecomposed(c.value);
        const bool wasDecomposed = !run.empty();
        if (isMark) {
            // The marks begin here only after a character that was passed on alone, or at the start of the text.
            if (const Char base = Utf8(out).before(static_cast<Index>(out.size())); base.length) {
                run.push_back(base.value);
                removeLast(out, base.length);
            }
            addDecomposed(c.value);
        }
        if (isMark || wasDecomposed) {
            for (Char m = text.at(i); i < size && classOf(m.value) != 0; m = text.at(i)) {
                addDecomposed(m.value);
                i += m.length;
            }
            sortMarks(run.data(), run.data() + run.size());
            if (composing && run.size() > 1) composeRun(run);
            else if (composing && i < size) {
                // Foundation mistakes the next character for this one here. If that one composes with itself, as
                // U+1611E does, this one is lost.
                if (const char32_t joined = joinVowels(text.at(i).value, i)) run[0] = joined;
            }
        } else if (!composing) {
            run.push_back(c.value);
        } else if (const char32_t lead = c.value - kLeadStart; lead <= kLeadCount) {
            // The limits are Foundation's, each one too high; U+11A7, which is no tail, vanishes.
            char32_t whole = c.value;
            if (const char32_t vowel = text.at(i).value - kVowelStart; vowel <= kVowelCount) {
                i += text.at(i).length;
                whole = kSyllableStart + (lead * kVowelCount + vowel) * kTailCount;
                if (const char32_t tail = text.at(i).value - kTailStart; tail <= kTailCount) {
                    i += text.at(i).length;
                    whole += tail;
                }
            }
            // Past the syllables Foundation gives half a surrogate pair, which is no character.
            run.push_back(whole < 0xD800 ? whole : kReplacement);
        } else {
            const char32_t joined = joinVowels(c.value, i);
            run.push_back(joined ? joined : c.value);
        }
        for (const char32_t r : run) append(out, r);
    }
    return out;
}

std::string fold(std::string_view s, unsigned flags) {
    flags &= FoldCase | FoldDiacritics | FoldWidth;
    if (!flags) return replaceInvalidUtf8(s);
    if (isAscii(s)) return flags & FoldCase ? lowerAscii(s) : std::string(s);
    std::string out;
    out.reserve(s.size() + 8);
    const Utf8 text(s);
    const bool foldsCase = flags & FoldCase, looksAhead = flags & FoldDiacritics;
    char32_t folded[kFoldSize + 4];
    for (Index i = 0; i < text.size();) {
        const Char c = text.at(i);
        if (c.value < 0x80 && !(looksAhead && i + 1 < text.size() && static_cast<unsigned char>(s[static_cast<std::size_t>(i) + 1]) >= 0x80)) {
            out += static_cast<char>(foldsCase ? foldedAscii(c.value) : c.value);
            ++i;
            continue;
        }
        const Folded f = foldCluster(text, i, c, flags, folded);
        if (f.length) {
            for (int k = 0; k < f.length; ++k) append(out, folded[k]);
            i += f.used;
        } else {
            append(out, c.value);
            i += c.length;
        }
    }
    return out;
}

std::string lower(std::string_view s) { return mapCase(s, false); }
std::string upper(std::string_view s) { return mapCase(s, true); }

std::optional<Match> find(std::string_view haystack, std::string_view needle, unsigned flags, std::size_t from) {
    if (needle.empty() || from >= haystack.size()) return std::nullopt;
    if (isAscii(needle) && isAscii(haystack)) {
        if (!(flags & FoldCase)) {
            const std::size_t at = haystack.find(needle, from);
            return at == std::string_view::npos ? std::nullopt : std::optional(Match{at, needle.size()});
        }
        const auto same = [](char a, char b) { return lowerAscii(a) == lowerAscii(b); };
        const auto it = std::search(haystack.begin() + static_cast<Index>(from), haystack.end(), needle.begin(), needle.end(), same);
        if (it == haystack.end()) return std::nullopt;
        return Match{static_cast<std::size_t>(it - haystack.begin()), needle.size()};
    }
    if (const Utf8 text(haystack); text.align(static_cast<Index>(from)) != static_cast<Index>(from)) {
        const Index start = text.align(static_cast<Index>(from));
        from = static_cast<std::size_t>(start + text.at(start).length);
    }
    const std::size_t skipped = utf16Length(haystack.substr(0, from));
    const auto found = Finder(haystack, needle, flags).find(static_cast<Index>(skipped));
    if (!found) return std::nullopt;
    const std::string_view rest = haystack.substr(from);
    const std::size_t at = byteOffsetOfUtf16(rest, static_cast<std::size_t>(found->start) - skipped);
    return Match{from + at, byteOffsetOfUtf16(rest.substr(at), static_cast<std::size_t>(found->end - found->start))};
}

std::vector<Match> findAll(std::string_view haystack, std::string_view needle, unsigned flags) {
    std::vector<Match> out;
    if (needle.empty()) return out;
    if (isAscii(needle) && isAscii(haystack)) {
        const auto same = [ignoresCase = (flags & FoldCase) != 0](char a, char b) { return ignoresCase ? lowerAscii(a) == lowerAscii(b) : a == b; };
        for (auto it = haystack.begin(); (it = std::search(it, haystack.end(), needle.begin(), needle.end(), same)) != haystack.end(); it += static_cast<Index>(needle.size()))
            out.push_back({static_cast<std::size_t>(it - haystack.begin()), needle.size()});
        return out;
    }
    Finder finder(haystack, needle, flags);
    Index unit = 0;                              // where the last match ended, in UTF-16 and in bytes
    std::size_t byte = 0;
    const auto advance = [&](Index to) {
        byte += byteOffsetOfUtf16(haystack.substr(byte), static_cast<std::size_t>(to - unit));
        unit = to;
        return byte;
    };
    while (byte < haystack.size()) {
        const auto found = finder.find(unit);
        if (!found || found->end <= unit) break;
        const std::size_t at = advance(found->start);
        out.push_back({at, advance(found->end) - at});
    }
    return out;
}
std::string replaceLikeNSString(std::string_view s, std::string_view from, std::string_view to, unsigned flags) {
    std::string out;
    out.reserve(s.size());
    std::size_t copied = 0;
    for (const Match& m : findAll(s, from, flags)) {
        out.append(s, copied, m.at - copied);
        out += to;
        copied = m.at + m.length;
    }
    return out.append(s, copied);
}

bool equalFolded(std::string_view a, std::string_view b, unsigned flags) {
    if (a == b) return true;
    if (isAscii(a) && isAscii(b)) return (flags & FoldCase) && equalsAsciiCase(a, b);
    return compareWith(a, b, flags | kEquivalent, false) == 0;
}

int compareNumeric(std::string_view a, std::string_view b, unsigned flags) { return compareWith(a, b, flags | kEquivalent, true); }

// ---- Sets

bool isWhitespace(char32_t c, TrimSet set) {
    switch (set) {
    case TrimSet::Whitespace: return has(c, Space);
    case TrimSet::WhitespaceAndNewlines: return has(c, SpaceOrNewline);
    case TrimSet::Ascii: break;
    }
    return c == ' ' || (c >= '\t' && c <= '\r');
}

std::string_view trim(std::string_view s, TrimSet set) {
    const Utf8 text(s);
    Index start = 0, end = text.size();
    for (; start < end; start += text.at(start).length) if (!isWhitespace(text.at(start).value, set)) break;
    for (; end > start; end -= text.before(end).length) if (!isWhitespace(text.before(end).value, set)) break;
    return s.substr(static_cast<std::size_t>(start), static_cast<std::size_t>(end - start));
}

// ---- ASCII

char lowerAscii(char c) { return c >= 'A' && c <= 'Z' ? static_cast<char>(c + ('a' - 'A')) : c; }
std::string lowerAscii(std::string_view s) {
    std::string out(s);
    for (char& c : out) c = lowerAscii(c);
    return out;
}
bool equalsAsciiCase(std::string_view a, std::string_view b) { return a.size() == b.size() && startsWithAsciiCase(a, b); }
bool startsWithAsciiCase(std::string_view s, std::string_view prefix) {
    if (prefix.size() > s.size()) return false;
    for (std::size_t i = 0; i < prefix.size(); ++i) if (lowerAscii(s[i]) != lowerAscii(prefix[i])) return false;
    return true;
}

// ---- Pieces

std::vector<std::string_view> split(std::string_view s, std::string_view separator) {
    std::vector<std::string_view> out;
    std::size_t start = 0;
    if (!separator.empty()) {
        for (std::size_t at; (at = s.find(separator, start)) != std::string_view::npos; start = at + separator.size())
            out.push_back(s.substr(start, at - start));
    }
    out.push_back(s.substr(start));
    return out;
}

std::string join(std::span<const std::string> parts, std::string_view separator) {
    std::string out;
    for (std::size_t i = 0; i < parts.size(); ++i) {
        if (i) out += separator;
        out += parts[i];
    }
    return out;
}

std::string replaceAll(std::string_view s, std::string_view from, std::string_view to) {
    if (from.empty()) return std::string(s);
    std::string out;
    out.reserve(s.size());
    std::size_t start = 0;
    for (std::size_t at; (at = s.find(from, start)) != std::string_view::npos; start = at + from.size()) {
        out.append(s, start, at - start);
        out += to;
    }
    return out.append(s, start);
}

std::string counted(std::int64_t n, std::string_view one, std::string_view many) {
    std::string out = std::to_string(n);
    out += ' ';
    return out += n == 1 ? one : many;
}

// ---- Old encodings

std::string fromLatin1(ByteView s) {
    std::string out;
    out.reserve(s.size() + s.size() / 8);
    for (const std::uint8_t b : s) append(out, b);
    return out;
}

std::string fromWindows1250(ByteView s) {
    std::string out;
    out.reserve(s.size() + s.size() / 8);
    for (const std::uint8_t b : s) append(out, b < 0x80 ? char32_t{b} : char32_t{kWindows1250[b - 0x80]});
    return out;
}
}
JL_END
