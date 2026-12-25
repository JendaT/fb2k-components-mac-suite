//
//  ServerStatus.h
//
//  The state of the listener as the preferences show it.
//

#pragma once

#include "common/Base.h"
#include <string>

JL_COMPONENT_BEGIN(remote)

struct ListenerEvent {
    enum class Kind { Ready, Waiting, Failed } kind = Kind::Ready;   // Waiting: no network yet, it goes on by itself
    // Of Failed:
    bool addressInUse = false;
    std::string error;                         // The system's text
};

struct ServerStatus {
    bool listening = false;                    // Accepting connections
    std::string text;

    static ServerStatus off();
    static ServerStatus starting(int port);
    static ServerStatus notOpened(int port);   // There was no listener to start
    static ServerStatus after(const ListenerEvent& event, int port);
};

JL_COMPONENT_END
