#pragma once
#include "common/Host.h"
#include "common/Settings.h"
#include "playback_controls/Arrangement.h"

// The settings of versions up to 0.2.0, foo_playback_controls.[<instance_id>.]*. Only read, so that one can go back.
JL_COMPONENT_BEGIN(playback_controls)

struct OldSettings {
    std::string buttonOrder = "[0,1,2,3,4,5]";                 // JSON
    std::int64_t displayMode = 0;                              // its lower 32 bits count: 1 is Compact, the rest Full
    std::string topRow = "%artist% - %title%";
    std::string bottomRow = "%playback_time% / %length%";
};

// Nothing if one of them can't be read.
std::optional<OldSettings> readOldSettings(SettingsStore& store, const std::optional<std::string>& instance);

// The arrangement that shows what the old version showed there, without id and name. In a full view that has lost Stop or
// the track's text, they are back at the end: no user could remove them, but a move in the compact view did.
Arrangement importedFrom(const OldSettings& old, HostSlot slot);

JL_COMPONENT_END
