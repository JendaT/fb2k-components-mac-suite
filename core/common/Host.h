#pragma once
#include "common/Base.h"
#include <map>
JL_BEGIN
struct PlayingTrack { std::string path; std::uint32_t subsong = 0; double length = 0; bool operator==(const PlayingTrack&) const = default; };

// Where a panel sits. JL Shell hands it two words at instantiate, beside the layout's own: jl_host=shell and
// jl_slot=<name of one of these>. Classic: not in the shell. Other: in it, but in a slot that isn't named or not known.
enum class HostSlot { Classic, Bar, Top, Pane, Page, Sidebar, Inspector, Drawer, Other };
using HostParameters = std::map<std::string, std::string>;
HostSlot hostSlot(const HostParameters& parameters);               // keys match exactly, values without ASCII case
inline bool inShell(HostSlot slot) { return slot != HostSlot::Classic; }
JL_END
