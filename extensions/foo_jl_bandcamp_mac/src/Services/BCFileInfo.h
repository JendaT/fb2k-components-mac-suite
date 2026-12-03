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
