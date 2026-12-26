#pragma once

#include "album_art/EmbedRules.h"
#include "album_art/WriteGate.h"

JL_COMPONENT_BEGIN(album_art)

// Where all writing to the user's files goes, on the lane "albumart.files". The process's own, never destroyed; the quit closes it.
WriteGate& artWrites();

// Whether foobar2000 has an editor for the pictures in this file's tags. location: what the host calls the track.
bool tagsTakePictures(const std::string& location);

// Writes a picture, a JPEG or a PNG, into the file's tags. On the lane of the files: it waits until nobody reads the file, which
// the quit ends, and for the disk, which nothing ends once the file is being written.
EmbedReport embedArtwork(const std::string& location, RemoteType type, ByteView picture, WriteGate::Turn& turn);

JL_COMPONENT_END
