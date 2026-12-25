//
//  PlaylistRows.h
//
//  Which TIDAL tracks the rows of a local playlist stand for. A row is a TIDAL
//  track, or a file: one that the component downloaded says its track in a tag,
//  and one of the user's own is known by its ISRC.
//

#pragma once

#include "tidal/SyncPlanner.h"

JL_COMPONENT_BEGIN(tidal)

struct PlaylistRow {
    std::string path;
    /// As the file has them, maybe damaged. Empty without the tag, for a TIDAL
    /// track, and when the info isn't loaded.
    std::string trackIdTag;  // TIDAL_TRACK_ID
    std::string isrcTag;     // ISRC
    bool hasInfo = false;
};

/// The track whose id the row carries. Missing for any other row.
std::optional<std::string> trackIdOf(const PlaylistRow &row);

/// The ISRC of a file, normalized.
std::optional<std::string> fileIsrc(const PlaylistRow &row);

/// Fills in what a Pull compares: trackIds and the other rows.
void readTracks(LocalPlaylist &playlist, const std::vector<PlaylistRow> &rows);

/// When an import takes the place of the rows: for each path that arrived, the
/// row that stays in its place because it is a file of that track, or nothing.
/// `idsByIsrc` is trackIdsByIsrc() of the tracks on TIDAL. Missing when not all
/// arrived that the playlist has now; its rows must stay then.
std::optional<std::vector<std::optional<std::size_t>>> rowsToKeep(const std::vector<PlaylistRow> &rows,
                                                                  const std::vector<std::string> &arrived,
                                                                  const std::vector<std::string> &requested,
                                                                  const TextMap &idsByIsrc);

/// The tracks that a Push sends for the rows.
struct PushedRows {
    /// One per row: its track, or empty.
    std::vector<std::string> trackIds;
    /// ISRCs to look up, each once, with the rows that wait for the answer.
    std::vector<std::pair<std::string, std::vector<std::size_t>>> lookups;

    /// The tracks found so far, in order.
    std::vector<std::string> found() const;
};
PushedRows readForPush(const std::vector<PlaylistRow> &rows);

JL_COMPONENT_END
