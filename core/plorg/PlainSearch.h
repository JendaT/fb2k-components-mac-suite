//
//  PlainSearch.h
//  foo_plorg
//
//  Exact search in names and in the tree file. A match with a combining mark
//  right after it is none: the mark makes another character of its end. Saved
//  files and playlist names were always escaped that way, so it stays.
//

#pragma once

#include "common/Base.h"

#include <cstddef>
#include <optional>
#include <string>
#include <string_view>
#include <vector>

JL_COMPONENT_BEGIN(plorg)

bool contains(std::string_view s, std::string_view what);
std::string replaced(std::string_view s, std::string_view what, std::string_view with);
std::vector<std::string> splitAt(std::string_view s, std::string_view separator);  // keeps empty parts
std::optional<size_t> findIn(std::string_view s, std::string_view what);
std::string_view afterLast(std::string_view s, std::string_view what);  // s itself if there is none

// At each of Foundation's line ends by itself: "\r\n" makes an empty line.
std::vector<std::string_view> splitLines(std::string_view s);

JL_COMPONENT_END
