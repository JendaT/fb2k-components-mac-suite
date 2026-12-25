//
//  HttpServer.cpp
//

#include "remote/HttpServer.h"
#include "remote/ConnectionSession.h"

#include <set>
#include <utility>

JL_COMPONENT_BEGIN(remote)

struct HttpServer::Client {
    Client(std::shared_ptr<Connection> c) : connection(std::move(c)), session(connection->address()) {}
    void close() {
        closed = true;
        connection->close();
    }
    std::shared_ptr<Connection> connection;
    ConnectionSession session;
    TimerToken deadline;
    bool closed = false;                       // By the server. The connection reports its end later, and until then
                                               // a read or an answer can still arrive: both are dropped
};

// Outlives the server while callbacks are on their way.
struct HttpServer::Shared {
    std::shared_ptr<Executor> executor;
    std::shared_ptr<Lane> lane;
    std::function<std::optional<std::string>()> page;
    std::function<Response(Route, const Request&)> run;

    bool closing = false;                      // Main thread

    // Lane:
    std::string token;                         // Every /api/ request must carry it
    int current = 0;                           // The run whose connections are taken, 0 for none
    std::set<std::shared_ptr<Client>> clients; // Accepted and not yet closed
};

HttpServer::HttpServer(Parts parts)
    : network_(std::move(parts.network)), settings_(std::move(parts.settings)), log_(std::move(parts.log)),
      shared_(std::make_shared<Shared>()) {
    shared_->lane = parts.executor->makeLane("foo_jl_remote.server", Priority::Default);
    shared_->executor = std::move(parts.executor);
    shared_->page = std::move(parts.page);
    shared_->run = std::move(parts.run);
}

HttpServer::~HttpServer() {
    shared_->closing = true;
    halt();
}

void HttpServer::apply() {
    if (!settings_->enabled()) {
        stop();
        return;
    }
    const int port = settings_->port();
    if (listener_ && port == port_) return;
    stop();
    start(port);
}

void HttpServer::start(int port) {
    listener_ = network_->makeListener(port);
    if (!listener_) {
        failed(ServerStatus::notOpened(port));
        return;
    }
    port_ = port;
    const int run = ++run_;
    setStatus(ServerStatus::starting(port));

    // On the lane before the first connection.
    shared_->lane->post([shared = shared_, token = settings_->pairingToken(), run] {
        shared->token = token;
        shared->current = run;
    });
    listener_->start(
        [executor = shared_->executor, told = listenerLife_.guard([this](const ListenerEvent& e) { listenerChanged(e); })]
        (const ListenerEvent& event) { executor->postMain([told, event]() mutable { told(event); }); },
        [shared = shared_, run](std::shared_ptr<Connection> connection) {
            shared->lane->post([shared, run, connection = std::move(connection)] { accept(shared, connection, run); });
        });
}

void HttpServer::listenerChanged(const ListenerEvent& event) {
    if (event.kind == ListenerEvent::Kind::Failed) {
        listener_->stop();
        listener_.reset();
        listenerLife_.renew();
        failed(ServerStatus::after(event, port_));
        return;
    }
    if (event.kind == ListenerEvent::Kind::Ready) lastFailure_.clear();
    setStatus(ServerStatus::after(event, port_));
    if (event.kind == ListenerEvent::Kind::Ready) log_->line(status_.text);
}

void HttpServer::failed(ServerStatus status) {
    setStatus(std::move(status));
    if (status_.text != lastFailure_) {
        lastFailure_ = status_.text;
        log_->line(lastFailure_);
    }
    retry_ = shared_->executor->after(std::chrono::seconds(kRetrySeconds), [this] { apply(); });
}

void HttpServer::halt() {
    retry_.reset();
    listenerLife_.renew();
    if (listener_) {
        listener_->stop();
        listener_.reset();
    }
    shared_->lane->post([shared = shared_] {
        shared->current = 0;
        for (const auto& client : shared->clients) client->close();
    });
}

void HttpServer::stop() {
    halt();
    setStatus(ServerStatus::off());
}

void HttpServer::shutdown() {
    shared_->closing = true;
    stop();
}

void HttpServer::setStatus(ServerStatus status) {
    status_ = std::move(status);
    changed_.notify();
}

std::vector<std::string> HttpServer::links() {
    const auto interfaces = network_->interfaces();
    if (!interfaces) return {};
    const std::string token = settings_->pairingToken();
    return buildLinks(*interfaces, settings_->port(), token);
}

void HttpServer::resetPairingToken() {
    shared_->lane->post([shared = shared_, token = settings_->newPairingToken()] { shared->token = token; });
}

// The rest runs on the lane.

void HttpServer::accept(const std::shared_ptr<Shared>& shared, std::shared_ptr<Connection> connection, int run) {
    if (run != shared->current || !admitConnection(connection->address(), shared->clients.size())) {
        connection->close();
        return;
    }

    // Every way a connection ends (response sent, error, timeout, stop) leads to closed, the one place where it is
    // taken off the list.
    const auto client = std::make_shared<Client>(std::move(connection));
    shared->clients.insert(client);
    const std::weak_ptr<Client> weak = client;
    client->connection->start([shared, weak] {
        shared->lane->post([shared, weak] {
            if (const auto gone = weak.lock()) shared->clients.erase(gone);
        });
    });
    client->deadline = shared->lane->after(std::chrono::seconds(kConnectionTimeoutSeconds), [weak] {
        if (const auto late = weak.lock()) late->close();
    });
    receive(shared, client);
}

void HttpServer::receive(const std::shared_ptr<Shared>& shared, const std::shared_ptr<Client>& client) {
    const std::weak_ptr<Client> weak = client;
    client->connection->receive(kMaxReceiveChunk, [shared, weak](const Connection::Read& read) {
        shared->lane->post([shared, weak, bytes = std::string(read.bytes), ended = read.ended, failed = read.failed] {
            const auto client = weak.lock();
            if (!client || client->closed) return;
            if (failed) client->close();
            else answer(shared, client, bytes, ended);
        });
    });
}

void HttpServer::answer(const std::shared_ptr<Shared>& shared, const std::shared_ptr<Client>& client, std::string bytes,
                        bool ended) {
    ConnectionSession::Step step = client->session.received(bytes, ended, shared->token);
    switch (step.action) {
        case ConnectionSession::Action::Receive:
            receive(shared, client);
            break;
        case ConnectionSession::Action::Respond:
            client->connection->send(serialize(step.response));
            break;
        case ConnectionSession::Action::SendPage:
            client->connection->send(serialize(pageResponse(shared->page())));
            break;
        case ConnectionSession::Action::RunRoute:
            shared->executor->postMain([shared, weak = std::weak_ptr<Client>(client), route = step.route,
                                        request = std::move(step.request)] {
                const Response response = shared->closing ? errorResponse(503) : shared->run(route, request);
                shared->lane->post([weak, bytes = serialize(response)] {
                    const auto waiting = weak.lock();
                    if (waiting && !waiting->closed) waiting->connection->send(bytes);
                });
            });
            break;
        case ConnectionSession::Action::Close:
            client->close();
            break;
    }
}

JL_COMPONENT_END
