//
//  OrganizerMenu.cpp
//  foo_plorg
//

#include "plorg/OrganizerMenu.h"

#include "plorg/Organizer.h"

#include <utility>

JL_COMPONENT_BEGIN(plorg)

namespace {

using Command = OrganizerCommand;

MenuItem item(Command command, std::string title, bool enabled = true) {
    return {.id = static_cast<int>(command), .title = std::move(title), .enabled = enabled};
}

MenuItem separator() {
    return {.kind = MenuItem::Kind::Separator};
}

MenuItem submenu(std::string title, std::vector<MenuItem> children) {
    return {.kind = MenuItem::Kind::Submenu, .title = std::move(title), .children = std::move(children)};
}

} // namespace

std::optional<std::string> whyNot(OrganizerCommand command, const OrganizerMenuState &state) {
    const bool link = command == Command::LinkToTraktor, broken = state.link && state.link->state == LinkState::Broken;
    if (!link && command != Command::NewFromTraktor && command != Command::ReviewLink && command != Command::Unlink) return std::nullopt;
    if (!state.linksWork) return state.problem.value_or("Linking with Traktor is off in the preferences.");
    if (command == Command::NewFromTraktor) return std::nullopt;
    if (link) return broken ? std::nullopt : state.whyNotLinkable;
    if (!state.link) return "The playlist is not linked.";
    return command == Command::ReviewLink && broken ? std::optional(state.link->sentence) : std::nullopt;
}

std::vector<MenuItem> organizerMenu(const OrganizerMenuState &state) {
    const bool playlist = state.clicked == OrganizerMenuState::Clicked::Playlist;
    const auto linkItem = [&](Command command, std::string title) { return item(command, std::move(title), !whyNot(command, state)); };

    std::vector<MenuItem> out = {item(Command::NewFolder, "New Folder"), item(Command::NewPlaylist, "New Playlist")};
    if (state.linking && !playlist) out.push_back(linkItem(Command::NewFromTraktor, "New Playlist from Traktor..."));
    out.push_back(separator());
    out.push_back(item(Command::Rename, "Rename", state.selection));
    out.push_back(item(Command::Delete, "Delete", state.selection));
    out.push_back(separator());
    if (state.linking && playlist) {
        const bool broken = state.link && state.link->state == LinkState::Broken;
        out.push_back(submenu("Link", {linkItem(Command::LinkToTraktor, broken ? "Relink..." : "Link to Traktor Playlist..."), separator(),
                                       linkItem(Command::ReviewLink, "Review Changes..."), linkItem(Command::Unlink, "Unlink from Traktor")}));
        out.push_back(separator());
    }
    out.push_back(item(Command::SortAscending, "Sort A-Z"));
    out.push_back(item(Command::SortDescending, "Sort Z-A"));
    out.push_back(separator());
    out.push_back(item(Command::ExpandAll, "Expand All"));
    out.push_back(item(Command::CollapseAll, "Collapse All"));
    out.push_back(separator());
    std::vector<MenuItem> imports = {item(Command::ImportTree, "From YAML File..."), item(Command::ImportStrawberry, "From Strawberry Player..."),
                                     item(Command::ImportDeadbeef, "From DeaDBeeF Player...")};
    if (state.voxImport) imports.push_back(item(Command::ImportVox, "From Vox Player..."));
    imports.push_back(item(Command::ImportOldOrganizer, "From Old foo_plorg (theme.fth)..."));
    imports.push_back(separator());
    imports.push_back(item(Command::AddMissing, "Add Missing foobar2000 Playlists"));
    out.push_back(submenu("Import", std::move(imports)));
    out.push_back(item(Command::ExportTree, "Export Tree..."));
    if (state.volumeRepair) out.push_back(submenu("Tools", {item(Command::RepairVolumes, "Repair Volume UUIDs...")}));
    return out;
}

std::string file_panels::oldOrganizerMessage(const PlaylistNode *into) {
    if (!into) return "Select a Columns UI theme file (theme.fth) containing foo_plorg data";
    return "Select a theme.fth file. Contents will be imported into \"" + into->name + "\".";
}

Prompt unlinkQuestion(const PlaylistNode &playlist) {
    return {"Unlink \u201C" + leafName(playlist) + "\u201D from Traktor?", "Neither playlist is changed.", {"Unlink", "Cancel"}, 1, true};
}

JL_COMPONENT_END
