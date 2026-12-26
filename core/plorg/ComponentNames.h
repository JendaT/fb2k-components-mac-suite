//
//  ComponentNames.h
//  foo_plorg
//
//  What this component is known by: its file, its layout element, its
//  preferences page and their GUIDs. Macros where shared/component_info.h and
//  the About text, which the compiler puts together, need them.
//

#pragma once

#include "common/Codec.h"

#define JL_COMPONENT_FILE "foo_jl_plorg"
#define JL_LAYOUT_NAME "plorg"
// Other names match_name accepts. Never drop one: saved layouts refer to them.
#define JL_LAYOUT_ALIASES "Playlist Organizer", "playlist_organizer", \
    "playlist-organizer", "foo_plorg", "foo_jl_plorg", \
    "jl_plorg"
#define JL_LAYOUT_PARAMETERS ""

// Of the component, its panel and its preferences page.
#define JL_PLORG_NAME "Playlist Organizer"
#define JL_PLORG_FEATURES                                                   \
    "Features:\n"                                                           \
    "- Hierarchical playlist organization with folders\n"                   \
    "- Drag and drop reordering of playlists and folders\n"                 \
    "- Drop tracks from SimPlaylist or Finder onto a playlist\n"            \
    "- Automatic sync with playlist changes\n"                              \
    "- Import from Windows foo_plorg, Strawberry, DeaDBeeF, Vox\n"          \
    "- Folder tree export and import as YAML\n"                             \
    "- Corrupted playlist detection and safe removal\n"                     \
    "- Volume UUID repair for playlists on network shares\n"                \
    "- %plorg_mirror_status% field: whether a track is on a mirror SSD\n\n" \
    "Based on foo_plorg by Holger Stenger."

JL_COMPONENT_BEGIN(plorg)

// {A1B2C3D4-E5F6-7890-ABCD-EF1234567890}. Saved layouts have it.
inline constexpr Uuid kElementId{{0xA1, 0xB2, 0xC3, 0xD4, 0xE5, 0xF6, 0x78, 0x90, 0xAB, 0xCD, 0xEF, 0x12, 0x34, 0x56, 0x78, 0x90}};
// {B2C3D4E5-F678-9012-BCDE-F12345678901}
inline constexpr Uuid kPreferencesId{{0xB2, 0xC3, 0xD4, 0xE5, 0xF6, 0x78, 0x90, 0x12, 0xBC, 0xDE, 0xF1, 0x23, 0x45, 0x67, 0x89, 0x01}};

JL_COMPONENT_END
