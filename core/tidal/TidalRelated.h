//
//  TidalRelated.h
//
//  The ids SimPlaylist's TIDAL source hands out for what is related to a
//  track, and resolve() takes back: its radio, album and artist
//

#pragma once

#include "tidal/TidalSourceMapping.h"
#include <functional>

JL_COMPONENT_BEGIN(tidal)

// Copies of jl_source_api_v2.h's values, asserted by the provider.
enum ts_relation : uint32_t {
    ts_relation_radio = 0,
    ts_relation_album = 1,
    ts_relation_artist = 2,
};

// Track, album and artist ids are ASCII digits. They go into request paths, so
// an id from outside is checked first. False for "".
bool isNumericId(std::string_view id);

// "radio:track:<trackId>", the only ts_kind_mix id there is.
std::string radioId(std::string_view trackId);

// The track id in a radioId; nothing for anything else.
std::optional<std::string> trackIdOfRadioId(std::string_view id);

// "of-track:<trackId>", a ts_kind_album or ts_kind_artist id for the album or
// artist of a track nothing is known about yet: resolve() asks TIDAL for the
// track first.
std::string ofTrackId(std::string_view trackId);

// Whether it is meant as an ofTrackId, well-formed or not.
bool isOfTrackId(std::string_view id);

// The track id in an ofTrackId; nothing for anything else.
std::optional<std::string> trackIdOfOfTrackId(std::string_view id);

struct RelatedRef {
    ts_kind kind = ts_kind_mix;
    std::string id;
};

// What stands in `relation` to the track at `location`, as a ref for
// resolve(). Nothing for a location other than tidal://track/<id> (a "?q=" pin
// is fine) and for a relation it doesn't know. `knownTrack` gives the track if
// it is known without I/O, else nullptr; a radio doesn't ask it.
std::optional<RelatedRef> relatedRef(ts_relation relation, std::string_view location,
                                     const std::function<Shared<Track>(const std::string &trackId)> &knownTrack);

JL_COMPONENT_END
