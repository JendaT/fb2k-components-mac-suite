//
//  PathCodec.h
//  foo_plorg
//
//  Path-encoded foobar2000 playlist names: escaping, encoding and splitting.
//

#pragma once

#include "common/Base.h"

#include <span>
#include <string>
#include <string_view>
#include <vector>

JL_COMPONENT_BEGIN(plorg)

// Between the folders and the playlist: space, right guillemet (U+00BB), space.
inline constexpr std::string_view kPathSeparator = " \u00BB ";

// Doubles the guillemet, and undoes it.
std::string escapeComponent(std::string_view component);
std::string unescapeComponent(std::string_view component);

// Each component escaped, empty ones left out. A single one that is left has
// no separator: that playlist is at the top.
std::string encodedName(std::span<const std::string> components);

// Never empty; the parts are unescaped and may be empty.
std::vector<std::string> splitEncodedName(std::string_view name);

JL_COMPONENT_END
