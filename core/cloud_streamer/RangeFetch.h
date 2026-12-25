//
//  RangeFetch.h
//  cloud_streamer
//
//  RangeReader's requests over the network
//

#pragma once

#include "cloud_streamer/RangeReader.h"
#include "common/Http.h"

JL_COMPONENT_BEGIN(cloud_streamer)

// The client it wants: nothing is kept on disk, and no cookies go along.
inline HttpClientOptions rangeHttpOptions() { return {.cookies = false, .diskCache = false}; }

// For RangeReader: one HTTP range request a call, answered on a background thread.
RangeFetch rangeFetchOver(std::shared_ptr<HttpClient> http);

JL_COMPONENT_END
