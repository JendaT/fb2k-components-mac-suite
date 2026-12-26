//
//  JsonValues.h
//
//  Values of TIDAL's answers as the models read them. A value may be missing
//  (nullptr) or of any type: answers arrive untrusted.
//

#pragma once

#include "common/Json.h"

JL_COMPONENT_BEGIN(tidal)

/// nullptr when `value` is missing, no object, or has no such key.
const Json *member(const Json *value, std::string_view key);

/// Numbers and booleans: both are NSNumber.
bool isNumber(const Json *value);

/// Missing when the value is no string. Without a byte order mark at its
/// start, which Foundation drops.
std::optional<std::string> textOf(const Json *value);

/// As textOf, and "" is missing too.
std::optional<std::string> nonEmptyTextOf(const Json *value);

/// An id, as text: "" when the value is missing or null. Arrays and objects
/// give the text Foundation describes them with.
std::string idOf(const Json *value);

/// The three below take a missing value for 0 or none and throw
/// std::invalid_argument for a type the field can't have.
/// A number or the number a string begins with.
std::int64_t countOf(const Json *value);
bool flagOf(const Json *value);
std::optional<std::string> requiredTextOf(const Json *value);

[[noreturn]] void refuseValue(const char *what);

JL_COMPONENT_END
