//
//  Listener.h
//
//  What the server needs of the system's network. The platform implements it.
//

#pragma once

#include "remote/RemoteLinks.h"
#include "remote/ServerStatus.h"

#include "common/Base.h"
#include <cstddef>
#include <functional>
#include <memory>
#include <optional>
#include <string>
#include <string_view>
#include <vector>

JL_COMPONENT_BEGIN(remote)

// Callbacks of all three may come on any thread, one at a time in the order things happened.

// One accepted TCP connection. It can end at any moment, so receive() and send() may still come after close() or after
// closed was called: send() then does nothing, and receive() nothing or done with failed. They must not reach a socket
// that is closed already. The last reference may go on another thread while a callback runs, or inside the callback: what
// the callbacks need has to outlive the object, and its destructor must not wait for them.
struct Connection {
    struct Read {
        std::string_view bytes;                // Valid during the callback only
        bool ended = false;                    // The client sends no more
        bool failed = false;
    };
    virtual ~Connection() = default;
    virtual std::string address() const = 0;   // The client's IP as text, empty when unknown
    // closed is called once when the connection has ended, whichever way, close() included.
    virtual void start(std::function<void()> closed) = 0;
    virtual void receive(std::size_t most, std::function<void(const Read&)> done) = 0;   // One read of 1 to most bytes; closing ends it with ended or failed
    virtual void send(std::string bytes) = 0;  // All of it, then close()
    virtual void close() = 0;                  // Also before start(), then without a callback, and again
};

// Listens on all interfaces of one port.
struct Listener {
    virtual ~Listener() = default;
    virtual void start(std::function<void(const ListenerEvent&)> changed,
                       std::function<void(std::shared_ptr<Connection>)> accepted) = 0;
    virtual void stop() = 0;                   // Connections already accepted stay open
};

struct Network {
    virtual ~Network() = default;
    virtual std::unique_ptr<Listener> makeListener(int port) = 0;   // Null when the port can't be opened at all
    virtual std::optional<std::vector<NetworkInterface>> interfaces() = 0;   // Of now; nothing when they can't be listed
};

JL_COMPONENT_END
