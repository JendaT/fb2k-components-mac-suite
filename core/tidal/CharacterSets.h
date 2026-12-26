//
//  CharacterSets.h
//
//  The character classes of Foundation and of its regular expressions that the
//  component's rules for names and codes were written with
//

#pragma once

#include "common/Base.h"

JL_COMPONENT_BEGIN(tidal)

/// controlCharacterSet: control and format characters, such as a soft hyphen.
bool isControl(char32_t c);

/// alphanumericCharacterSet: letters, marks and numbers of all scripts.
bool isAlphanumeric(char32_t c);

/// Whether a word begins or ends at the byte offset `at`: \b of a regular
/// expression. Marks and format characters belong to what is before them.
bool isWordBoundary(std::string_view s, std::size_t at);

JL_COMPONENT_END
