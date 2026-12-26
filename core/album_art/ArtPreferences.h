#pragma once

#include "album_art/ArtSettings.h"
#include "album_art/TidalRows.h"

JL_COMPONENT_BEGIN(album_art)

// What the page asks the platform. Main thread, each time it shows its values.
struct ArtPageHooks {
    std::function<TidalState()> tidal;
    std::function<std::string()> automatic;                        // AutoCovers::state
};

// The preferences page, Display > Album Art, from top to bottom. A Note with a format is read again
// with the values: settingText. Any other Note is a text of its own, or, if a row on the same line follows it, that line's
// label. Two Notes stand for a list that each platform draws itself, with the Note's label above it: kRowSkipFolders, whose folders
// are storedSkipFolders, and kRowSavedCovers, whose rows are savedRows.
std::vector<SettingRow> artPage(const ArtPageHooks& hooks);

inline constexpr std::string_view kRowTidalState = "tidal.state", kRowAutoState = "auto.state", kRowSkipFolders = "auto.skip", kRowSavedCovers = "saved.list";
const char* tidalStateText(TidalState state);

JL_COMPONENT_END
