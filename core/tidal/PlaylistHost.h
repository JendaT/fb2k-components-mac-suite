//
//  PlaylistHost.h
//
//  The host's playlists as the sync uses them. Main thread only.
//

#pragma once

#include "tidal/PlaylistRows.h"

JL_COMPONENT_BEGIN(tidal)

class PlaylistHost {
public:
    virtual ~PlaylistHost() = default;

    /// Every playlist, in order, without its trackIds.
    virtual std::vector<LocalPlaylist> playlists() = 0;
    virtual std::vector<PlaylistRow> rows(std::size_t index) = 0;
    virtual std::size_t rowCount(std::size_t index) = 0;
    /// Empty when it is no UTF-8.
    virtual std::string name(std::size_t index) = 0;
    /// As the sync map has it; missing on a host without playlist GUIDs.
    virtual std::optional<std::string> guid(std::size_t index) = 0;
    virtual std::optional<std::size_t> findGuid(const std::string &guid) = 0;
    /// The first one with exactly this name, other than `except`.
    virtual std::optional<std::size_t> findName(std::string_view name, std::optional<std::size_t> except = {}) = 0;

    /// At the end. Nothing when the host refuses.
    virtual std::optional<std::size_t> create(const std::string &name) = 0;
    /// The sync's own lock is lifted for it: it stands against removing and
    /// renaming, and is put back only after a rename.
    virtual bool remove(std::size_t index) = 0;
    virtual bool rename(std::size_t index, const std::string &name) = 0;
    /// Marks the playlist as synced.
    virtual void lock(std::size_t index) = 0;

    /// Whether the tracks came. Why not is in the log.
    using Imported = std::function<void(bool succeeded)>;
    /// Adds the tracks once the host has them, long after the call returns. The
    /// playlist is known by its GUID until then: every one that goes shifts the
    /// indexes. With `replacing`, trackIdsByIsrc() of the tracks, they take the
    /// place of its rows, and a file that stands for a track stays; when that
    /// can't be done the playlist is left as it is. `done` comes at least once,
    /// on the main thread; again if the host delivers again.
    virtual void import(std::size_t index, const std::vector<std::string> &trackIds, std::optional<TextMap> replacing, Imported done) = 0;
};

JL_COMPONENT_END
