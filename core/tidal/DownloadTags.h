//
//  DownloadTags.h
//
//  What a downloaded file says about itself
//

#pragma once

#include "tidal/LibraryLayout.h"
#include "tidal/Models.h"

JL_COMPONENT_BEGIN(tidal)

/// For ffmpeg, which writes "album_artist" as ALBUMARTIST in a FLAC's Vorbis
/// comments (and as aART in an .m4a); other keys go in as given. Album, album
/// artist and date come from the album, the same for every track of it.
Metadata downloadTags(const Track &track, const SaveAlbum &album);

/// Fields of foobar2000's tag writer for a finished .m4a: ffmpeg's mp4 muxer
/// drops them, and a raw one has none. Without the track's id a Pull that
/// updates the playlist puts the tidal:// entry back. Values that are empty are
/// left out.
Metadata idTags(const std::string &trackId, const std::string &isrc, const SaveAlbum &album);

JL_COMPONENT_END
