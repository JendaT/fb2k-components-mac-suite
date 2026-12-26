//
//  TreeCommands.cpp
//  foo_plorg
//

#include "plorg/TreeCommands.h"

#include "common/Text.h"
#include "plorg/TreeOps.h"

#include <algorithm>
#include <utility>

JL_COMPONENT_BEGIN(plorg)

namespace {

using Kind = PlaylistNode::Kind;

int64_t indexOf(const NodePtr &node, const Nodes &siblings) {
    return std::ranges::find(siblings, node) - siblings.begin();
}

NodePtr nodeAt(const std::string &path, const Nodes &nodes) {
    for (const NodePtr &node : nodes) {
        if (node->path() == path) return node;
        if (NodePtr below = nodeAt(path, node->children())) return below;
    }
    return nullptr;
}

bool isIn(const PlaylistNode *node, const PlaylistNode &folder) {
    while (node && node != &folder) node = node->parent();
    return node != nullptr;
}

} // namespace

// --- New

void TreeCommands::insertBeside(const NodePtr &clicked, const NodePtr &node) {
    if (!clicked) {
        o_.tree.addRoot(node);
    } else if (clicked->isFolder()) {
        clicked->add(node);
    } else if (PlaylistNode *folder = clicked->parent()) {
        folder->insert(node, indexOf(clicked, folder->children()) + 1);
    } else {
        o_.tree.insertRoot(node, indexOf(clicked, o_.tree.roots()) + 1);
    }
}

NewNode TreeCommands::newFolder(const NodePtr &clicked) {
    const NodePtr node = o_.make(Kind::Folder, "New Folder");
    insertBeside(clicked, node);
    o_.tree.save();
    return {node, clicked && clicked->isFolder() ? clicked.get() : nullptr};
}

std::optional<NewNode> TreeCommands::newPlaylist(const NodePtr &clicked) {
    static const std::string kName = "New Playlist";
    try {
        const NodePtr node = o_.make(Kind::Playlist, kName);
        insertBeside(clicked, node);
        for (int suffix = 1; o_.find(node); suffix++) node->name = kName + ' ' + std::to_string(suffix);
        o_.playlists->create(*o_.tree.foobarName(*node));
        o_.tree.save();
        return NewNode{node, node->parent()};
    } catch (...) {
        o_.note("Failed to create playlist");
        return std::nullopt;
    }
}

// --- Delete

DeleteQuestion TreeCommands::deleteQuestion(const Nodes &nodes) {
    const auto folders = std::ranges::count_if(nodes, [](const NodePtr &n) { return n->isFolder(); });
    const auto playlists = static_cast<int64_t>(nodes.size()) - folders;
    DeleteQuestion out;
    out.canDeleteContents = std::ranges::any_of(nodes, [](const NodePtr &n) { return !n->children().empty(); });
    out.canKeep = out.canDeleteContents || playlists > 0;
    out.prompt.buttons = {"Delete", "Cancel"};
    out.prompt.cancel = 1;
    out.prompt.warning = true;
    if (nodes.size() > 1) {
        std::string what = folders > 0 ? text::counted(folders, "folder", "folders") : "";
        if (playlists > 0) what += (what.empty() ? "" : " and ") + text::counted(playlists, "playlist", "playlists");
        out.prompt.title = "Delete " + what + '?';
        out.prompt.message = "Playlists will be deleted from foobar2000.";
        return out;
    }
    const PlaylistNode &node = *nodes.front();
    if (!node.isFolder()) {
        out.prompt.title = "Delete \"" + node.name + "\"?";
        out.prompt.message = "The playlist will be deleted from foobar2000.";
        return out;
    }
    out.prompt.title = "Delete folder \"" + node.name + "\"?";
    out.prompt.message = node.children().empty()
        ? "The folder is empty."
        : "The folder will be removed and playlists inside will be moved to the parent folder. Check \"" + std::string(kDeleteContents) +
              "\" to delete them from foobar2000.";
    return out;
}

void TreeCommands::remove(const Nodes &nodes, bool keepPlaylists, bool withContents) {
    // The last first: of a folder and what is in it, both selected, the inner one goes first.
    for (size_t i = nodes.size(); i-- > 0;) {
        const NodePtr &node = nodes[i];
        PlaylistNode *folder = node->parent();
        if (!keepPlaylists) removePlaylists(node, withContents);
        if (node->isFolder() && !withContents) {
            // Their playlists keep the names with the path in it.
            for (const NodePtr &child : node->takeChildren()) {
                if (folder) folder->add(child);
                else o_.tree.appendRoot(child);
            }
        }
        if (folder) folder->remove(node);
        else o_.tree.removeRoot(node);
    }
    o_.tree.save();
}

void TreeCommands::removePlaylists(const NodePtr &node, bool withContents) {
    if (node->isFolder()) {
        if (!withContents) return;
        for (const NodePtr &child : Nodes(node->children())) removePlaylists(child, true);
        return;
    }
    try {
        const auto index = o_.find(node);
        if (!index) return;
        o_.playlists->remove(*index);
        o_.note("Deleted playlist: " + *o_.tree.foobarName(*node));
    } catch (...) {
        o_.note("Failed to delete playlist from foobar2000");
    }
}

// --- Sort

void TreeCommands::sort(const NodePtr &folder, bool ascending, const CompareNames &compare) {
    if (!folder || !folder->isFolder()) return;
    Nodes sorted = folder->children();
    std::ranges::stable_sort(sorted, [&](const NodePtr &a, const NodePtr &b) {
        const int order = compare(a->name, b->name);
        return ascending ? order < 0 : order > 0;
    });
    folder->reorder(std::move(sorted));
    o_.tree.save();
}

// --- Move and rename

void TreeCommands::collectNames(const NodePtr &node, OldNames &out) const {
    if (node->isFolder()) {
        for (const NodePtr &child : node->children()) collectNames(child, out);
        return;
    }
    const std::string name = *o_.tree.foobarName(*node);
    const auto known = std::ranges::find(out, node, &OldNames::value_type::first);
    if (known == out.end()) out.emplace_back(node, name);
    else known->second = name;
}

void TreeCommands::renamePlaylists(const OldNames &old) {
    try {
        for (const auto &[node, oldName] : old) {
            const std::string name = *o_.tree.foobarName(*node);
            if (name == oldName) continue;
            if (const auto index = o_.playlists->find(oldName)) o_.tree.renamePlaylist(*index, name);
        }
    } catch (...) {
        o_.note("Failed to rename descendant playlists");
    }
}

void TreeCommands::move(const std::vector<std::string> &paths, const NodePtr &folder, int64_t index) {
    const bool encoding = o_.encodingEnabled();
    if (encoding) o_.tree.migrationGeneration++;
    OldNames old;
    for (const std::string &path : paths) {
        // Two nodes can have one path: then the first one moves.
        const NodePtr node = nodeAt(path, o_.tree.roots());
        if (!node || isIn(folder.get(), *node)) continue;
        if (encoding) collectNames(node, old);
        o_.tree.move(node, folder, index++);
    }
    renamePlaylists(old);
}

std::optional<std::string> TreeCommands::rename(const NodePtr &node, std::string_view typed) {
    const std::string name(text::trim(typed)), shown = leafName(*node);
    if (name.empty()) return shown;
    if (name == shown) {
        if (shown == node->name) return std::nullopt;
        node->name = shown;  // without the path of an old import
        o_.tree.save();
        return std::nullopt;
    }
    if (!node->isFolder()) {
        const std::string oldName = *o_.tree.foobarName(*node);
        node->name = name;
        try {
            if (const auto index = o_.playlists->find(oldName)) o_.tree.renamePlaylist(*index, *o_.tree.foobarName(*node));
        } catch (...) {
            o_.note("Failed to rename playlist");
        }
    } else {
        OldNames old;
        if (o_.encodingEnabled()) {
            collectNames(node, old);
            o_.tree.migrationGeneration++;
        }
        node->name = name;
        renamePlaylists(old);
    }
    o_.tree.save();
    return std::nullopt;
}

void TreeCommands::exportTree(const std::string &file) const {
    const std::string yaml = o_.tree.text();
    const ByteView data(reinterpret_cast<const uint8_t *>(yaml.data()), yaml.size());
    // Written beside it and moved there.
    const auto replace = [&]() -> Status {
        const std::string temporary = o_.in(path::parent(file, o_.style), ".jl-" + Uuid::random().text(false) + ".tmp");
        Status done = o_.files->write(temporary, data, {.atomic = false, .createNew = true});
        if (done) done = o_.files->replaceFile(temporary, file);
        if (!done) (void)o_.files->remove(temporary);
        return done;
    };
    const Result<FileInfo> old = o_.files->stat(file, false);
    const bool isLink = old && old.value().type == FileInfo::Type::Link;
    Status saved = isLink ? replace() : o_.files->write(file, data);
    // The folder may refuse it as well; then the first reason is the one to tell.
    if (!isLink && old && !saved && saved.error().kind == ErrorKind::Denied && replace()) saved = std::monostate{};
    o_.note(saved ? "Tree exported successfully" : "Failed to export tree: " + saved.error().message);
}

JL_COMPONENT_END
