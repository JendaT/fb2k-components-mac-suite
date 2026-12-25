//
//  RemoteLinks.cpp
//

#include "remote/RemoteLinks.h"
#include "remote/NetworkPolicy.h"

#include <algorithm>

JL_COMPONENT_BEGIN(remote)

std::vector<std::string> buildLinks(const std::vector<NetworkInterface>& interfaces, int port, const std::string& token) {
    std::vector<std::string> links, others;
    const auto has = [](const std::vector<std::string>& in, const std::string& link) {
        return std::find(in.begin(), in.end(), link) != in.end();
    };
    for (const NetworkInterface& i : interfaces) {
        if (!i.running || i.loopback || i.reach == NetworkInterface::Reach::Unreachable) continue;
        // Self-assigned 169.254.x.x addresses are not reachable from a phone.
        if (!isLocalNetworkAddress(i.address) || i.address.starts_with("169.254.")) continue;

        const std::string link = "http://" + i.address + ":" + std::to_string(port) + "/#k=" + token;
        if (has(links, link) || has(others, link)) continue;
        (i.reach == NetworkInterface::Reach::Preferred ? links : others).push_back(link);
    }
    links.insert(links.end(), others.begin(), others.end());
    return links;
}

JL_COMPONENT_END
