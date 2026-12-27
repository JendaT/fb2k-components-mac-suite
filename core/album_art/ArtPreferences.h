#pragma once

#include "album_art/ArtSettings.h"
#include "album_art/TidalRows.h"

JL_COMPONENT_BEGIN(album_art)

// What the page asks the platform. Main thread, each time it shows its values.
struct ArtPageHooks {
    std::function<TidalState()> tidal;
    std::function<std::string()> automatic;                        // AutoCovers::state
    std::function<std::string()> selected;                         // AutoCovers::selected
    std::function<std::uint64_t()> shown;                          // CoverCache::size
};

// The preferences page, Display > Album Art, from top to bottom. A Note with a format is read again
// with the values: settingText. Any other Note is a text of its own, or, if a row on the same line follows it, that line's
// label. Two Notes stand for a list that each platform draws itself, with the Note's label above it: kRowSkipFolders, whose folders
// are storedSkipFolders, and kRowSavedCovers, whose rows are savedRows. Each Button is at the right end of the line of the Note
// before it: kRowStopSelected calls AutoCovers::stopSelected, and kRowClearShown clearShownCovers.
std::vector<SettingRow> artPage(const ArtPageHooks& hooks);

inline constexpr std::string_view kRowTidalState = "tidal.state", kRowAutoState = "auto.state", kRowSelected = "auto.selected", kRowStopSelected = "auto.selected.stop", kRowSkipFolders = "auto.skip", kRowSavedCovers = "saved.list", kRowShown = "shown", kRowClearShown = "shown.clear";
const char* tidalStateText(TidalState state);

JL_COMPONENT_END
