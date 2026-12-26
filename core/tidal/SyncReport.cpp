//
//  SyncReport.cpp
//

#include "tidal/SyncReport.h"

#include <algorithm>

JL_COMPONENT_BEGIN(tidal)

std::string_view skipDescription(SyncSkipReason reason) {
    switch (reason) {
        case SyncSkipReason::None: return "";
        case SyncSkipReason::UnclearName: return "several playlists have this name";
        case SyncSkipReason::EmptyOnTidal: return "empty on TIDAL, your tracks stay";
        case SyncSkipReason::SameTracks: return "another playlist already has the same tracks";
        case SyncSkipReason::SameTitle: return "TIDAL already has one with this title, pull first";
        case SyncSkipReason::NoLongerSynced: return "was removed on TIDAL, no longer synced";
    }
    return "";
}

SyncChange SyncChange::rename(std::string previousName, std::string name, std::int64_t added, std::int64_t removed,
                              std::optional<std::string> uuid) {
    return {.type = SyncChangeType::Rename,
            .playlistName = std::move(name),
            .previousName = std::move(previousName),
            .tracksAdded = added,
            .tracksRemoved = removed,
            .tidalUuid = std::move(uuid)};
}

SyncChange SyncChange::skip(SyncSkipReason reason, std::string name, std::optional<std::string> uuid) {
    return {.type = SyncChangeType::Skip,
            .playlistName = std::move(name),
            .tidalUuid = std::move(uuid),
            .skipReason = reason};
}

std::int64_t SyncReport::count(SyncChangeType type) const {
    return std::ranges::count(changes, type, &SyncChange::type);
}

std::string SyncReport::summary() const {
    constexpr std::pair<SyncChangeType, std::string_view> words[] = {
        {SyncChangeType::Create, " new"},
        {SyncChangeType::Rename, " moved"},
        {SyncChangeType::Update, " updated"},
        {SyncChangeType::Delete, " removed"},
        {SyncChangeType::Unlink, " no longer synced"},
        {SyncChangeType::Skip, " skipped"},
        {SyncChangeType::Unchanged, " unchanged"},
    };
    std::string s;
    for (const auto &[type, word] : words) {
        const std::int64_t n = count(type);
        if (n == 0) continue;
        if (!s.empty()) s += ", ";
        s += std::to_string(n) + std::string(word);
    }
    if (s.empty()) s = "No changes";
    if (unreadCount > 0) s += ", " + std::to_string(unreadCount) + " could not be read from TIDAL";
    return s;
}

static std::string actionOf(const SyncChange &change) {
    switch (change.type) {
        case SyncChangeType::Create: return "Create";
        case SyncChangeType::Rename: return "Move";
        case SyncChangeType::Update: return "Update";
        case SyncChangeType::Delete: return "Remove";
        case SyncChangeType::Unlink: return "Keep, gone from TIDAL";
        case SyncChangeType::Skip: return "Skip, " + std::string(skipDescription(change.skipReason));
        case SyncChangeType::Unchanged: break;
    }
    return "";
}

std::string SyncReport::details() const {
    std::string s = summary() + "\n\n";
    for (const SyncChange &change : changes) {
        if (change.type == SyncChangeType::Unchanged) continue;
        s += actionOf(change) + ": ";
        if (change.type == SyncChangeType::Rename) s += change.previousName.value_or("") + " -> ";
        s += change.playlistName;
        if (change.tracksAdded > 0) s += " (+" + std::to_string(change.tracksAdded) + ")";
        if (change.tracksRemoved > 0) s += " (-" + std::to_string(change.tracksRemoved) + ")";
        s += "\n";
    }
    return s;
}

std::string SyncReport::messageForNoChanges(std::string_view message) const {
    std::string s(unreadCount > 0 ? "No changes in what could be read" : message);
    if (unreadCount > 0) {
        s += ". " + std::to_string(unreadCount) + " playlist(s) or favorites could not be read from TIDAL";
    }
    const auto skipped = std::ranges::find(changes, SyncChangeType::Skip, &SyncChange::type);
    if (skipped == changes.end()) return s;
    s += ". Skipped " + skipped->playlistName + " (" + std::string(skipDescription(skipped->skipReason)) + ")";
    const std::int64_t others = count(SyncChangeType::Skip) - 1;
    if (others > 0) s += " and " + std::to_string(others) + " more, see the console";
    return s;
}

JL_COMPONENT_END
