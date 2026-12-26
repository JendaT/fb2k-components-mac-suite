//
//  Folding.h
//  foo_plorg
//
//  When two spellings mean the same: of a file's path, and of a track's artist
//  or title.
//

#pragma once

#include "common/Base.h"

#include <string>
#include <string_view>

JL_COMPONENT_BEGIN(plorg)

bool isASCII(std::string_view s);

// NFC; the bytes unchanged when they are not valid UTF-8.
std::string composedPath(std::string_view path);

// NFC + case fold: two paths with the same result are the same track. The
// shared ids in plorg_links.json are such results, so they must never change. They
// rely on text::decodeLikeNSString: a byte order mark at the start is no part of a
// text, and a lone 0xA9 (the Latin-1 copyright sign) counts as U+FFFD.
std::string foldPath(std::string_view path);

// ASCII white space collapsed, none at the ends.
std::string collapsedSpaces(std::string_view s);

// Case, diacritics and width folded, typographic quotes and square brackets
// unified, white space collapsed.
std::string foldTag(std::string_view tag);

JL_COMPONENT_END
