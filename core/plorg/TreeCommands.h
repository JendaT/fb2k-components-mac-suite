//
//  TreeCommands.h
//  foo_plorg
//
//  What the user does to the tree: new, rename, delete, sort and move. Each
//  keeps foobar2000's playlists in step and saves the tree. The view then shows
//  the tree again.
//

#pragma once

#include "plorg/Organizer.h"

#include <functional>
#include <optional>
#include <string>
#include <string_view>
#include <vector>

JL_COMPONENT_BEGIN(plorg)

// Below 0, 0 or above it: how the user's language sorts names, with digit runs as numbers.
using CompareNames = std::function<int(std::string_view, std::string_view)>;

struct DeleteQuestion {
    Prompt prompt;  // the first button deletes
    // Check boxes, off at first: kKeepPlaylists, then kDeleteContents.
    bool canKeep = false, canDeleteContents = false;
};
inline constexpr std::string_view kKeepPlaylists = "Keep playlists in foobar2000";
inline constexpr std::string_view kDeleteContents = "Also delete all playlists inside folders";

struct NewNode {
    NodePtr node;                    // to be renamed now
    PlaylistNode *folder = nullptr;  // to be expanded, if there is one
};

class TreeCommands {
public:
    explicit TreeCommands(Organizer &o) : o_(o) {}

    // At the end of a folder that was clicked, after a playlist, or at the end of the tree.
    NewNode newFolder(const NodePtr &clicked);
    // Nothing if foobar2000 failed. The node is in the tree then, too.
    std::optional<NewNode> newPlaylist(const NodePtr &clicked);

    static DeleteQuestion deleteQuestion(const Nodes &nodes);
    // What is in a folder moves up, unless its contents go too.
    void remove(const Nodes &nodes, bool keepPlaylists, bool withContents);

    // What is in the folder, not deeper. The top can't be sorted.
    void sort(const NodePtr &folder, bool ascending, const CompareNames &compare);

    // paths: of the nodes, as they were when the drag began. No folder: the top.
    void move(const std::vector<std::string> &paths, const NodePtr &folder, int64_t index);

    // A text that the field has to show again, if the typed one is no name.
    std::optional<std::string> rename(const NodePtr &node, std::string_view typed);

    // The tree as it is stored, in place of a file or link of that name, also of a read-only one: the user has agreed
    // to that in the system's panel. How it went is only logged.
    void exportTree(const std::string &file) const;

private:
    using OldNames = std::vector<std::pair<NodePtr, std::string>>;
    void insertBeside(const NodePtr &clicked, const NodePtr &node);
    void collectNames(const NodePtr &node, OldNames &out) const;
    void renamePlaylists(const OldNames &old);
    void removePlaylists(const NodePtr &node, bool withContents);

    Organizer &o_;
};

JL_COMPONENT_END
