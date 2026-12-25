//
//  RangeFetch.h
//  foo_jl_cloud_streamer_mac
//
//  RangeReader's requests over the network. Foundation only (no SDK).
//

#pragma once

#include "cloud_streamer/RangeReader.h"
#include "../Core/CoreNamespace.h"

namespace cloud_streamer JL_HIDDEN {

// For RangeReader: one HTTP range request, answered on a background queue.
void fetchRange(const std::string& link, uint64_t offset, uint64_t length, RangeCompletion completion);

} // namespace cloud_streamer
