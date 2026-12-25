//
//  TreeOps.h
//  foo_plorg
//
//  Finding, merging and renaming in the organizer's tree. Names compare
//  exactly: a composed and a decomposed letter are two names.
//

#pragma once

#include "plorg/PlaylistNode.h"

#include <span>
#include <string>
#include <string_view>

JL_COMPONENT_BEGIN(plorg)

// The first playlist of this name, at any depth.
NodePtr findPlaylist(std::string_view name, const Nodes &nodes);

// The folder of this name among nodes, not below them.
NodePtr folderNamed(std::string_view name, const Nodes &nodes);

// Path-aware lookup: all components but the last are folders, the last is the
// playlist in the final one. Nothing if one of them is missing.
// Folders of one name side by side (from an imported tree) would hide each
// other, so this first moves what is in the later ones into the first; the
// later ones stay, empty. findFolderAt does the same.
NodePtr findPlaylistAt(std::span<const std::string> components, const Nodes &roots);

// Every component is a folder.
NodePtr findFolderAt(std::span<const std::string> components, const Nodes &roots);

// The folder that all components but the last lead to, with the ones made that
// are missing. Nothing if there is only one component.
NodePtr folderFor(std::span<const std::string> components, Nodes &roots, const MakeNode &make);

// Puts nodes into parent, or at the top if there is none. Folders merge by
// name; a playlist is left out if there is one of its name anywhere below
// roots. The number of nodes added, what is in the folders included.
int64_t mergeNodes(const Nodes &nodes, const NodePtr &parent, Nodes &roots);

// All of them, at every depth.
int64_t countNodes(const Nodes &nodes);

// The playlist for a foobar2000 name. A path-encoded name resolves by its path;
// a one-part name prefers a playlist at the top, then one anywhere. Last resort:
// a playlist whose name is the whole string.
NodePtr findPlaylistForFoobarName(std::string_view foobarName, const Nodes &roots);

// Takes a node out of its folder, or out of roots if it has none.
void detach(const NodePtr &node, Nodes &roots);

// Follows a foobar2000 playlist renamed outside the organizer.
// Without decodePath the node keeps its place and takes newName as its name.
// With it the node moves under the folders newName encodes, missing ones are
// made, and it takes the last component as its name; if the folder doesn't
// change, the node keeps its position.
// If another playlist already sits where newName points, that node is kept and
// the old one is removed.
// Returns the node that now stands for the playlist, or nothing if there is no
// node for oldName (the tree is left unchanged).
NodePtr followRename(std::string_view oldName, std::string_view newName, bool decodePath, Nodes &roots,
                     const MakeNode &make = makeNode);

JL_COMPONENT_END
