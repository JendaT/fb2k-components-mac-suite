//
//  ReplyValues.h
//  foo_jl_scrobble_mac
//
//  Reading values out of Last.fm's replies, whose types vary
//

#pragma once

#include "common/Json.h"
#include "common/Numbers.h"

JL_COMPONENT_BEGIN(scrobble)

/// The text of a string value, nothing for any other type. Without a leading
/// U+FEFF, so that a name which is only that counts as empty.
inline std::optional<std::string> textOf(const Json* value) {
    const std::string* s = value ? value->asString() : nullptr;
    if (!s) return std::nullopt;
    return s->substr(s->starts_with("\xEF\xBB\xBF") ? 3 : 0);
}

inline std::optional<std::string> textIn(const Json& object, std::string_view key) {
    return textOf(object.find(key));
}

/// A name that comes as a string or as an object with the string in `member`
inline std::optional<std::string> textOrMember(const Json* value, std::string_view member) {
    if (!value) return std::nullopt;
    return value->asObject() ? textIn(*value, member) : textOf(value);
}

inline std::optional<std::string> notEmpty(std::optional<std::string> s) {
    return s && s->empty() ? std::nullopt : s;
}

/// A count, which comes as a string or as a number; 0 for any other type
inline std::int64_t countOf(const Json* value) {
    if (!value) return 0;
    if (const std::string* s = value->asString()) return num::leadingInt(*s);
    return value->numberAsInt().value_or(0);
}

JL_COMPONENT_END
