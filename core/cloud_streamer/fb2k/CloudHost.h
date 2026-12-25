#pragma once
#include <SDK/foobar2000.h>
#include "cloud_streamer/CloudStreamer.h"
JL_COMPONENT_BEGIN(cloud_streamer)
// Defined in the platform's code. Called once, at the first cloud(), on any thread, never while the component loads.
CloudPlatform cloudPlatform();

// The component's one CloudStreamer. Any thread.
CloudStreamer& cloud();

// CloudInputEntry's. The album art extractor has to have the same: foobar2000 matches extractors to inputs by it, and
// silently skips one that doesn't match. Never change it.
// {7A1B2C3D-4E5F-6A7B-8C9D-0E1F2A3B4C5D}
inline constexpr GUID kCloudInputGuid =
    { 0x7a1b2c3d, 0x4e5f, 0x6a7b, { 0x8c, 0x9d, 0x0e, 0x1f, 0x2a, 0x3b, 0x4c, 0x5d } };

// Main thread. Reads the info of these again in the background, without a word to the user. May throw.
void rereadInfo(metadb_handle_list_cref items);
JL_COMPONENT_END
