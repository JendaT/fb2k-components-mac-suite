#pragma once
#include "cloud_streamer/CloudStreamer.h"

// cloud_streamer in the files of src is what lies in core/cloud_streamer.
namespace cloud_streamer = jl::cloud_streamer;

JL_COMPONENT_BEGIN(cloud_streamer)
// What macOS supplies. No SDK, for the tests.
CloudPlatform macPlatform(std::shared_ptr<SettingsStore> settings, std::shared_ptr<Log> console);
JL_COMPONENT_END
