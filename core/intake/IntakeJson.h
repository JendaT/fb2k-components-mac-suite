//
//  IntakeJson.h
//  foo_jl_intake
//
//  Reads the JSON that the intake CLI writes: its replies, its sidecars and
//  the output of detached runs.
//
//  Takes what NSJSONSerialization always took here, beyond common/Json.h:
//  UTF-16 and UTF-32 text, and a U+FEFF at the start of a string or a key is
//  dropped. Two differences are left, for numbers that the CLI never writes
//  (it is JavaScript). One of 18 digits or more is read as the nearest
//  double, where Foundation is off in the last place and refuses some that
//  are very large or very small. And -1e400 is refused as 1e400 is, where
//  Foundation takes it for minus infinity.
//
//  Thread-safety: pure functions.
//

#pragma once

#include <string>
#include <string_view>

#include "common/Json.h"

JL_COMPONENT_BEGIN(intake)

// Exactly one JSON object or array (trailing text or a second value fails),
// or null when `text` is something else. A \u escape of an unpaired UTF-16
// surrogate reads as U+FFFD: bun writes one for a string sliced inside a
// surrogate pair, and the whole document would be refused for it.
Json parseJsonValue(std::string_view text);

// Reading a member (Json::find gives nullptr for one that is absent).
// The string, or nullptr for any other type.
inline const std::string *stringOf(const Json *value) { return value != nullptr ? value->asString() : nullptr; }
// The JSON boolean true: the number 1 does not count.
inline bool isTrue(const Json *value) { return value != nullptr && value->asBool() == true; }
// `text` up to its first NUL, where most readers have always cut it.
inline std::string untilNul(const std::string &text) { return text.substr(0, text.find('\0')); }
// untilNul() of a string, "" for any other type.
std::string textOrEmpty(const Json *value);

JL_COMPONENT_END
