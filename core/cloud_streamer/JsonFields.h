#pragma once
#include "cloud_streamer/TextRules.h"
#include "common/Json.h"
JL_COMPONENT_BEGIN(cloud_streamer)
// Fields of the answers of yt-dlp and Mixcloud, where null stands for what they don't know.

// nullopt if there is no text there. It may still hold a NUL, where textIn would end it.
inline std::optional<std::string_view> textAt(const Json& object, std::string_view key) {
    const Json* value = object.find(key);
    const std::string* text = value ? value->asString() : nullptr;
    return text ? std::optional(withoutMark(*text)) : std::nullopt;
}
inline std::string textIn(const Json& object, std::string_view key) { return untilNul(textAt(object, key).value_or("")); }

// true counts as 1.
inline double numberIn(const Json& object, std::string_view key) {
    const Json* value = object.find(key);
    return value ? value->numberAsDouble().value_or(0.0) : 0.0;
}

// The object or array of that name, nullptr if it is something else.
inline const Json* objectIn(const Json& object, std::string_view key) {
    const Json* value = object.find(key);
    return value && value->asObject() ? value : nullptr;
}
inline const Json::Array& arrayIn(const Json& object, std::string_view key) {
    static const Json::Array none;
    const Json* value = object.find(key);
    const Json::Array* array = value ? value->asArray() : nullptr;
    return array ? *array : none;
}
JL_COMPONENT_END
