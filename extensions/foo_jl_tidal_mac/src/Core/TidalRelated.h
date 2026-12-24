//
//  TidalRelated.h
//  foo_jl_tidal_mac
//
//  The ids SimPlaylist's TIDAL source hands out for what is related to a
//  track, and resolve() takes back: its radio. Foundation-only, unit-tested
//  standalone (Tests/RelatedTests.mm).
//

#pragma once

#import <Foundation/Foundation.h>
#include <string>

namespace tidal {

// Track, album and artist ids are ASCII digits. They go into request paths, so
// an id from outside is checked first. False for nil and "".
bool isNumericID(NSString *identifier);

// "radio:track:<trackID>", the only ts_kind_mix id there is.
std::string radioID(const std::string &trackID);

// The track id in a radioID; nil for anything else.
NSString *trackIDOfRadioID(NSString *identifier);

} // namespace tidal
