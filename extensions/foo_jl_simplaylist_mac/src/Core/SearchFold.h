//
//  SearchFold.h
//  foo_simplaylist_mac
//
//  The own search index's folding (unified-search design S30): lowercase, no diacritics, full width as half width, by
//  CoreFoundation's CFStringFold with no locale. A track's text and the typed words are folded the same way, so
//  TextIndex compares bytes. Text that isn't valid UTF-8 is folded as ASCII only, its other bytes kept.
//
//  Any thread. CoreFoundation, no SDK. Tested by Tests/SearchFoldTests.mm.
//

#pragma once

#include <string>
#include <string_view>

std::string searchFold(std::string_view utf8);
