//
//  MenuText.h
//
//  Names and descriptions of the commands in foobar2000's menus
//

#pragma once

#include "common/Base.h"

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

JL_COMPONENT_END
