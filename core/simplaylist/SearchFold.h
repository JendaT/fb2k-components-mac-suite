//
//  SearchFold.h
//  foo_simplaylist_mac
//
//  The own search index's folding (unified-search design S30): lowercase, no diacritics, full width as half width,
//  with no locale. A track's text and the typed words are folded the same way, so
//  TextIndex compares bytes. Text that isn't valid UTF-8 is folded as ASCII only, its other bytes kept.
//
//  tagKey (S48) says when two genres are the same: white space (TagValues::trimmed), letter case and the Unicode form don't
//  tell them apart; diacritics do.
//
//  Any thread. No SDK. Tested by tests/SearchFoldTests.cpp.
//

#pragma once

#include "common/Base.h"

#include <string>
#include <string_view>

JL_COMPONENT_BEGIN(simplaylist)

std::string searchFold(std::string_view utf8);
std::string tagKey(std::string_view utf8);

JL_COMPONENT_END
