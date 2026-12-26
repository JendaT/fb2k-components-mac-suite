//
//  TidalTrackInfo.h
//
//  Track info in foobar2000's terms: from TIDAL's tracks, and what the library
//  has stored
//

#pragma once

#include <SDK/foobar2000.h>
#include "tidal/TrackTags.h"

JL_COMPONENT_BEGIN(tidal)

/// Sets the catalogue's tags, length and, if the preferences want it,
/// ReplayGain. The rest of `info` stays. `isLogged`: title and artist go to the
/// debug log.
void applyTrack(file_info &info, const Track &track, bool isLogged = false);

/// What reading the track's info would give, for one that is known already.
void fillTrackInfo(file_info &info, const Track &track);

void setTags(file_info &info, const std::vector<Tag> &tags);
void setGain(file_info &info, const GainTags &gain);

/// The library's stored info for a playlist entry; false when it has none.
bool storedInfo(const std::string &path, metadb_info_container::ptr &out);

/// An album artist not known right now, after a restart or a failed lookup, must
/// not cost the entry the one it already has.
void keepStoredAlbumArtist(file_info &info, const metadb_info_container::ptr &stored);

/// Unknown size and time: a stream has neither.
t_filestats unknownStats();

/// Removes the ReplayGain the library has stored for every TIDAL track in the
/// playlists, for "Use Tidal ReplayGain" being switched off. Main thread.
/// Returns how many tracks changed.
std::size_t stripStoredReplayGain();

JL_COMPONENT_END
