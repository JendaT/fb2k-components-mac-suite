//
//  RemoteLinks.h
//
//  The links a phone can open.
//

#pragma once

#include "common/Base.h"
#include <string>
#include <vector>

JL_COMPONENT_BEGIN(remote)

// One IPv4 address of this computer. The platform knows its interfaces: Wi-Fi and Ethernet are Preferred; virtual
// machine bridges, VPN tunnels and peer-to-peer links, through which no phone gets here, are Unreachable.
struct NetworkInterface {
    enum class Reach { Preferred, Normal, Unreachable };
    std::string address;
    Reach reach = Reach::Normal;
    bool running = false;                      // Up and connected
    bool loopback = false;
};

// http://<ip>:<port>/#k=<token> for each address that a phone on the local network can reach, each once, those of
// preferred interfaces first: the QR code shows the first link. Otherwise in the order given.
std::vector<std::string> buildLinks(const std::vector<NetworkInterface>& interfaces, int port, const std::string& token);

JL_COMPONENT_END
