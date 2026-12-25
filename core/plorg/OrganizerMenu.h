//
//  OrganizerMenu.h
//  foo_plorg
//
//  The context menu of the tree.
//

#pragma once

#include "common/Input.h"
#include "plorg/TreeRow.h"

#include <optional>
#include <string>
#include <vector>

JL_COMPONENT_BEGIN(plorg)

enum class OrganizerCommand {
    NewFolder = 1, NewPlaylist, NewFromTraktor, Rename, Delete, LinkToTraktor, ReviewLink, Unlink, SortAscending, SortDescending, ExpandAll,
    CollapseAll, ImportTree, ImportStrawberry, ImportDeadbeef, ImportVox, ImportOldOrganizer, AddMissing, ExportTree, RepairVolumes,
};

struct OrganizerMenuState {
    enum class Clicked { Nothing, Folder, Playlist } clicked = Clicked::Nothing;
    bool selection = false;     // of any row
    bool voxImport = false;     // Vox is a player for the Mac
    bool volumeRepair = false;  // where a track's location has the UUID of its volume
    bool linking = false;       // the setting for links with Traktor
    // Used only with linking:
    bool linksWork = false;
    std::optional<std::string> problem;         // why they don't
    std::optional<LinkedPlaylist> link;         // of the clicked playlist
    std::optional<std::string> whyNotLinkable;  // the clicked playlist
};

std::vector<MenuItem> organizerMenu(const OrganizerMenuState &state);

// Why a command for links can't be used, for its tool tip. Nothing: it can.
std::optional<std::string> whyNot(OrganizerCommand command, const OrganizerMenuState &state);

// The system's panels for a file.
namespace file_panels {
inline constexpr const char *kImportTree = "Import Playlist Tree from YAML", *kImportTreeMessage = "Select a YAML file exported from foo_plorg";
inline constexpr const char *kExportTree = "Export Playlist Tree", *kExportName = "playlist_tree.yaml";
inline constexpr const char *kOldOrganizer = "Import from Old foo_plorg";
std::string oldOrganizerMessage(const PlaylistNode *into);  // null: the top of the tree
} // namespace file_panels

// Before a link goes. The first button unlinks.
Prompt unlinkQuestion(const PlaylistNode &playlist);

JL_COMPONENT_END
