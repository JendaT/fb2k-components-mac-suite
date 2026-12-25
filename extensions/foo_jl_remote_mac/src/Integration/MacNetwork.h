//
//  MacNetwork.h
//  foo_jl_remote_mac
//
//  Listener and connections on Network.framework, addresses from getifaddrs.
//

#pragma once

#include "remote/Listener.h"
#include <memory>

JL_COMPONENT_BEGIN(remote)

std::shared_ptr<Network> makeMacNetwork();

JL_COMPONENT_END
