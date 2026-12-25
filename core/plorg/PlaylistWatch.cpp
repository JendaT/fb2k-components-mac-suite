//
//  PlaylistWatch.cpp
//  foo_plorg
//

#include "plorg/PlaylistWatch.h"

#include "common/Text.h"

#include <utility>

JL_COMPONENT_BEGIN(plorg)

void PlaylistWatch::later(Task task) {
    services_.executor->postMain(life_.guard(std::move(task)));
}

void PlaylistWatch::start() {
    names_.clear();
    const size_t count = services_.playlists->count();
    for (size_t i = 0; i < count; i++) {
        if (const auto id = services_.ids->at(i)) names_[*id] = services_.playlists->name(i);
    }
}

// Not if names were migrated in the meantime: the name may be an old one then.
void PlaylistWatch::tellPlaying(bool playing) {
    std::optional<std::string> name;
    if (const auto index = playing ? services_.player->playlist() : std::nullopt; index && *index < services_.playlists->count()) {
        name = text::decodeLikeNSString(services_.playlists->name(*index));
    }
    later([this, name, generation = services_.tree.migrationGeneration] {
        if (services_.tree.migrationGeneration == generation) playingChanged.notify(name);
    });
}

void PlaylistWatch::playlistActivated(size_t index) {
    later([this, index] { activeChanged.notify(index); });
}

void PlaylistWatch::playlistCreated(size_t index, const std::string &told) {
    const auto decoded = text::decodeLikeNSString(told);
    if (!decoded) return;
    const std::string &name = *decoded;
    const auto id = services_.ids->at(index);
    if (id) names_[*id] = name;
    later([this, id, name, generation = services_.tree.migrationGeneration] {
        // Made and removed before this ran: a row for it would stay for good.
        if (id && !services_.ids->find(*id)) return;
        if (services_.tree.migrationGeneration != generation) return;
        services_.tree.playlistCreated(name);
        services_.roles.place();
    });
}

void PlaylistWatch::playlistRenamed(size_t index, const std::string &told) {
    const auto decoded = text::decodeLikeNSString(told);
    if (!decoded) return;
    const std::string &name = *decoded;
    // Now, not later: the index can be another playlist's by then, as a sync may
    // rename and remove playlists in one go.
    const auto id = services_.ids->at(index);
    std::optional<std::string> before;
    if (id) {
        if (const auto known = names_.find(*id); known != names_.end()) before = known->second;
        names_[*id] = name;
    }
    // The tree finds the row that is played by its name.
    if (services_.player->playlist() == index) tellPlaying(services_.player->isPlaying());

    // The organizer's own renames match the tree already.
    if (services_.tree.ownRenameInProgress() || !id) return;
    if (!before) return services_.log->line("Rename not followed, previous name unknown: " + name);
    const auto old = text::decodeLikeNSString(*before);
    if (!old || *old == name) return;
    later([this, before = *old, name, generation = services_.tree.migrationGeneration] {
        if (services_.tree.migrationGeneration == generation) services_.tree.playlistRenamed(before, name);
    });
}

void PlaylistWatch::playlistsRemoved(size_t before, size_t after) {
    later([this, before, after] {
        services_.log->line("Playlists removed, count changed from " + std::to_string(before) + " to " + std::to_string(after));
    });
}

JL_COMPONENT_END
