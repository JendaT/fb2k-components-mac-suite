#pragma once
#include <cstdio>
#include <fstream>
#include <iterator>
#include <optional>
#include <string>
#include <string_view>
#include <vector>
#include "common/Base.h"

// Results recorded from the component before its code moved to core. Each line of a fixture is a call:
//
//   function <tab> argument <tab> ... <tab> = <tab> result
//
// \N is a missing value, \u{hex} a character that isn't printable ASCII (1F parts the items of a list). Lines that
// begin with # are comments.

JL_COMPONENT_BEGIN(tidal)
namespace recorded {
using Value = std::optional<std::string>;
inline constexpr char kItem = '\x1f';                              // between the items of a list, inside one value

struct Call {
    int line = 0;
    std::string function;
    std::vector<Value> args;
    std::string result;                                            // as it stands in the file, escaped
};

inline void appendUtf8(std::string& out, char32_t c) {
    if (c < 0x80) {
        out += static_cast<char>(c);
    } else if (c < 0x800) {
        out += static_cast<char>(0xC0 | (c >> 6));
        out += static_cast<char>(0x80 | (c & 0x3F));
    } else if (c < 0x10000) {
        out += static_cast<char>(0xE0 | (c >> 12));
        out += static_cast<char>(0x80 | ((c >> 6) & 0x3F));
        out += static_cast<char>(0x80 | (c & 0x3F));
    } else {
        out += static_cast<char>(0xF0 | (c >> 18));
        out += static_cast<char>(0x80 | ((c >> 12) & 0x3F));
        out += static_cast<char>(0x80 | ((c >> 6) & 0x3F));
        out += static_cast<char>(0x80 | (c & 0x3F));
    }
}

inline std::string escaped(const Value& v) {
    if (!v) return "\\N";
    std::string out;
    for (std::size_t i = 0; i < v->size();) {
        const auto b = static_cast<unsigned char>((*v)[i]);
        if (b == '\\') { out += "\\\\"; ++i; continue; }
        if (b >= 0x20 && b < 0x7F) { out += static_cast<char>(b); ++i; continue; }
        const std::size_t length = b < 0x80 ? 1 : b < 0xE0 ? 2 : b < 0xF0 ? 3 : 4;
        char32_t c = length == 1 ? b : b & (0xFFu >> (length + 1));
        for (std::size_t k = 1; k < length && i + k < v->size(); ++k) c = (c << 6) | (static_cast<unsigned char>((*v)[i + k]) & 0x3F);
        char text[16];
        std::snprintf(text, sizeof text, "\\u{%X}", static_cast<unsigned>(c));
        out += text;
        i += length;
    }
    return out;
}

inline Value unescaped(std::string_view s) {
    if (s == "\\N") return std::nullopt;
    std::string out;
    for (std::size_t i = 0; i < s.size(); ++i) {
        if (s[i] != '\\' || i + 1 == s.size()) { out += s[i]; continue; }
        if (s[++i] == 'u') {
            const std::size_t end = s.find('}', i);
            appendUtf8(out, static_cast<char32_t>(std::stoul(std::string(s.substr(i + 2, end - i - 2)), nullptr, 16)));
            i = end;
        } else {
            out += s[i];
        }
    }
    return out;
}

inline std::vector<std::string_view> fields(std::string_view line) {
    std::vector<std::string_view> out;
    for (;;) {
        const std::size_t tab = line.find('\t');
        out.push_back(line.substr(0, tab));
        if (tab == std::string_view::npos) return out;
        line.remove_prefix(tab + 1);
    }
}

inline std::vector<std::string> items(const Value& list) {
    std::vector<std::string> out;
    if (!list || list->empty()) return out;
    std::size_t at = 0;
    for (;;) {
        const std::size_t end = list->find(kItem, at);
        out.push_back(list->substr(at, end == std::string::npos ? end : end - at));
        if (end == std::string::npos) return out;
        at = end + 1;
    }
}

inline std::string listed(const std::vector<std::string>& v) {
    std::string out;
    for (std::size_t i = 0; i < v.size(); ++i) {
        if (i) out += kItem;
        out += v[i];
    }
    return out;
}

// Empty if the file can't be read or a line isn't a call, so a test that counts its calls notices.
inline std::vector<Call> read(const std::string& path) {
    std::ifstream file(path, std::ios::binary);
    std::string line;
    std::vector<Call> calls;
    for (int number = 1; std::getline(file, line); ++number) {
        if (line.empty() || line[0] == '#') continue;
        const std::vector<std::string_view> parts = fields(line);
        if (parts.size() < 3 || parts[parts.size() - 2] != "=") return {};
        Call call;
        call.line = number;
        call.function = parts[0];
        for (std::size_t i = 1; i + 2 < parts.size(); ++i) call.args.push_back(unescaped(parts[i]));
        call.result = parts.back();
        calls.push_back(std::move(call));
    }
    return calls;
}
}
JL_COMPONENT_END
