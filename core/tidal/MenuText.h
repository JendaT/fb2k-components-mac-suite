//
//  MenuText.h
//
//  Names and descriptions of the commands in foobar2000's menus
//

#pragma once

#include "tidal/SaveTarget.h"

JL_COMPONENT_BEGIN(tidal)

enum class SyncDirection { Pull, Push };

/// The commands of Library > TIDAL.
const char *syncCommandName(SyncDirection direction);
const char *syncCommandDescription(SyncDirection direction);
/// Without the ellipsis: over a message about a sync that did not start.
std::string_view syncTitle(SyncDirection direction);

/// The context menu's command for `count` TIDAL tracks.
std::string shareLinkCommandName(std::size_t count);
inline constexpr char kShareLinkDescription[] =
    "Copies https://tidal.com links of the selected TIDAL tracks, which open in a web browser or the TIDAL app.";

/// The commands that save tracks, for `count` of them.
std::string saveCommandName(SaveTarget target, std::size_t count);
const char *saveCommandDescription(SaveTarget target);

/// The panel that picks a folder, and its box.
std::string pickFolderMessage(std::size_t count, bool isFlat);
inline constexpr char kPickFolderButton[] = "Save Here";
inline constexpr char kPickFolderFlat[] = "Put all tracks directly in this folder (no album folders)";

JL_COMPONENT_END
