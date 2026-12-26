//
//  SyncReport.h
//
//  What a playlist sync would change, and how the preview says it
//

#pragma once

#include "common/Base.h"

JL_COMPONENT_BEGIN(tidal)

enum class SyncChangeType : int {
    Create,      // New playlist
    Update,      // Track list changed
    Delete,      // Playlist removed
    Unchanged,   // No changes needed
    Rename,      // Moved or renamed on TIDAL: the local playlist previousName is renamed in place
    Unlink,      // Gone from TIDAL, but the user renamed the local playlist: it stays, no longer synced
    Skip,        // Left alone, see skipReason
};

enum class SyncSkipReason : int {
    None,
    UnclearName,      // several playlists have the name
    EmptyOnTidal,     // Pull would empty the local playlist
    SameTracks,       // a Create, but an unlinked playlist on the other side has the same tracks
    SameTitle,        // Push: TIDAL has an unlinked one with the title
    NoLongerSynced,   // Push: gone from TIDAL, kept here
};

/// The reason in words, for the preview and the log.
std::string_view skipDescription(SyncSkipReason reason);

struct SyncChange {
    SyncChangeType type = SyncChangeType::Unchanged;
    /// The playlist's name after the change (the new name for a Rename).
    std::string playlistName;
    /// Rename only: the local name before the change.
    std::optional<std::string> previousName;
    /// Track-set differences. An Update or Rename that replaces the tracks also
    /// counts the local rows that are no TIDAL track as removed, because they go
    /// with the rest. For a Rename both are 0 when the tracks already
    /// match, which makes it a pure rename with no clear and re-add.
    std::int64_t tracksAdded = 0;
    std::int64_t tracksRemoved = 0;
    std::optional<std::string> tidalUuid;
    /// GUID of the local playlist the change was planned for. Applying it acts on
    /// that playlist or on none. Missing for a Pull's Create and on hosts without
    /// playlist GUIDs, where the name identifies the playlist.
    std::optional<std::string> playlistGuid;
    SyncSkipReason skipReason = SyncSkipReason::None;

    static SyncChange rename(std::string previousName, std::string name, std::int64_t added, std::int64_t removed,
                             std::optional<std::string> uuid);
    static SyncChange skip(SyncSkipReason reason, std::string name, std::optional<std::string> uuid);

    friend bool operator==(const SyncChange &, const SyncChange &) = default;
};

struct SyncReport {
    std::vector<SyncChange> changes;
    /// Playlists and favorites lists TIDAL's answer could not be read for. They
    /// are not among the changes, or were not compared.
    std::int64_t unreadCount = 0;

    std::int64_t count(SyncChangeType type) const;
    /// "1 new, 2 moved, 1 unchanged"
    std::string summary() const;
    /// The preview: the summary and a line for each change.
    std::string details() const;
    /// What to say when there is nothing to apply: `message`, and what was
    /// skipped or could not be read.
    std::string messageForNoChanges(std::string_view message) const;
};

JL_COMPONENT_END
