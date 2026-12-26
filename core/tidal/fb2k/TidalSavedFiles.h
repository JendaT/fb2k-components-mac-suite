//
//  TidalSavedFiles.h
//
//  What foobar2000 does with a file that has been saved: its tags, and the
//  playlist rows that change to it. Main thread.
//

#pragma once

#include <SDK/foobar2000.h>
#include "tidal/LibrarySaver.h"

JL_COMPONENT_BEGIN(tidal)

/// Sets the fields that differ, with foobar2000's own tag writer.
void writeFileTags(const std::string &path, const Metadata &tags, std::function<void(TagWriteResult)> done);

/// Replaces every row of the playlist whose path is one of `rows` with the file.
/// Matching is by path at this moment, never by a captured index: the playlist
/// may have changed since the click.
void swapPlaylistRows(const std::string &playlist, const std::vector<std::string> &rows, const std::string &path);

/// Save keys of a selection's TIDAL tracks, in its order, each once.
std::vector<std::string> saveKeysOf(metadb_handle_list_cref items);

/// The rows of the active playlist that a selection stands for. Null when there
/// are none, or no playlist with a GUID.
std::shared_ptr<const SwapContext> swapContextOf(metadb_handle_list_cref items);

JL_COMPONENT_END
