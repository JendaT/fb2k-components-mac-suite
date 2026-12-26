//
//  HttpServer.h
//
//  Serves the web page and the JSON API. Connections are read and checked on
//  a lane of their own, the player is asked on the main thread.
//

#pragma once

#include "remote/HttpRequest.h"
#include "remote/Listener.h"
#include "remote/RemoteApi.h"
#include "remote/RemoteSettings.h"
#include "remote/ServerStatus.h"

#include "common/Base.h"
#include "common/Executor.h"
#include "common/Log.h"
#include "common/Observers.h"
#include <functional>
#include <memory>
#include <optional>
#include <string>
#include <vector>

JL_COMPONENT_BEGIN(remote)

// Wait before trying the port again when it could not be opened.
inline constexpr int kRetrySeconds = 3;

// Main thread only.
class HttpServer {
public:
    struct Parts {
        std::shared_ptr<Executor> executor;
        std::shared_ptr<Network> network;
        std::shared_ptr<RemoteSettings> settings;
        std::shared_ptr<Log> log;
        std::function<std::optional<std::string>()> page;              // The HTML; called on the lane for each request
        std::function<Response(Route, const Request&)> run;            // A player route; called on the main thread
    };
    explicit HttpServer(Parts parts);
    ~HttpServer();
    HttpServer(const HttpServer&) = delete;
    HttpServer& operator=(const HttpServer&) = delete;

    // Starts, restarts or stops the listener to match the settings. One that failed is tried again, by itself too
    // every kRetrySeconds: the port may only be busy while a previous foobar2000 is still quitting.
    void apply();
    // Stops the listener and closes its connections.
    void stop();
    // For good, when foobar2000 quits: requests still on their way get a 503 and never reach the player.
    void shutdown();

    const ServerStatus& status() const { return status_; }
    ObserverList<>& statusChanged() { return changed_; }

    // Links a phone can open, see buildLinks(). Creates the pairing token when there is none yet.
    std::vector<std::string> links();
    // A new random token, in force at once: every paired phone has to scan the QR code again.
    void resetPairingToken();

private:
    struct Shared;
    struct Client;
    static void accept(const std::shared_ptr<Shared>& shared, std::shared_ptr<Connection> connection, int run);
    static void receive(const std::shared_ptr<Shared>& shared, const std::shared_ptr<Client>& client);
    static void answer(const std::shared_ptr<Shared>& shared, const std::shared_ptr<Client>& client, std::string bytes,
                       bool ended);

    void start(int port);
    void halt();
    void listenerChanged(const ListenerEvent& event);
    void setStatus(ServerStatus status);
    void failed(ServerStatus status);

    std::shared_ptr<Network> network_;
    std::shared_ptr<RemoteSettings> settings_;
    std::shared_ptr<Log> log_;
    std::shared_ptr<Shared> shared_;
    std::unique_ptr<Listener> listener_;
    LifeToken listenerLife_;                   // Renewed with each listener: what an old one still reports is dropped
    TimerToken retry_;
    std::string lastFailure_;                  // Logged once, not on every retry
    int port_ = 0;
    int run_ = 0;
    ServerStatus status_ = ServerStatus::off();
    ObserverList<> changed_;
};

JL_COMPONENT_END
