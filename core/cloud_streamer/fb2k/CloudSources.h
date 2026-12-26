//
//  CloudSources.h
//  cloud_streamer
//
//  Mixcloud and SoundCloud as search sources, on foobar2000's handles. The
//  services of shared/jl_source_api.h around them are the platform's.
//

#pragma once

#include <SDK/foobar2000.h>
#include "cloud_streamer/CloudSourceEngine.h"

JL_COMPONENT_BEGIN(cloud_streamer)

// The sources, forever: drags and play origins name them too. Never change.
// {79169E64-91CB-4CA8-8AEC-A5D4A4F38650}
inline constexpr GUID guid_source_mixcloud =
    { 0x79169e64, 0x91cb, 0x4ca8, { 0x8a, 0xec, 0xa5, 0xd4, 0xa4, 0xf3, 0x86, 0x50 } };
// {8F6D815D-A9BD-4225-B86E-B36497FB8DB6}
inline constexpr GUID guid_source_soundcloud =
    { 0x8f6d815d, 0xa9bd, 0x4225, { 0xb8, 0x6e, 0xb3, 0x64, 0x97, 0xfb, 0x8d, 0xb6 } };

// Main thread. Never destroyed, see CloudSourceEngine.
CloudSourceEngine& engineFor(CloudService service);

// Any thread. A setting and a few file checks.
CloudSourceState sourceState(CloudService service);

// What the engine hands out, as foobar2000's own
metadb_handle_list handlesOf(const TrackHandles& tracks);

// Main thread, first thing in on_quit: from here on no sink is called.
void shutdownCloudSources();

JL_COMPONENT_END
