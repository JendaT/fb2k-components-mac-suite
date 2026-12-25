//
//  JsonValues.cpp
//

#include "tidal/JsonValues.h"

#include "common/Numbers.h"
#include "tidal/TextRules.h"
#include <algorithm>
#include <stdexcept>

JL_COMPONENT_BEGIN(tidal)

const Json *member(const Json *value, std::string_view key) { return value ? value->find(key) : nullptr; }

bool isNumber(const Json *value) { return value && value->numberAsDouble().has_value(); }

std::optional<std::string> textOf(const Json *value) {
    const std::string *s = value ? value->asString() : nullptr;
    return s ? std::optional(std::string(withoutByteOrderMark(*s))) : std::nullopt;
}

std::optional<std::string> nonEmptyTextOf(const Json *value) {
    auto s = textOf(value);
    return s && s->empty() ? std::nullopt : s;
}

static std::string quoted(const std::string &s) {
    const auto plain = [](char c) {
        return (c >= '0' && c <= '9') || (c >= 'A' && c <= 'Z') || (c >= 'a' && c <= 'z') || c == '_';
    };
    return !s.empty() && std::ranges::all_of(s, plain) ? s : "\"" + s + "\"";
}

// -description of an array or a dictionary.
static std::string described(const Json &value, const std::string &indent) {
    const std::string inner = indent + "    ";
    std::string out;
    if (const Json::Array *array = value.asArray()) {
        out = "(\n";
        for (std::size_t i = 0; i < array->size(); ++i) {
            out += (i ? ",\n" : "") + inner + described((*array)[i], inner);
        }
        return out + (array->empty() ? "" : "\n") + indent + ")";
    }
    if (const Json::Object *object = value.asObject()) {
        out = "{\n";
        for (const Json::Member &m : *object) out += inner + quoted(m.key) + " = " + described(m.value, inner) + ";\n";
        return out + indent + "}";
    }
    if (const auto number = value.numberString()) return quoted(*number);
    const auto s = textOf(&value);
    return quoted(s ? *s : "<null>");
}

std::string idOf(const Json *value) {
    if (!value || value->isNull()) return {};
    if (auto s = textOf(value)) return *std::move(s);
    if (auto number = value->numberString()) return *std::move(number);
    return described(*value, {});
}

void refuseValue(const char *what) { throw std::invalid_argument(what); }

std::int64_t countOf(const Json *value) {
    if (!value) return 0;
    if (const auto number = value->numberAsInt()) return *number;
    if (const auto s = textOf(value)) return num::leadingInt(*s);
    refuseValue("a count that is neither a number nor text");
}

bool flagOf(const Json *value) {
    if (!value) return false;
    if (const auto number = value->numberAsDouble()) return *number != 0;
    const auto s = textOf(value);
    if (!s) refuseValue("a flag that is neither a number nor text");
    // -[NSString boolValue]: Y, y, T, t or a digit other than 0, after
    // whitespace, a sign and zeros.
    std::string_view rest = *s;
    while (!rest.empty()) {
        std::size_t next = 0;
        if (!text::isWhitespace(readCharacter(rest, next), text::TrimSet::Whitespace)) break;
        rest.remove_prefix(next);
    }
    if (rest.starts_with('+') || rest.starts_with('-')) rest.remove_prefix(1);
    while (rest.starts_with('0')) rest.remove_prefix(1);
    return !rest.empty() && std::string_view("YyTt123456789").find(rest.front()) != std::string_view::npos;
}

std::optional<std::string> requiredTextOf(const Json *value) {
    if (!value) return std::nullopt;
    auto s = textOf(value);
    if (!s) refuseValue("a value that is no text");
    return s;
}

JL_COMPONENT_END
