#pragma once
#include "common/Base.h"
JL_BEGIN
struct PlayingTrack { std::string path; std::uint32_t subsong = 0; double length = 0; bool operator==(const PlayingTrack&) const = default; };
// "key=value;..." parameters from JL Shell; five components have a copy of this parser today
std::vector<std::pair<std::string, std::string>> parseHostSlot(std::string_view parameters);
JL_END
