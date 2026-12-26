#pragma once

#include "album_art/ArtSettings.h"
#include "album_art/TidalRows.h"

JL_COMPONENT_BEGIN(album_art)

// What the page asks the platform. Main thread, each time it shows its values.
struct ArtPageHooks {
    std::function<TidalState()> tidal;
};

// The preferences page, Display > Album Art, from top to bottom. A Note with a format is read again
// with the values: settingText. Any other Note is a text of its own, or, if a row on the same line follows it, that line's
// label.
std::vector<SettingRow> artPage(const ArtPageHooks& hooks);

inline constexpr std::string_view kRowTidalState = "tidal.state";
const char* tidalStateText(TidalState state);

JL_COMPONENT_END
