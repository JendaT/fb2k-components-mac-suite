#pragma once

#include "album_art/EmbedRules.h"

JL_COMPONENT_BEGIN(album_art)

// Writes a JPEG into the file's tags, on the main thread, and nothing can abort it: a slow volume holds the window up.
// file: what the host calls it, a plain path on the Mac.
EmbedReport embedArtwork(const std::string& file, RemoteType type, ByteView jpeg);

JL_COMPONENT_END
