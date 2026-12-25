//
//  IntakeJson.cpp
//  foo_jl_intake
//

#include "intake/IntakeJson.h"

#include <utility>

#include "common/Text.h"
#include "intake/IntakePath.h"

JL_COMPONENT_BEGIN(intake)

namespace {

int hexDigit(char c) {
    if (c >= '0' && c <= '9') return c - '0';
    if (c >= 'a' && c <= 'f') return c - 'a' + 10;
    if (c >= 'A' && c <= 'F') return c - 'A' + 10;
    return -1;
}

// The UTF-16 unit of the 4 hex digits at s[i], or -1.
int hexUnit(std::string_view s, size_t i) {
    if (i + 4 > s.size()) return -1;
    int unit = 0;
    for (size_t k = i; k < i + 4; k++) {
        int digit = hexDigit(s[k]);
        if (digit < 0) return -1;
        unit = unit * 16 + digit;
    }
    return unit;
}

// `json` with every \uXXXX escape of an unpaired UTF-16 surrogate, inside
// a string, replaced by \ufffd. False when there was none to replace.
// Everything else is copied as is; malformed text stays malformed.
bool replaceLoneSurrogates(std::string_view json, std::string &out) {
    out.clear();
    out.reserve(json.size());
    bool inString = false, changed = false;
    size_t i = 0;
    while (i < json.size()) {
        const char c = json[i];
        if (c == '"') {
            inString = !inString;
        } else if (inString && c == '\\' && i + 1 < json.size()) {
            const int unit = json[i + 1] == 'u' ? hexUnit(json, i + 2) : -1;
            if (unit < 0) {
                out.append(json.substr(i, 2)); // a two-character escape, or malformed
                i += 2;
                continue;
            }
            const bool high = unit >= 0xD800 && unit <= 0xDBFF;
            const bool low = unit >= 0xDC00 && unit <= 0xDFFF;
            if (high && i + 7 < json.size() && json[i + 6] == '\\' && json[i + 7] == 'u') {
                const int next = hexUnit(json, i + 8);
                if (next >= 0xDC00 && next <= 0xDFFF) {
                    out.append(json.substr(i, 12)); // a proper pair
                    i += 12;
                    continue;
                }
            }
            if (high || low) {
                out += "\\ufffd";
                changed = true;
            } else {
                out.append(json.substr(i, 6));
            }
            i += 6;
            continue;
        }
        out += c;
        i++;
    }
    return changed;
}

// Bytes a unit takes and their order.
struct Encoding {
    size_t width = 1;
    bool bigEndian = false;
    size_t mark = 0;  // the length of the byte order mark
};

// By the byte order mark, else, from the fifth byte on, by where the first
// ones are NUL (JSON begins with an ASCII character). The little-endian mark of UTF-32 is taken for
// that of UTF-16, as Foundation does, and such a text is refused.
Encoding encodingOf(std::string_view s) {
    using namespace std::string_view_literals;
    if (s.starts_with("\0\0\xFE\xFF"sv)) return {4, true, 4};
    if (s.starts_with("\xFE\xFF"sv)) return {2, true, 2};
    if (s.starts_with("\xFF\xFE"sv)) return {2, false, 2};
    if (s.size() <= 4) return {};
    const auto nul = [&](size_t i) { return s[i] == '\0'; };
    if (nul(0) && nul(1) && nul(2)) return {4, true, 0};
    if (nul(1) && nul(2) && nul(3)) return {4, false, 0};
    if (nul(0) && !nul(1)) return {2, true, 0};
    if (nul(1) && !nul(0)) return {2, false, 0};
    return {};
}

// `s` in UTF-8, or nothing when it is not valid in its own encoding.
bool toUtf8(std::string_view s, const Encoding &from, std::string &out) {
    s.remove_prefix(from.mark);
    if (s.size() % from.width != 0) return false;
    std::u16string units;
    units.reserve(s.size() / 2);
    for (size_t i = 0; i < s.size(); i += from.width) {
        char32_t c = 0;
        for (size_t k = 0; k < from.width; k++) {
            const size_t at = from.bigEndian ? i + k : i + from.width - 1 - k;
            c = c << 8 | static_cast<unsigned char>(s[at]);
        }
        if (c > 0x10FFFF) return false;
        if (c > 0xFFFF) {
            units += static_cast<char16_t>(0xD800 + ((c - 0x10000) >> 10));
            units += static_cast<char16_t>(0xDC00 + ((c - 0x10000) & 0x3FF));
        } else {
            units += static_cast<char16_t>(c);
        }
    }
    for (size_t i = 0; i < units.size(); i++) {
        if (units[i] < 0xD800 || units[i] > 0xDFFF) continue;
        const bool pair = units[i] < 0xDC00 && i + 1 < units.size() && units[i + 1] >= 0xDC00 && units[i + 1] <= 0xDFFF;
        if (!pair) return false;
        i++;
    }
    out = text::fromUtf16(units);
    return true;
}

bool mayHoldMark(std::string_view json) {
    if (json.find("\uFEFF", 1) != std::string_view::npos) return true;
    for (size_t at = json.find("\\u"); at != std::string_view::npos; at = json.find("\\u", at + 2)) {
        if (hexUnit(json, at + 2) == 0xFEFF) return true;
    }
    return false;
}

std::string withoutMark(const std::string &s) {
    return s.starts_with("\uFEFF") ? s.substr(3) : s;
}

// The parser has bounded the depth.
Json withoutMarks(const Json &value) {
    if (const std::string *s = value.asString()) return Json::string(withoutMark(*s));
    if (const Json::Array *list = value.asArray()) {
        Json::Array out;
        out.reserve(list->size());
        for (const Json &item : *list) out.push_back(withoutMarks(item));
        return Json::array(std::move(out));
    }
    if (const Json::Object *members = value.asObject()) {
        Json::Object out;
        out.reserve(members->size());
        for (const Json::Member &m : *members) out.push_back({withoutMark(m.key), withoutMarks(m.value)});
        return Json::object(std::move(out));
    }
    return value;
}

Json parsed(std::string_view text) {
    std::string converted;
    if (const Encoding from = encodingOf(text); from.width != 1) {
        if (!toUtf8(text, from, converted)) return Json();
        text = converted;
    } else if (!text::isValidUtf8(text)) {
        converted = withStrayA9Replaced(text);
        text = converted;
    }
    auto value = parseJson(text);
    if (!value) return Json();
    return mayHoldMark(text) ? withoutMarks(value.value()) : std::move(value.value());
}

} // anonymous namespace

Json parseJsonValue(std::string_view text) {
    Json value = parsed(text);
    std::string repaired;
    if (value.isNull() && replaceLoneSurrogates(text, repaired)) value = parsed(repaired);
    return value;
}

std::string textOrEmpty(const Json *value) {
    const std::string *text = stringOf(value);
    return text != nullptr ? untilNul(*text) : std::string();
}

JL_COMPONENT_END
