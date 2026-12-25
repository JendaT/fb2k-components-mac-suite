//
//  ServerStatus.cpp
//

#include "remote/ServerStatus.h"

JL_COMPONENT_BEGIN(remote)

ServerStatus ServerStatus::off() { return {false, "Off"}; }

ServerStatus ServerStatus::starting(int port) { return {false, "Starting on port " + std::to_string(port) + "…"}; }

ServerStatus ServerStatus::notOpened(int port) { return {false, "Could not open port " + std::to_string(port)}; }

ServerStatus ServerStatus::after(const ListenerEvent& event, int port) {
    const std::string number = std::to_string(port);
    switch (event.kind) {
        case ListenerEvent::Kind::Ready:   return {true, "Listening on port " + number};
        case ListenerEvent::Kind::Waiting: return {false, "Waiting for the network…"};
        case ListenerEvent::Kind::Failed:  break;
    }
    if (event.addressInUse) return {false, "Port " + number + " is in use by another app"};
    return {false, "Could not listen on port " + number + " (" + event.error + ")"};
}

JL_COMPONENT_END
