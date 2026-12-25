//
//  TidalRelated.h
//  foo_jl_tidal_mac
//
//  The ids SimPlaylist's TIDAL source hands out for what is related to a
//  track, and resolve() takes back: its radio, album and artist.
//  Foundation-only, unit-tested standalone (Tests/RelatedTests.mm).
//

#pragma once

#import <Foundation/Foundation.h>
#import "TidalModels.h"
#import "TidalSourceMapping.h"
#include <functional>
#include <optional>
#include <string>

namespace tidal {

// Copies of jl_source_api_v2.h's values, asserted in TidalSourceProvider.mm.
enum ts_relation : uint32_t {
    ts_relation_radio = 0,
    ts_relation_album = 1,
    ts_relation_artist = 2,
};

// Track, album and artist ids are ASCII digits. They go into request paths, so
// an id from outside is checked first. False for nil and "".
bool isNumericID(NSString *identifier);

// "radio:track:<trackID>", the only ts_kind_mix id there is.
std::string radioID(const std::string &trackID);

// The track id in a radioID; nil for anything else.
NSString *trackIDOfRadioID(NSString *identifier);

// "of-track:<trackID>", a ts_kind_album or ts_kind_artist id for the album or
// artist of a track nothing is known about yet: resolve() asks TIDAL for the
// track first.
std::string ofTrackID(const std::string &trackID);

// Whether it is meant as an ofTrackID, well-formed or not.
bool isOfTrackID(NSString *identifier);

// The track id in an ofTrackID; nil for anything else.
NSString *trackIDOfOfTrackID(NSString *identifier);

struct RelatedRef {
    ts_kind kind = ts_kind_mix;
    std::string id;
};

// What stands in `relation` to the track at `location`, as a ref for
// resolve(). Nothing for a location other than tidal://track/<id> (a "?q=" pin
// is fine) and for a relation it doesn't know. `knownTrack` gives the track if
// it is known without I/O, else nil; a radio doesn't ask it.
std::optional<RelatedRef> relatedRef(ts_relation relation, const std::string &location,
                                     const std::function<JLTidalTrack *(NSString *trackID)> &knownTrack);

} // namespace tidal
