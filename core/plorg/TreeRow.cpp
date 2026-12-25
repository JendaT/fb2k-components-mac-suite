//
//  TreeRow.cpp
//  foo_plorg
//

#include "plorg/TreeRow.h"

#include "plorg/Organizer.h"

#include <algorithm>

JL_COMPONENT_BEGIN(plorg)

TreeRow treeRow(const PlaylistNode &node, const PlaylistTree &tree, const std::optional<std::string> &playing) {
    if (node.isFolder()) return {leafName(node), RowIcon::Folder, "Folder"};
    if (playing && tree.foobarName(node) == playing) return {leafName(node), RowIcon::Playing, "Playing Playlist"};
    return {leafName(node), RowIcon::Playlist, "Playlist"};
}

std::string countText(int64_t count) {
    return count > 0 ? std::to_string(count) : std::string();
}

std::optional<NameBadge> nameBadge(const std::optional<LinkedPlaylist> &link, PlaylistRole role) {
    using Icon = NameBadge::Icon;
    using Tint = NameBadge::Tint;
    if (link) {
        const std::string remote = link->remoteName + ": " + link->remotePath;
        NameBadge out{Icon::Link, Tint::Secondary, remote + '\n' + link->sentence, "Linked to " + remote + ". " + link->sentence};
        if (link->state == LinkState::Suggested) out.icon = Icon::Suggested, out.tint = Tint::Accent;
        if (link->state == LinkState::Broken) out.icon = Icon::Broken, out.tint = Tint::Warning;
        return out;
    }
    if (role == PlaylistRole::None) return std::nullopt;
    const bool browser = role == PlaylistRole::Browser;
    const std::string text = browser ? "SimPlaylist's Browser: what you browse shows here. Playing from it continues in Now Playing."
                                     : "SimPlaylist's Now Playing: what you play from the Browser is copied here and plays here.";
    return NameBadge{browser ? Icon::Browser : Icon::NowPlaying, Tint::Secondary, text, text};
}

NodePtr nodeToFollow(const PlaylistTree &tree, const std::string &activePlaylist, const Nodes &selected) {
    if (activePlaylist.empty()) return nullptr;
    const NodePtr node = tree.findPlaylistForFoobarName(activePlaylist);
    const bool stands = std::ranges::any_of(selected, [&](const NodePtr &n) {
        return n && !n->isFolder() && (n == node || tree.foobarName(*n) == activePlaylist);
    });
    return stands ? nullptr : node;
}

Nodes rowsOfPlaying(const PlaylistTree &tree, const std::optional<std::string> &before, const std::optional<std::string> &now) {
    Nodes out;
    if (before == now) return out;
    for (const auto &name : {before, now}) {
        if (NodePtr node = name ? tree.findPlaylistForFoobarName(*name) : nullptr) out.push_back(std::move(node));
    }
    return out;
}

JL_COMPONENT_END
