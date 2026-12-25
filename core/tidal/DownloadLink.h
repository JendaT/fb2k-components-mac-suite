//
//  DownloadLink.h
//
//  Ties playlist entries to the files the saver downloads: the save key a
//  playlist path stands for, the TIDAL track a downloaded file stands for (its
//  TIDAL_TRACK_ID tag), and which imported Pull items a downloaded file
//  replaces. Playlist and metadb access stay in the callers.
//

#pragma once

#include "common/Base.h"

JL_COMPONENT_BEGIN(tidal)

/// The saver's key for a playlist path: "<trackID>" for an unpinned track,
/// "<trackID>|<QUALITY>" for one pinned with ?q=, so a pinned entry is saved
/// at the tier it plays at. Nothing for anything that is not a TIDAL track
/// (albums, playlists, local files). Web track links count as tracks.
std::optional<std::string> saveKey(std::string_view path);

/// The TIDAL track a playlist entry stands for. A tidal:// (or web) track
/// path gives its id and the tag is ignored. Any other path gives
/// `tag`, the entry's TIDAL_TRACK_ID tag, when that is a plain numeric
/// id (surrounding whitespace allowed). Nothing otherwise, including for album
/// and playlist links and for an entry whose info is not loaded (the caller
/// passes no tag then).
std::optional<std::string> trackIdFor(std::string_view path, std::string_view tag);

/// Pull's Update and Move re-add every track of a synced playlist from
/// TIDAL. A downloaded file that stood in for one of them takes its place
/// again: for each imported item ID, in order, the index into `localIds` of
/// the local file that replaces it, or nothing to keep the import. The
/// first local file with an ID wins; an ID imported twice gets that file
/// twice. `localIds` are the TIDAL ids of the playlist's tagged local rows,
/// in playlist order.
std::vector<std::optional<std::size_t>> substitutions(std::span<const std::string> importedIds,
                                                      std::span<const std::string> localIds);

JL_COMPONENT_END
