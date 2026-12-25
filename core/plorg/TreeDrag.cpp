//
//  TreeDrag.cpp
//  foo_plorg
//

#include "plorg/TreeDrag.h"

#include <algorithm>
#include <utility>

JL_COMPONENT_BEGIN(plorg)

namespace {

bool isAmong(const NodePtr &node, const Nodes &nodes) {
    return std::ranges::any_of(nodes, [&](const NodePtr &n) { return n == node || isAmong(node, n->children()); });
}

// The playlist a drop goes to. It has to be in foobar2000 already.
std::optional<size_t> playlistFor(const Organizer &o, const NodePtr &target) {
    const auto index = o.find(target);
    if (!index) o.note("Drop target has no foobar2000 playlist: " + *o.tree.foobarName(*target));
    return index;
}

bool isNamedPlaylist(const Organizer &o, const NodePtr &target) {
    return target && !target->isFolder() && !o.tree.foobarName(*target)->empty();
}

} // namespace

TreeDrag::Effect TreeDrag::over(Payload payload, const NodePtr &target, bool copyKey, const ReadRows &readRows) {
    if (payload == Payload::Other) return Effect::None;
    if (payload == Payload::Nodes) {
        stopWaiting();
        return target && !target->isFolder() ? Effect::None : Effect::Move;
    }
    dragging_ = true;
    if (payload == Payload::Rows && !source_) {
        source_ = o_.playlists->active();
        if (auto rows = readRows()) rows_ = *std::move(rows);
    }
    if (target != hovered_) waitOver(target);
    if (!target || target->isFolder()) return Effect::None;
    return payload == Payload::Tracks || copyKey ? Effect::Copy : Effect::Move;
}

void TreeDrag::waitOver(const NodePtr &target) {
    stopWaiting();
    if (!target) return;
    hovered_ = target;
    timer_ = executor_->after(kHoverDelay, [this] { waited(); }, WhileTracking::Fire);
}

void TreeDrag::stopWaiting() {
    timer_.reset();
    hovered_ = nullptr;
}

// The next move of the pointer over the same row starts the wait again.
void TreeDrag::waited() {
    const NodePtr node = std::exchange(hovered_, nullptr);
    timer_.reset();
    const bool there = isAmong(node, o_.tree.roots());
    if (view_.waited) view_.waited(!there ? Waited::Gone : node->isFolder() ? Waited::Folder : Waited::Playlist);
    if (!there) return;
    if (!node->isFolder()) {
        activatePlaylist(o_, node);
    } else if (!view_.isExpanded(node)) {
        view_.expand(node);
        node->expanded = true;
        unsaved_ = true;
    }
}

bool TreeDrag::dropRows(const NodePtr &target) {
    if (!target || target->isFolder() || rows_.empty() || !dragging_ || !source_) return false;
    try {
        const auto index = o_.find(target);
        if (!index) return false;
        const size_t count = o_.playlists->trackCount(*source_);
        // The playlist may have changed since the drag began.
        std::vector<size_t> rows;
        std::ranges::copy_if(rows_, std::back_inserter(rows), [&](size_t row) { return row < count; });
        std::ranges::sort(rows);
        rows.erase(std::ranges::unique(rows).begin(), rows.end());
        return !rows.empty() && o_.playlists->copyTracks(*source_, rows, *index) > 0;
    } catch (...) {
        o_.note("Failed to handle SimPlaylist drop");
        return false;
    }
}

void TreeDrag::ended() {
    stopWaiting();
    flush();
    dragging_ = false;
    source_.reset();
    rows_.clear();
}

void TreeDrag::flush() {
    if (std::exchange(unsaved_, false)) o_.tree.save();
}

void activatePlaylist(Organizer &o, const NodePtr &playlist) {
    try {
        if (const auto index = o.find(playlist)) o.playlists->activate(*index);
    } catch (...) {
        o.note("Failed to activate playlist: " + *o.tree.foobarName(*playlist));
    }
}

bool dropTracks(Organizer &o, const NodePtr &target, const std::vector<TrackPlace> &tracks, bool allLocal) {
    if (!isNamedPlaylist(o, target) || tracks.empty()) return false;
    try {
        const auto index = playlistFor(o, target);
        if (!index) return false;
        std::vector<std::string> locations;
        for (const TrackPlace &track : tracks) locations.push_back(track.location);
        const std::string name = *o.tree.foobarName(*target);
        if (!allLocal) return o.playlists->importDropped(name, locations);

        // One that goes through the link comes back as a path, and foobar2000 takes locations.
        const std::vector<std::string> stored = o.playlists->stored(locations);
        std::vector<TrackPlace> places;
        for (size_t i = 0; i < tracks.size(); i++) {
            if (stored[i].empty()) continue;
            places.push_back({stored[i] == locations[i] ? stored[i] : "file://" + stored[i], tracks[i].subsong});
        }
        const size_t added = places.empty() ? 0 : o.playlists->addTracks(*index, o.playlists->trackCount(*index), places, true);
        if (added == 0) return false;
        o.note("Added " + std::to_string(added) + " dropped tracks to playlist: " + name);
        return true;
    } catch (...) {
        o.note("Failed to handle a dropped track list");
        return false;
    }
}

bool dropFiles(Organizer &o, const NodePtr &target, const std::vector<std::string> &paths) {
    if (!isNamedPlaylist(o, target) || paths.empty()) return false;
    try {
        return playlistFor(o, target) && o.playlists->importDropped(*o.tree.foobarName(*target), paths);
    } catch (...) {
        o.note("Failed to handle file drop");
        return false;
    }
}

JL_COMPONENT_END
