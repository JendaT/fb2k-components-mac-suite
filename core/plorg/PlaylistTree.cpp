//
//  PlaylistTree.cpp
//  foo_plorg
//

#include "plorg/PlaylistTree.h"

#include "common/Json.h"
#include "common/Text.h"
#include "plorg/PathCodec.h"
#include "plorg/PlainSearch.h"
#include "plorg/PlorgSettings.h"
#include "plorg/TreeOps.h"
#include "plorg/TreeText.h"

#include <algorithm>
#include <map>
#include <utility>

JL_COMPONENT_BEGIN(plorg)

namespace {

using Kind = TreeChange::Kind;

std::vector<std::string> componentsOf(const PlaylistNode &node) {
    std::vector<std::string> out;
    for (const PlaylistNode *n = &node; n; n = n->parent()) out.push_back(n->name);
    std::reverse(out.begin(), out.end());
    return out;
}

std::string encodedNameOf(const PlaylistNode &playlist) {
    return encodedName(componentsOf(playlist));
}

void collectEncoded(const Nodes &nodes, Nodes &out) {
    for (const NodePtr &node : nodes) {
        if (node->isFolder()) collectEncoded(node->children(), out);
        else if (contains(node->name, kPathSeparator)) out.push_back(node);
    }
}

void countNames(const Nodes &nodes, std::map<std::string, int64_t> &out) {
    for (const NodePtr &node : nodes) {
        if (node->isFolder()) countNames(node->children(), out);
        else out[node->name]++;
    }
}

} // namespace

PlaylistTree::PlaylistTree(Services services)
    : nodeFormat(settings::kDefaultNodeFormat), services_(std::move(services)) {}

bool PlaylistTree::encodingEnabled() const {
    return services_.settings->getBool(settings::kPathEncodedNames, settings::kDefaultPathEncodedNames);
}

void PlaylistTree::tell(TreeChange change) {
    services_.executor->postMain(life_.guard([this, change = std::move(change)] { changed.notify(change); }));
}

// --- Changes by the user

void PlaylistTree::appendRoot(const NodePtr &node) {
    if (!node) return;
    node->clearParent();
    roots_.push_back(node);
}

void PlaylistTree::addRoot(const NodePtr &node) {
    insertRoot(node, static_cast<int64_t>(roots_.size()));
}

void PlaylistTree::insertRoot(const NodePtr &node, int64_t index) {
    if (!node) return;
    index = std::clamp<int64_t>(index, 0, static_cast<int64_t>(roots_.size()));
    node->clearParent();
    roots_.insert(roots_.begin() + index, node);
    tell({Kind::Insert, node, index});
    save();
}

void PlaylistTree::removeRoot(const NodePtr &node) {
    const auto found = std::find(roots_.begin(), roots_.end(), node);
    if (found == roots_.end()) return;
    const NodePtr kept = node;  // the argument may be the one in roots_
    const int64_t index = found - roots_.begin();
    roots_.erase(found);
    tell({Kind::Remove, kept, index});
    save();
}

void PlaylistTree::move(const NodePtr &node, const NodePtr &newParent, int64_t index) {
    if (!node) return;
    const NodePtr kept = node, parent = newParent;
    detach(kept, roots_);
    if (parent) {
        parent->insert(kept, index);
    } else {
        index = std::clamp<int64_t>(index, 0, static_cast<int64_t>(roots_.size()));
        roots_.insert(roots_.begin() + index, kept);
    }
    tell({Kind::Move, kept, index});
    save();
}

// --- Search

NodePtr PlaylistTree::findPlaylistNamed(std::string_view name) const {
    return findPlaylist(name, roots_);
}

NodePtr PlaylistTree::findFolder(std::span<const std::string> components) const {
    return findFolderAt(components, roots_);
}

NodePtr PlaylistTree::findFolderAtPath(std::string_view path) const {
    return findFolderAt(splitAt(path, "/"), roots_);
}

std::optional<std::string> PlaylistTree::foobarName(const PlaylistNode &node) const {
    if (node.isFolder()) return std::nullopt;
    return encodingEnabled() ? encodedNameOf(node) : node.name;
}

NodePtr PlaylistTree::findPlaylistForFoobarName(std::string_view foobarName) const {
    if (foobarName.empty()) return nullptr;
    const std::vector<std::string> components = splitEncodedName(foobarName);
    return components.size() == 1 ? findPlaylist(components[0], roots_) : findPlaylistAt(components, roots_);
}

// --- Encoded names

bool PlaylistTree::renamePlaylist(size_t index, const std::string &name) {
    if (name.empty()) return false;
    // The callback runs inside the rename.
    struct Scope {
        int &depth;
        explicit Scope(int &d) : depth(d) { ++depth; }
        ~Scope() { --depth; }
    } scope(ownRenames_);
    return services_.playlists->rename(index, name);
}

void PlaylistTree::migrateToEncodedNames() {
    migrationGeneration++;
    try {
        migrateTo(roots_);
    } catch (...) {
        log("Exception during migration to path-encoded names");
    }
}

// By value, here and below: foobar2000 calls others while it renames.
void PlaylistTree::migrateTo(Nodes nodes) {
    for (const NodePtr &node : nodes) {
        if (node->isFolder()) {
            migrateTo(node->children());
            continue;
        }
        if (!node->parent()) continue;  // its name has no path
        const std::string oldName = node->name, newName = encodedNameOf(*node);
        if (oldName == newName) continue;
        const auto index = services_.playlists->find(oldName);
        if (!index) {
            log("Migration: playlist not found: " + oldName);
            continue;
        }
        renamePlaylist(*index, newName);
        log("Migrated: " + oldName + " -> " + newName);
    }
}

void PlaylistTree::migrateFromEncodedNames() {
    migrationGeneration++;
    try {
        migrateFrom(roots_);
    } catch (...) {
        log("Exception during migration from path-encoded names");
    }
}

void PlaylistTree::migrateFrom(Nodes nodes) {
    for (const NodePtr &node : nodes) {
        if (node->isFolder()) {
            migrateFrom(node->children());
            continue;
        }
        if (!node->parent()) continue;
        const std::string encoded = encodedNameOf(*node);
        const auto index = services_.playlists->find(encoded);
        if (!index) {
            log("Migration: encoded playlist not found: " + encoded);
            continue;
        }
        const auto existing = services_.playlists->find(node->name);
        if (existing && existing != index) node->name = uniqueName(node->name);
        const std::string leaf = node->name;
        renamePlaylist(*index, leaf);
        log("Unmigrated: " + encoded + " -> " + leaf);
    }
}

std::string PlaylistTree::uniqueName(const std::string &name) const {
    std::string candidate = name;
    for (int suffix = 2; services_.playlists->find(candidate); suffix++) candidate = name + " (" + std::to_string(suffix) + ')';
    return candidate;
}

int64_t PlaylistTree::countCollisions() const {
    std::map<std::string, int64_t> counts;
    countNames(roots_, counts);
    int64_t out = 0;
    for (const auto &[name, count] : counts) out += count > 1 ? count : 0;
    return out;
}

void PlaylistTree::repairCorruptedNames() {
    if (!encodingEnabled() || std::exchange(repairTried_, true)) return;
    if (services_.settings->getBool(settings::kNamesRepaired, false)) return;
    try {
        const int64_t repaired = repair(roots_);
        if (repaired > 0) log("Repaired " + std::to_string(repaired) + " corrupted foobar playlist names");
        services_.settings->setBool(settings::kNamesRepaired, true);
    } catch (...) {
        log("Exception during repairCorruptedFoobarNames");
    }
}

// The old version took a whole encoded name ("music.hq » Ambient") for the name
// of the playlist in its folder, escaped it and put the path before it once
// more: "music.hq » music.hq »» Ambient".
int64_t PlaylistTree::repair(Nodes nodes) {
    int64_t repaired = 0;
    for (const NodePtr &node : nodes) {
        if (node->isFolder()) {
            repaired += repair(node->children());
            continue;
        }
        if (!node->parent()) continue;
        const std::string expected = encodedNameOf(*node);
        if (services_.playlists->find(expected)) continue;

        std::vector<std::string> components = componentsOf(*node);
        components.back() = expected;
        const std::string corrupted = encodedName(components);
        const auto index = services_.playlists->find(corrupted);
        if (!index) continue;
        renamePlaylist(*index, expected);
        log("Repaired: " + corrupted + " -> " + expected);
        repaired++;
    }
    return repaired;
}

// --- foobar2000's playlists

std::optional<std::string> PlaylistTree::playlistName(size_t index) const {
    std::optional<std::string> name = text::decodeLikeNSString(services_.playlists->name(index));
    return name && !name->empty() ? name : std::nullopt;
}

bool PlaylistTree::isTracked(const std::string &foobarName) const {
    return findPlaylistForFoobarName(foobarName) || findPlaylist(foobarName, roots_);
}

// Into the folders of its path, which are made if they are missing, also while
// path-encoded names are off: a name that has a path is encoded.
void PlaylistTree::addPlaylist(const std::string &foobarName) {
    const std::vector<std::string> components = splitEncodedName(foobarName);
    if (components.size() == 1) {
        appendRoot(services_.make(PlaylistNode::Kind::Playlist, foobarName));
        return;
    }
    const NodePtr folder = folderFor(components, roots_, services_.make);
    folder->add(services_.make(PlaylistNode::Kind::Playlist, components.back()));
}

void PlaylistTree::playlistCreated(const std::string &name) {
    if (!isTracked(name)) addPlaylist(name);
}

void PlaylistTree::playlistRenamed(const std::string &oldName, const std::string &newName) {
    const bool decode = encodingEnabled() || contains(newName, kPathSeparator);
    if (!followRename(oldName, newName, decode, roots_, services_.make)) return;
    log("Followed rename: " + oldName + " -> " + newName);
    tell({});  // folders may have been made, and a node moved or removed
    save();
}

void PlaylistTree::playlistDeleted(const std::string &name) {
    const NodePtr node = findPlaylist(name, roots_);
    if (!node) return;
    detach(node, roots_);
    tell({Kind::Remove, node});
    save();
}

void PlaylistTree::sync() {
    int64_t added = 0;
    const size_t count = services_.playlists->count();
    for (size_t i = 0; i < count; i++) {
        const auto name = playlistName(i);
        if (!name || isTracked(*name)) continue;
        addPlaylist(*name);
        added++;
    }
    if (added > 0) {
        log("Synced " + std::to_string(added) + " missing playlists");
        tell({});
        save();
    }
    relocateEncodedNodes();
}

// An import once stored whole encoded names as the names of playlists. They go
// where the name says, or away if that playlist is there already.
void PlaylistTree::relocateEncodedNodes() {
    Nodes encoded;
    collectEncoded(roots_, encoded);
    for (const NodePtr &node : encoded) {
        const std::string name = node->name;
        const std::vector<std::string> components = splitEncodedName(name);
        detach(node, roots_);
        const NodePtr folder = folderFor(components, roots_, services_.make);
        const std::string &leaf = components.back();
        const bool exists = std::ranges::any_of(folder->children(), [&](const NodePtr &n) { return !n->isFolder() && n->name == leaf; });
        if (exists) continue;
        node->name = leaf;
        folder->add(node);
        log("Relocated misplaced node: " + name + " -> " + leaf + " in folder " + folder->name);
    }
    if (encoded.empty()) return;
    save();
    tell({});
}

// --- File

std::string PlaylistTree::text() const {
    return treeText(roots_, nodeFormat);
}

void PlaylistTree::save() {
    services_.file->save(text());
}

bool PlaylistTree::parse(std::string_view text) {
    TreeFileContent content = parseTreeFile(text, services_.make);
    if (content.nodeFormat) nodeFormat = *content.nodeFormat;
    if (content.roots.empty()) return false;
    roots_ = std::move(content.roots);
    return true;
}

void PlaylistTree::load() {
    std::optional<std::string> text = services_.file->load();
    if (text) text = text::decodeLikeNSString(*text);
    if (text && parse(*text)) {
        log("Loaded tree from " + services_.file->path());
        relocateEncodedNodes();
        tell({});
    } else if (loadOld()) {
        relocateEncodedNodes();
        save();
        tell({});
    } else {
        createDefault();
    }
}

bool PlaylistTree::loadOld() {
    const std::string old = textSetting(*services_.settings, settings::kOldTree);
    if (old.empty()) return false;
    if (parse(old)) {
        log("Migrated tree from configStore to file");
        return true;
    }
    const Result<Json> json = parseJson(old);
    if (!json || !json.value().asObject()) return false;
    if (const Json *format = json.value().find("nodeFormat"); format && format->asString()) nodeFormat = *format->asString();
    const Json *tree = json.value().find("tree");
    if (const Json::Array *nodes = tree ? tree->asArray() : nullptr) {
        roots_.clear();
        for (const Json &item : *nodes) appendRoot(nodeFromJson(item, services_.make));
    }
    log("Migrated tree from JSON configStore to YAML file");
    return true;
}

void PlaylistTree::createDefault() {
    roots_.clear();
    nodeFormat = settings::kDefaultNodeFormat;
    const size_t count = services_.playlists->count();
    for (size_t i = 0; i < count; i++) {
        if (auto name = playlistName(i)) appendRoot(services_.make(PlaylistNode::Kind::Playlist, *std::move(name)));
    }
    log("Imported " + std::to_string(count) + " existing playlists");
    tell({});
    save();
}

JL_COMPONENT_END
