//
//  RemoteService.h
//
//  The one server of the process with its settings. It starts and stops with
//  foobar2000.
//

#pragma once

#include "remote/HttpServer.h"
#include "remote/RemoteSettings.h"
#include <SDK/foobar2000.h>

JL_COMPONENT_BEGIN(remote)

struct RemotePlatform {
    std::shared_ptr<Executor> executor;
    std::shared_ptr<Network> network;
    std::function<std::optional<std::string>()> page;   // See HttpServer::Parts
};
// Implemented by the platform. Called once, on the main thread.
RemotePlatform makeRemotePlatform();

// Main thread only.
HttpServer& remoteServer();
RemoteSettings& remoteSettings();

inline constexpr char kPreferencesPageName[] = "LAN Remote";   // Under Tools
inline constexpr GUID kPreferencesPageGuid = {
    0x5E0C7A41, 0x93B2, 0x4D6F,
    {0xA1, 0x8E, 0x27, 0xC4, 0x5B, 0x90, 0x3D, 0x16}
};

JL_COMPONENT_END
