//
//  PlaylistNode.h
//  foo_plorg
//
//  A folder or a playlist in the organizer's tree. Main thread only.
//

#pragma once

#include "common/Base.h"

#include <cstdint>
#include <functional>
#include <memory>
#include <string>
#include <string_view>
#include <vector>

JL_COMPONENT_BEGIN(plorg)

class PlaylistNode;
using NodePtr = std::shared_ptr<PlaylistNode>;
using Nodes = std::vector<NodePtr>;

class PlaylistNode {
public:
    enum class Kind { Folder, Playlist };

    PlaylistNode(Kind kind, std::string name) : name(std::move(name)), kind_(kind) {}
    virtual ~PlaylistNode();
    PlaylistNode(const PlaylistNode &) = delete;
    PlaylistNode &operator=(const PlaylistNode &) = delete;

    std::string name;
    bool expanded = false;  // of a folder

    bool isFolder() const { return kind_ == Kind::Folder; }
    const Nodes &children() const { return children_; }
    PlaylistNode *parent() const { return parent_; }  // none at the top and out of the tree

    // A playlist takes no children: on one these do nothing. A node isn't taken
    // out of the place where it was before. insert corrects an index that is
    // out of range, removeAt and childAt ignore it.
    void add(const NodePtr &child);
    void insert(const NodePtr &child, int64_t index);
    void remove(const NodePtr &child);  // child has no parent then, wherever it was
    void removeAt(int64_t index);
    NodePtr childAt(int64_t index) const;
    void reorder(Nodes children) { children_ = std::move(children); }  // the same ones
    Nodes takeChildren();
    void clearParent() { parent_ = nullptr; }

    // The last part of a path-encoded name for a playlist in a folder, else the
    // name; its guillemets stay doubled.
    std::string displayName() const;
    std::string path() const;  // "Folder/Subfolder/Playlist"

    // %node_name%, %count%, %is_folder% and $if(condition,then,else), where any
    // text that isn't empty is true. itemCount: of the playlist, a folder counts
    // its children. The name goes in before $if is evaluated, so a comma, quote
    // or parenthesis in it takes part. An empty format gives the name.
    std::string formatted(std::string_view format, int64_t itemCount) const;

private:
    const Kind kind_;
    Nodes children_;
    PlaylistNode *parent_ = nullptr;
};

// Makes the nodes that the code of the tree adds. A platform whose controls
// know a row by its object gives one that makes a node with that object.
using MakeNode = std::function<NodePtr(PlaylistNode::Kind, std::string name)>;
NodePtr makeNode(PlaylistNode::Kind kind, std::string name);

JL_COMPONENT_END
