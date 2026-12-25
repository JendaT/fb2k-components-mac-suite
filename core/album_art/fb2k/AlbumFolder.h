#pragma once

#include <SDK/foobar2000.h>
#include "album_art/FolderFacts.h"
#include "common/Files.h"

JL_COMPONENT_BEGIN(album_art)

// The folder a track is in, with nothing from the folders in it. On a worker. An abort goes to the caller.

// The tags are the database's, or read from the file if it has none.
FolderFacts readFolder(const metadb_handle_ptr& track, Files& files, abort_callback& abort);

// A location instead of a handle: it can wait for the main thread, also during the quit.
struct HostTrack { std::string location; std::uint32_t subsong = 0; };
// Those that foobar2000 has in its database, as only these can be on screen. Cue sheets' tracks too. Opens no file.
std::vector<HostTrack> knownTracks(const metadb_handle_ptr& track, Files& files, abort_callback& abort);

JL_COMPONENT_END
