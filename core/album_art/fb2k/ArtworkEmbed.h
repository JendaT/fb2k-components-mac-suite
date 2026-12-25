#pragma once

#include "album_art/EmbedRules.h"

JL_COMPONENT_BEGIN(album_art)

// Writes a picture, a JPEG or a PNG, into the file's tags, on the main thread, and nothing can abort it: a slow volume holds the window up.
// location: what the host calls the track.
EmbedReport embedArtwork(const std::string& location, RemoteType type, ByteView picture);

JL_COMPONENT_END
