//
//  MacNetwork.mm
//  foo_jl_remote_mac
//

#include "MacNetwork.h"

#import <Foundation/Foundation.h>
#import <Network/Network.h>

#include <arpa/inet.h>
#include <cerrno>
#include <cstdint>
#include <cstring>
#include <ifaddrs.h>
#include <net/if.h>
#include <utility>

JL_COMPONENT_BEGIN(remote)

namespace {

std::string addressText(const struct sockaddr* sa) {
    char buf[INET6_ADDRSTRLEN] = {0};
    if (sa && sa->sa_family == AF_INET) {
        inet_ntop(AF_INET, &((const struct sockaddr_in*)sa)->sin_addr, buf, sizeof(buf));
    } else if (sa && sa->sa_family == AF_INET6) {
        inet_ntop(AF_INET6, &((const struct sockaddr_in6*)sa)->sin6_addr, buf, sizeof(buf));
    }
    return buf;
}

std::string remoteAddress(nw_connection_t connection) {
    nw_endpoint_t endpoint = nw_connection_copy_endpoint(connection);
    if (!endpoint || nw_endpoint_get_type(endpoint) != nw_endpoint_type_address) return {};
    return addressText(nw_endpoint_get_address(endpoint));
}

// The handlers hold the connection, so it lives until it is cancelled, whoever else lets go of it.
class MacConnection final : public Connection {
public:
    MacConnection(nw_connection_t connection, dispatch_queue_t queue) : connection_(connection), queue_(queue) {}

    std::string address() const override { return remoteAddress(connection_); }

    void start(std::function<void()> closed) override {
        nw_connection_t connection = connection_;
        nw_connection_set_queue(connection, queue_);
        nw_connection_set_state_changed_handler(connection, ^(nw_connection_state_t state, nw_error_t) {
            if (state == nw_connection_state_failed) nw_connection_cancel(connection);
            else if (state == nw_connection_state_cancelled) closed();
        });
        nw_connection_start(connection);
    }

    void receive(std::size_t most, std::function<void(const Read&)> done) override {
        nw_connection_receive(connection_, 1, static_cast<std::uint32_t>(most),
            ^(dispatch_data_t content, nw_content_context_t, bool isComplete, nw_error_t error) {
                std::string bytes;
                std::string* into = &bytes;    // A block would copy the string
                if (content) {
                    dispatch_data_apply(content, ^bool(dispatch_data_t, size_t, const void* ptr, size_t size) {
                        into->append((const char*)ptr, size);
                        return true;
                    });
                }
                done({bytes, isComplete, error != nil});
            });
    }

    void send(std::string bytes) override {
        nw_connection_t connection = connection_;
        dispatch_data_t data = dispatch_data_create(bytes.data(), bytes.size(), nullptr,
                                                    DISPATCH_DATA_DESTRUCTOR_DEFAULT);
        nw_connection_send(connection, data, NW_CONNECTION_DEFAULT_MESSAGE_CONTEXT, true, ^(nw_error_t) {
            // Graceful close: pending bytes are flushed first.
            nw_connection_cancel(connection);
        });
    }

    void close() override { nw_connection_cancel(connection_); }

private:
    const nw_connection_t connection_;
    const dispatch_queue_t queue_;
};

class MacListener final : public Listener {
public:
    MacListener(nw_listener_t listener, dispatch_queue_t queue) : listener_(listener), queue_(queue) {}
    ~MacListener() override { stop(); }

    void start(std::function<void(const ListenerEvent&)> changed,
               std::function<void(std::shared_ptr<Connection>)> accepted) override {
        dispatch_queue_t queue = queue_;
        nw_listener_set_queue(listener_, queue);
        nw_listener_set_state_changed_handler(listener_, ^(nw_listener_state_t state, nw_error_t error) {
            switch (state) {
                case nw_listener_state_ready:   changed({ListenerEvent::Kind::Ready}); break;
                case nw_listener_state_waiting: changed({ListenerEvent::Kind::Waiting}); break;
                case nw_listener_state_failed: {
                    const int code = error ? nw_error_get_error_code(error) : 0;
                    changed({ListenerEvent::Kind::Failed, code == EADDRINUSE, strerror(code)});
                    break;
                }
                default: break;
            }
        });
        nw_listener_set_new_connection_handler(listener_, ^(nw_connection_t connection) {
            accepted(std::make_shared<MacConnection>(connection, queue));
        });
        nw_listener_start(listener_);
    }

    void stop() override { nw_listener_cancel(listener_); }

private:
    const nw_listener_t listener_;
    const dispatch_queue_t queue_;
};

NetworkInterface::Reach reachOf(const char* name) {
    if (!name) return NetworkInterface::Reach::Unreachable;
    // VM bridges, VPN tunnels and Apple peer-to-peer links: a phone on the Wi-Fi
    // cannot reach this Mac through them.
    static const char* const kUnreachable[] = { "bridge", "utun", "vmnet", "awdl", "llw", "anpi" };
    for (const char* prefix : kUnreachable) {
        if (strncmp(name, prefix, strlen(prefix)) == 0) return NetworkInterface::Reach::Unreachable;
    }
    // Wi-Fi and Ethernet.
    return strncmp(name, "en", 2) == 0 ? NetworkInterface::Reach::Preferred : NetworkInterface::Reach::Normal;
}

class MacNetwork final : public Network {
public:
    std::unique_ptr<Listener> makeListener(int port) override {
        nw_parameters_t params = nw_parameters_create_secure_tcp(NW_PARAMETERS_DISABLE_PROTOCOL,
                                                                 NW_PARAMETERS_DEFAULT_CONFIGURATION);
        nw_parameters_set_reuse_local_address(params, true);
        nw_listener_t listener = nw_listener_create_with_port(std::to_string(port).c_str(), params);
        if (!listener) return nullptr;
        return std::make_unique<MacListener>(listener, queue_);
    }

    std::optional<std::vector<NetworkInterface>> interfaces() override {
        struct ifaddrs* list = nullptr;
        if (getifaddrs(&list) != 0) return std::nullopt;
        std::vector<NetworkInterface> found;
        for (const struct ifaddrs* ifa = list; ifa; ifa = ifa->ifa_next) {
            if (!ifa->ifa_addr || ifa->ifa_addr->sa_family != AF_INET) continue;
            found.push_back({addressText(ifa->ifa_addr), reachOf(ifa->ifa_name),
                             (ifa->ifa_flags & (IFF_UP | IFF_RUNNING)) == (IFF_UP | IFF_RUNNING),
                             (ifa->ifa_flags & IFF_LOOPBACK) != 0});
        }
        freeifaddrs(list);
        return found;
    }

private:
    const dispatch_queue_t queue_ = dispatch_queue_create("foo_jl_remote.network", DISPATCH_QUEUE_SERIAL);
};

} // namespace

std::shared_ptr<Network> makeMacNetwork() { return std::make_shared<MacNetwork>(); }

JL_COMPONENT_END
