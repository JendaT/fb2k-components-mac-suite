#pragma once
#include "common/Host.h"
#include "playback_controls/Arrangement.h"

// The arrangements that come with the component. Nobody changes them: an edit makes a copy. Their ids are stored.
JL_COMPONENT_BEGIN(playback_controls)

constexpr const char* kClassicId = "builtin.classic";          // the former views: Full,
constexpr const char* kCompactId = "builtin.compact";          // Compact
constexpr const char* kPlayerBarId = "builtin.player-bar";     // and the one for JL Shell's bar and top band

std::span<const Arrangement> builtIns();
const Arrangement* builtIn(std::string_view id);               // nullptr if none has it
const Arrangement& defaultFor(HostSlot slot);

JL_COMPONENT_END
