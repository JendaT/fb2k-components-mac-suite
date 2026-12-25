//
//  HostText.h
//  foo_simplaylist_mac
//
//  Tag and path text from the host, as SimPlaylist reads it. Track path keys and stored group headers come from such
//  text, so what counts as text mustn't change.
//

#pragma once

#include "common/Base.h"

#include <optional>
#include <string>
#include <string_view>

JL_COMPONENT_BEGIN(simplaylist)

// True when every byte is below 0x80.
bool isAsciiText(std::string_view bytes);

// The text, or nullopt if the bytes aren't UTF-8. With two exceptions, which the stored keys rely on: one byte order mark
// in front is no part of the text, and a byte A9 where a character should begin (the Latin-1 copyright sign) reads as U+FFFD.
std::optional<std::string> readHostText(std::string_view bytes);

JL_COMPONENT_END
