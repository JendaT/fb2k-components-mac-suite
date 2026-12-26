//
//  TreeRow.h
//  foo_plorg
//
//  What a row of the tree shows, and which one stands for the active playlist.
//

#pragma once

#include "plorg/PlaylistTree.h"

#include <optional>
#include <string>
#include <string_view>

JL_COMPONENT_BEGIN(plorg)

// Without gaps between the rows. The name takes the width that the count leaves.
namespace tree_view {
inline constexpr double kIndent = 13, kRowHeight = 15, kCountWidth = 35;
inline constexpr double kIconSize = 13, kIconGap = 4;    // before the name, if icons are shown
inline constexpr double kBadgeSize = 13, kBadgeGap = 4;  // behind it
} // namespace tree_view

enum class RowIcon { Folder, Playlist, Playing };

struct TreeRow {
    std::string name;
    RowIcon icon = RowIcon::Playlist;  // Playing: the name is bold too
    std::string iconLabel;
};
// playing: foobar2000's name of the playlist that is played.
TreeRow treeRow(const PlaylistNode &node, const PlaylistTree &tree, const std::optional<std::string> &playing);

std::string countText(int64_t count);  // empty for none

// SimPlaylist's two playlists.
enum class PlaylistRole { None, Browser, NowPlaying };

enum class LinkState { NotChecked, InSync, Suggested, Waiting, Broken };
struct LinkedPlaylist {
    LinkState state = LinkState::NotChecked;
    std::string remoteName;  // "Traktor"
    std::string remotePath;  // "Folder / Playlist"
    std::string sentence;    // the state in plain words
    bool operator==(const LinkedPlaylist &) const = default;
};

struct NameBadge {
    enum class Icon { Browser, NowPlaying, Link, Suggested, Broken } icon = Icon::Link;
    enum class Tint { Secondary, Accent, Warning } tint = Tint::Secondary;  // while the row isn't selected
    std::string toolTip, label;                                             // label: for a screen reader
};
// A link wins over a role.
std::optional<NameBadge> nameBadge(const std::optional<LinkedPlaylist> &link, PlaylistRole role);

// The node to select for foobar2000's active playlist. Nothing if one that is
// selected already stands for it: that keeps a selection of several, and of two
// nodes with one name the one that was picked.
NodePtr nodeToFollow(const PlaylistTree &tree, const std::string &activePlaylist, const Nodes &selected);

// The rows that change when another playlist plays, by foobar2000's names.
Nodes rowsOfPlaying(const PlaylistTree &tree, const std::optional<std::string> &before, const std::optional<std::string> &now);

JL_COMPONENT_END
