//
//  CloudRowMapper.h
//  foo_jl_cloud_streamer_mac
//
//  CloudTrack -> the source policy's row input. Foundation only, apart from
//  the enums the policy takes from jl_source_api.h.
//

#pragma once

#import <Foundation/Foundation.h>
#include "CloudSourcePolicy.h"

@class CloudTrack;

namespace cloud_streamer {

// nil fields become "".
CloudRowInput rowInputFor(CloudTrack* track);

} // namespace cloud_streamer
