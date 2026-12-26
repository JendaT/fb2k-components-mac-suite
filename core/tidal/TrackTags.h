//
//  TrackTags.h
//
//  What a TIDAL track's info in foobar2000 consists of
//

#pragma once

#include "tidal/Models.h"

JL_COMPONENT_BEGIN(tidal)

struct Tag {
    const char *name;
    std::vector<std::string> values;  // at least one
};

/// The catalogue's tags. `albumArtist` is taken when the track names none: its
/// own record doesn't, the album's does (AlbumArtistStore.h).
std::vector<Tag> trackTags(const Track &track, const OptionalText &albumArtist);

/// The tags of an entry TIDAL says nothing about, so the user knows what it is.
/// `trackId` is empty when not even that is known.
std::vector<Tag> placeholderTags(const std::string &trackId);

/// The length for an entry that has `known` seconds so far. The catalogue has
/// whole seconds, while a decoder knows the exact length: overwriting that, a
/// 4:12.37 track would report 4:12 and the seekbar disagree with the audio.
std::optional<double> trackLength(const Track &track, double known);

/// Values to set; what is missing stays as it is.
struct GainTags {
    std::optional<float> trackGain, trackPeak, albumGain, albumPeak;
    bool isEmpty() const { return !trackGain && !trackPeak && !albumGain && !albumPeak; }
};

/// The catalogue's, so a TIDAL track sits at the same level as the local files
/// around it.
GainTags catalogueGain(const Track &track);
/// The stream's, which goes over the catalogue's: it describes what is actually
/// being decoded.
GainTags streamGain(const PlaybackInfo &info);

JL_COMPONENT_END
