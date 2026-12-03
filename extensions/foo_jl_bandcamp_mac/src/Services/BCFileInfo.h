//
//  BCFileInfo.h
//  One place that turns a catalogue song into foobar2000 metadata (hints now, playback later).
//

#pragma once

#include "../fb2k_sdk.h"
#import "../Core/BCResponseParser.h"

// Sets TITLE, ARTIST, ALBUM, ALBUM ARTIST, TRACKNUMBER, DATE, GENRE and the length.
// Empty values are left out. Replaces nothing else in `info`.
void bcFillFileInfo(file_info &info, BCSong *song);

// Sets codec MP3 and an approximate bitrate (file size over duration) when known.
void bcFillTechInfo(file_info &info, BCSong *song);

// The info for a metadata hint of `song`. A forced hint replaces everything foobar2000 holds for the
// path, so this starts from the info already held (bitrate, codec, sample rate learned in playback stay)
// and lays the catalogue's metadata over it. Returns false when that would change nothing.
bool bcBuildHintInfo(file_info &out, const metadb_handle_ptr &handle, BCSong *song);
