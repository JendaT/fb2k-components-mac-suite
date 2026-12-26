#pragma once
// Only for CharacterSets.cpp. CharacterSetTables.cpp is written by tools/make_character_sets.mm.
#include "common/Base.h"
#include <span>

JL_COMPONENT_BEGIN(tidal)

struct CharacterRange { char32_t first, last; };

// All sorted.
extern const std::span<const CharacterRange> kControl, kAlphanumeric;
extern const std::span<const CharacterRange> kWordOnly, kNotInWords;   // where \w differs from kAlphanumeric
extern const std::span<const CharacterRange> kAttached;                // Grapheme_Extend and format characters

JL_COMPONENT_END
