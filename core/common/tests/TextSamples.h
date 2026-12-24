#pragma once
#include <string>
#include <vector>
#include "common/Text.h"

// Random texts for the Text tests, the same on every platform. Each mixes a few scripts, among them the characters
// that attach to others or have more than one form.

JL_BEGIN
namespace test {
class TextSamples {
public:
    explicit TextSamples(std::uint64_t seed) : state_(seed * 0x9E3779B97F4A7C15 + 1) {}

    std::uint32_t below(std::uint32_t n) {
        state_ ^= state_ << 13;
        state_ ^= state_ >> 7;
        state_ ^= state_ << 17;
        return static_cast<std::uint32_t>((state_ >> 16) % n);
    }

    std::u32string text() {
        Pool pools[3];
        for (Pool& p : pools) p = kPools[below(static_cast<std::uint32_t>(std::size(kPools)))];
        const std::uint32_t length = below(50) == 0 ? 60 + below(80) : below(12);
        std::u32string out;
        while (out.size() < length) {
            if (below(4) == 0) out += kAttaching[below(static_cast<std::uint32_t>(std::size(kAttaching) - 1))];
            else out += from(pools[below(3)]);
        }
        return out;
    }

    // A part of the text, or a random text; often written in another way.
    std::u32string like(const std::u32string& s) {
        if (s.empty() || below(6) == 0) return text().substr(0, 1 + below(3));
        const std::size_t at = below(static_cast<std::uint32_t>(s.size()));
        return varied(s.substr(at, 1 + below(4)));
    }
    std::u32string varied(const std::u32string& s) {
        const std::string u = utf8(s);
        switch (below(8)) {
        case 0: return utf32(text::upper(u));
        case 1: return utf32(text::lower(u));
        case 2: return utf32(text::normalize(u, text::Form::Decomposed));
        case 3: return utf32(text::normalize(u, text::Form::Composed));
        case 4: return utf32(text::fold(u, 1 + below(7)));
        case 5: {
            std::u32string out = s;
            const std::size_t at = below(static_cast<std::uint32_t>(s.size() + 1));
            out.insert(at, 1, kAttaching[below(static_cast<std::uint32_t>(std::size(kAttaching) - 1))]);
            return out;
        }
        default: return s;
        }
    }

    static std::u16string utf16(const std::u32string& s) {
        std::u16string out;
        for (const char32_t c : s) {
            if (c > 0xFFFF) {
                out += static_cast<char16_t>(0xD7C0 + (c >> 10));
                out += static_cast<char16_t>(0xDC00 + (c & 0x3FF));
            } else out += static_cast<char16_t>(c);
        }
        return out;
    }
    static std::string utf8(const std::u32string& s) { return text::fromUtf16(utf16(s)); }
    static std::u32string utf32(const std::string& s) {
        std::u32string out;
        const std::u16string units = *text::toUtf16(s);
        for (std::size_t i = 0; i < units.size(); ++i) {
            char32_t c = units[i];
            if (c >= 0xD800 && c < 0xDC00) c = ((c - 0xD7C0) << 10) + (units[++i] - 0xDC00u);
            out += c;
        }
        return out;
    }

private:
    struct Pool { char32_t first = 0, last = 0; };
    static constexpr Pool kPools[] = {
        {' ', '~'}, {'0', '9'}, {'a', 'z'}, {'A', 'Z'}, {0x80, 0xFF}, {0x100, 0x24F}, {0x250, 0x36F}, {0x300, 0x36F},
        {0x370, 0x3FF}, {0x391, 0x3C9}, {0x400, 0x52F}, {0x530, 0x6FF}, {0x700, 0x8FF}, {0x900, 0x97F}, {0x915, 0x94D},
        {0x980, 0xBFF}, {0xC00, 0xDFF}, {0xE00, 0xFFF}, {0x1000, 0x109F}, {0x10A0, 0x10FF}, {0x1100, 0x11FF},
        {0x1100, 0x1112}, {0x1161, 0x1175}, {0x11A8, 0x11C2}, {0x13A0, 0x13FF}, {0x1700, 0x1CFF}, {0x1C80, 0x1CBF},
        {0x1D00, 0x1DFF}, {0x1E00, 0x1EFF}, {0x1F00, 0x1FFF}, {0x2000, 0x20FF}, {0x2100, 0x27BF}, {0x2B00, 0x2DFF},
        {0x3000, 0x30FF}, {0x4E00, 0x4E40}, {0xA640, 0xA7FF}, {0xA800, 0xABFF}, {0xAC00, 0xD7A3}, {0xAC00, 0xAC40},
        {0xD7A4, 0xD7FF}, {0xF850, 0xF87F}, {0xF900, 0xFAFF}, {0xFB00, 0xFB4F}, {0xFE00, 0xFE2F}, {0xFF00, 0xFFEF},
        {0x10400, 0x1044F}, {0x10A00, 0x10A3F}, {0x11000, 0x113FF}, {0x11080, 0x110BA}, {0x11400, 0x11FFF},
        {0x16100, 0x16130}, {0x1D100, 0x1D1FF}, {0x1D400, 0x1D4FF}, {0x1E000, 0x1E95F}, {0x1F1E6, 0x1F1FF},
        {0x1F300, 0x1F6FF}, {0x1F900, 0x1FAFF}, {0x2F800, 0x2FA1F}, {0xE0001, 0xE01EF}, {1, 0xD7FF}, {0x10000, 0x10FFFF},
    };
    static constexpr char32_t kAttaching[] =
        U"\u0300\u0301\u0301\u0307\u0308\u030A\u0323\u0327\u0328\u0338\u0344\u0345\u034F\u05B0\u0651\u093C\u094D\u094D\u09CD"
        U"\u0F71\u0F72\u0F73\u3099\u309A\u200C\u200D\u200D\u200D\uFE0F\uFE0F\u20E3\uFF9E\uFF9F\uF860\uF861\uF863\uF870"
        U"\u0130\u0131\u00DF\u1E9E\u017F\u212A\u212B\u03A3\u03A3\uFB01\uFB03\u01C5\u0149\u1E9A\u00AD\u2019."
        U"\U0001F3FB\U0001F3FD\U0001F468\U0001F469\u2764\u2640\U0001F1E8\U0001F1FF\U000E0067\U000E007F\U000110BA\U000110B9"
        U"\U0001D165\U0001D16D\u0600\u0903\u0E33 \r\n";

    char32_t from(Pool p) {
        char32_t c = p.first + below(static_cast<std::uint32_t>(p.last - p.first + 1));
        return c >= 0xD800 && c < 0xE000 ? U'e' : c;
    }
    std::uint64_t state_;
};
}
JL_END
