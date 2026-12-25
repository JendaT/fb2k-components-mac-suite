#pragma once
#include "common/Json.h"
#include "common/Numbers.h"
#include "common/Url.h"
JL_COMPONENT_BEGIN(biography)
// Values out of the services' replies, whose types vary.
inline const std::string* textIn(const Json& object, std::string_view key) {   // nullptr for any other type
    const Json* value = object.find(key);
    return value ? value->asString() : nullptr;
}
// A count comes as a number or as text. Nothing for any other type.
inline std::optional<std::int64_t> countIn(const Json& object, std::string_view key) {
    const Json* value = object.find(key);
    if (!value) return std::nullopt;
    if (const std::string* s = value->asString()) return num::leadingInt(*s);
    return value->numberAsInt();
}
inline const Json::Array* arrayIn(const Json& object, std::string_view key) {
    const Json* value = object.find(key);
    return value ? value->asArray() : nullptr;
}
JL_COMPONENT_END
