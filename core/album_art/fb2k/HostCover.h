#pragma once

#include <SDK/foobar2000.h>
#include "album_art/CoverCheck.h"

JL_COMPONENT_BEGIN(album_art)

// All on a worker. An abort goes to the caller, unless it says otherwise.

HostCover askHost(const metadb_handle_ptr& track, ArtworkType type, abort_callback& abort);

// Of the front cover. Asks twice before it says Missing: while a file is replaced on a network drive, a reader may not find it.
CoverState coverState(const metadb_handle_ptr& track, abort_callback& abort);

// Whether a track without a picture has none, or its drive has gone. True for one that isn't on a disk, for a file that was
// deleted from a folder that is there, and after an abort.
bool driveThere(const metadb_handle_ptr& track, abort_callback& abort);

JL_COMPONENT_END
