//
//  TreeOps.cpp
//  foo_plorg
//

#include "plorg/TreeOps.h"

#include "plorg/PathCodec.h"

#include <algorithm>
#include <map>
#include <vector>

JL_COMPONENT_BEGIN(plorg)

namespace {

void add(const NodePtr &node, const NodePtr &parent, Nodes &roots) {
    if (parent) parent->add(node);
    else roots.push_back(node);
}

NodePtr playlistNamed(std::string_view name, const Nodes &nodes) {
    for (const NodePtr &node : nodes) {
        if (!node->isFolder() && node->name == name) return node;
    }
    return nullptr;
}

void foldDuplicateFolders(const Nodes &nodes) {
    std::map<std::string, NodePtr> firsts;
    for (const NodePtr &node : nodes) {
        if (!node->isFolder()) continue;
        const auto [first, isNew] = firsts.try_emplace(node->name, node);
        if (isNew) continue;
        for (const NodePtr &child : node->takeChildren()) first->second->add(child);
    }
    for (const auto &[name, folder] : firsts) foldDuplicateFolders(folder->children());
}

} // namespace

NodePtr findPlaylist(std::string_view name, const Nodes &nodes) {
    for (const NodePtr &node : nodes) {
        if (!node->isFolder() && node->name == name) return node;
        if (NodePtr found = findPlaylist(name, node->children())) return found;
    }
    return nullptr;
}

NodePtr folderNamed(std::string_view name, const Nodes &nodes) {
    for (const NodePtr &node : nodes) {
        if (node->isFolder() && node->name == name) return node;
    }
    return nullptr;
}

NodePtr findFolderAt(std::span<const std::string> components, const Nodes &roots) {
    if (components.empty()) return nullptr;
    foldDuplicateFolders(roots);
    NodePtr folder;
    for (const std::string &component : components) {
        folder = folderNamed(component, folder ? folder->children() : roots);
        if (!folder) return nullptr;
    }
    return folder;
}

NodePtr findPlaylistAt(std::span<const std::string> components, const Nodes &roots) {
    if (components.empty()) return nullptr;
    const auto folders = components.first(components.size() - 1);
    if (folders.empty()) {
        foldDuplicateFolders(roots);
        return playlistNamed(components.back(), roots);
    }
    const NodePtr folder = findFolderAt(folders, roots);
    return folder ? playlistNamed(components.back(), folder->children()) : nullptr;
}

NodePtr folderFor(std::span<const std::string> components, Nodes &roots, const MakeNode &make) {
    NodePtr folder;
    for (size_t i = 0; i + 1 < components.size(); i++) {
        NodePtr next = folderNamed(components[i], folder ? folder->children() : roots);
        if (!next) {
            next = make(PlaylistNode::Kind::Folder, components[i]);
            add(next, folder, roots);
        }
        folder = next;
    }
    return folder;
}

int64_t mergeNodes(const Nodes &nodes, const NodePtr &parent, Nodes &roots) {
    int64_t count = 0;
    foldDuplicateFolders(parent ? parent->children() : roots);
    for (const NodePtr &node : nodes) {
        if (!node->isFolder()) {
            if (findPlaylist(node->name, roots)) continue;
            add(node, parent, roots);
            count++;
        } else if (const NodePtr existing = folderNamed(node->name, parent ? parent->children() : roots)) {
            count += mergeNodes(node->children(), existing, roots);
        } else {
            add(node, parent, roots);
            count += 1 + countNodes(node->children());
        }
    }
    return count;
}

int64_t countNodes(const Nodes &nodes) {
    int64_t count = static_cast<int64_t>(nodes.size());
    for (const NodePtr &node : nodes) count += countNodes(node->children());
    return count;
}

NodePtr findPlaylistForFoobarName(std::string_view foobarName, const Nodes &roots) {
    if (foobarName.empty()) return nullptr;
    const std::vector<std::string> components = splitEncodedName(foobarName);
    NodePtr node = findPlaylistAt(components, roots);
    if (!node && components.size() == 1) node = findPlaylist(components[0], roots);
    return node ? node : findPlaylist(foobarName, roots);
}

void detach(const NodePtr &node, Nodes &roots) {
    const NodePtr kept = node;  // the argument may be the one in roots
    if (PlaylistNode *parent = kept->parent()) parent->remove(kept);
    else std::erase(roots, kept);
}

NodePtr followRename(std::string_view oldName, std::string_view newName, bool decodePath, Nodes &roots, const MakeNode &make) {
    if (oldName.empty() || newName.empty() || oldName == newName) return nullptr;

    const NodePtr node = findPlaylistForFoobarName(oldName, roots);
    if (!node) return nullptr;

    // Flat names: any playlist already called newName stands for the same one.
    const std::vector<std::string> components = decodePath ? splitEncodedName(newName) : std::vector<std::string>{std::string(newName)};
    if (components.back().empty()) return nullptr;
    const NodePtr existing = decodePath ? findPlaylistAt(components, roots) : findPlaylist(newName, roots);
    if (existing && existing != node) {
        detach(node, roots);
        return existing;
    }

    if (decodePath) {
        const NodePtr folder = folderFor(components, roots, make);
        if (node->parent() != folder.get()) {
            detach(node, roots);
            add(node, folder, roots);
        }
    }
    node->name = components.back();
    return node;
}

JL_COMPONENT_END
