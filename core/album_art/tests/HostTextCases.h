#pragma once
#include <optional>
#include <string>
#include <utility>

// What stringWithUTF8String: gave for these on macOS 27.3.1.
inline const std::pair<const char*, std::optional<std::string>> kHostTexts[] = {
    {"", ""}, {"Abc", "Abc"}, {"e\xCC\x81", "e\xCC\x81"}, {"\xF0\x9F\x8E\xB5", "\xF0\x9F\x8E\xB5"},
    {"\xEF\xBB\xBF" "Abc", "Abc"}, {"\xEF\xBB\xBF", ""}, {"\xEF\xBB\xBF\xEF\xBB\xBFx", "\xEF\xBB\xBFx"},
    {"a\xEF\xBB\xBF" "b", "a\xEF\xBB\xBF" "b"},
    {"\xA9", "\xEF\xBF\xBD"}, {"\xA9 2001", "\xEF\xBF\xBD 2001"}, {"a\xA9", "a\xEF\xBF\xBD"},
    {"\xFF", std::nullopt}, {"caf\xE9", std::nullopt}, {"\xC2", std::nullopt}, {"\xED\xA0\x80", std::nullopt},
    {"\xC0\x80", std::nullopt}, {"\xF4\x90\x80\x80", std::nullopt},
};
