#include "common/tests/Check.h"
#include "common/tests/Fakes.h"
#include "remote/ConnectionSession.h"
#include "remote/HttpServer.h"
#include "remote/tests/FakeNetwork.h"

using namespace jl::remote;

namespace {

struct Lines final : jl::Log {
    void line(std::string_view text) override { all += std::string(text) + "\n"; }
    std::string all;
};

struct Bench {
    std::shared_ptr<jl::ManualExecutor> executor = std::make_shared<jl::ManualExecutor>();
    std::shared_ptr<FakeNetwork> network = std::make_shared<FakeNetwork>();
    std::shared_ptr<jl::SettingsStore> store = jl::makeMemorySettings();
    std::shared_ptr<RemoteSettings> settings;
    std::shared_ptr<Lines> log = std::make_shared<Lines>();
    std::optional<std::string> html = "<html>";
    std::vector<Route> ran;
    std::string statuses;
    std::unique_ptr<HttpServer> server;
    jl::ObserverList<>::Token watching;

    Bench() {
        settings = std::make_shared<RemoteSettings>(store, [n = std::uint8_t{0}](std::span<std::uint8_t> out) mutable {
            for (auto& b : out) b = n;
            ++n;
        });
        server = std::make_unique<HttpServer>(HttpServer::Parts{executor, network, settings, log,
            [this] { CHECK(!executor->onMain()); return html; },
            [this](Route route, const Request&) {
                CHECK(executor->onMain());
                ran.push_back(route);
                return textResponse(200, "ran");
            }});
        watching = server->statusChanged().add([this] {
            statuses += server->status().text + (server->status().listening ? " +\n" : "\n");
        });
    }
    std::string changes() { return std::exchange(statuses, {}); }
    void listen() {
        settings->setEnabled(true);
        server->apply();
        report({ListenerEvent::Kind::Ready});
        changes();
        log->all.clear();
    }
    void report(const ListenerEvent& event) { network->ports.back()->changed(event); executor->runAll(); }
    void wait(int seconds) { executor->advance(std::chrono::seconds(seconds)); executor->runAll(); }
    std::shared_ptr<FakeConnection> connect(const std::string& ip = "192.168.1.20") {
        auto connection = std::make_shared<FakeConnection>(ip);
        network->ports.back()->accepted(connection);
        executor->runAll();
        return connection;
    }
    std::string request(const std::string& line) {
        return line + " HTTP/1.1\r\nHost: 192.168.1.5:8890\r\nX-Fb2k-Remote: " + settings->pairingToken() + "\r\n\r\n";
    }
    // The first line of the answer.
    std::string ask(const std::string& bytes) {
        const auto connection = connect();
        connection->deliver({bytes});
        executor->runAll();
        CHECK(connection->closed);
        return connection->sent.substr(0, connection->sent.find('\r'));
    }
};

} // namespace

TEST(startAndStop) {
    Bench b;
    CHECK_EQ(b.server->status().text, "Off");
    b.server->apply();                         // Off by default
    CHECK_EQ(b.changes(), "Off\n");
    CHECK(b.network->ports.empty());

    b.settings->setEnabled(true);
    b.server->apply();
    CHECK_EQ(b.changes(), "Off\nStarting on port 8890\xE2\x80\xA6\n");
    CHECK_EQ(b.network->ports.size(), 1);
    CHECK(b.network->ports[0]->started);
    b.report({ListenerEvent::Kind::Waiting});
    b.report({ListenerEvent::Kind::Ready});
    CHECK_EQ(b.changes(), "Waiting for the network\xE2\x80\xA6\nListening on port 8890 +\n");
    CHECK_EQ(b.log->all, "Listening on port 8890\n");

    b.server->apply();                         // Nothing changed
    CHECK_EQ(b.changes(), "");
    CHECK_EQ(b.network->ports.size(), 1);

    b.settings->setPort(9000);
    b.server->apply();
    CHECK(b.network->ports[0]->stopped);
    CHECK_EQ(b.network->ports[1]->number, 9000);
    CHECK_EQ(b.changes(), "Off\nStarting on port 9000\xE2\x80\xA6\n");
    b.network->ports[0]->changed({ListenerEvent::Kind::Failed, true});   // The old one doesn't count any more
    b.executor->runAll();
    CHECK_EQ(b.changes(), "");
    CHECK(!b.network->ports[1]->stopped);

    b.settings->setEnabled(false);
    b.server->apply();
    CHECK(b.network->ports[1]->stopped);
    CHECK_EQ(b.changes(), "Off\n");
}

TEST(aFailedListenerIsTriedAgain) {
    Bench b;
    b.settings->setEnabled(true);
    b.server->apply();
    b.changes();
    b.report({ListenerEvent::Kind::Failed, true, "Address already in use"});
    CHECK_EQ(b.changes(), "Port 8890 is in use by another app\n");
    CHECK_EQ(b.log->all, "Port 8890 is in use by another app\n");
    CHECK(b.network->ports[0]->stopped);
    b.report({ListenerEvent::Kind::Ready});    // Said by the one that failed
    CHECK_EQ(b.changes(), "");

    b.server->apply();
    CHECK_EQ(b.network->ports.size(), 2);
    b.report({ListenerEvent::Kind::Ready});
    CHECK(b.server->status().listening);
}

TEST(aBusyPortIsTriedAgainByItself) {
    const ListenerEvent busy{ListenerEvent::Kind::Failed, true, "Address already in use"};
    Bench b;
    b.settings->setEnabled(true);
    b.server->apply();
    b.report(busy);
    b.changes();
    b.wait(2);
    CHECK_EQ(b.network->ports.size(), 1);
    b.wait(1);
    CHECK_EQ(b.network->ports.size(), 2);
    CHECK_EQ(b.changes(), "Off\nStarting on port 8890\xE2\x80\xA6\n");
    b.report(busy);
    b.wait(3);
    CHECK_EQ(b.network->ports.size(), 3);
    CHECK_EQ(b.log->all, "Port 8890 is in use by another app\n");   // Once, not on every try
    b.report({ListenerEvent::Kind::Failed, false, "Permission denied"});
    b.wait(3);
    b.report({ListenerEvent::Kind::Ready});
    CHECK(b.server->status().listening);
    b.wait(60);
    CHECK_EQ(b.network->ports.size(), 4);
    b.report(busy);                            // After it listened it is news again
    CHECK_EQ(b.log->all, "Port 8890 is in use by another app\nCould not listen on port 8890 (Permission denied)\n"
                         "Listening on port 8890\nPort 8890 is in use by another app\n");
}

TEST(noTryAfterTheUserOrTheEnd) {
    const ListenerEvent busy{ListenerEvent::Kind::Failed, true, "Address already in use"};
    using Then = void (*)(Bench&);
    const Then ways[] = {
        [](Bench& b) { b.settings->setEnabled(false); b.server->apply(); },
        [](Bench& b) { b.server->shutdown(); },
        [](Bench& b) { b.server.reset(); },
    };
    for (const Then then : ways) {
        Bench b;
        b.settings->setEnabled(true);
        b.server->apply();
        b.report(busy);
        then(b);
        b.changes();
        b.wait(10);
        CHECK_EQ(b.network->ports.size(), 1);
        CHECK_EQ(b.changes(), "");
    }

    Bench b;                                   // Tried by hand meanwhile: the new listener is left alone
    b.settings->setEnabled(true);
    b.server->apply();
    b.report(busy);
    b.settings->setPort(9000);
    b.server->apply();
    b.wait(10);
    CHECK_EQ(b.network->ports.size(), 2);
    CHECK(!b.network->ports[1]->stopped);
}

TEST(noListenerAtAll) {
    Bench b;
    b.network->refuse = true;
    b.settings->setEnabled(true);
    b.server->apply();
    CHECK_EQ(b.changes(), "Off\nCould not open port 8890\n");
    CHECK_EQ(b.store->getString(kTokenKey, "none"), "none");   // No token before the server can run
    b.wait(3);
    CHECK_EQ(b.changes(), "Off\nCould not open port 8890\n");
    CHECK_EQ(b.log->all, "Could not open port 8890\n");
    b.network->refuse = false;
    b.wait(3);
    CHECK_EQ(b.network->ports.size(), 1);
    b.report({ListenerEvent::Kind::Ready});
    CHECK(b.server->status().listening);
}

TEST(requests) {
    Bench b;
    b.listen();
    CHECK_EQ(b.ask(b.request("POST /api/next")), "HTTP/1.1 200 OK");
    CHECK(b.ran == std::vector<Route>{Route::Next});
    CHECK_EQ(b.ask(b.request("GET /")), "HTTP/1.1 200 OK");
    b.html.reset();
    CHECK_EQ(b.ask(b.request("GET /")), "HTTP/1.1 500 Internal Server Error");
    CHECK_EQ(b.ask("nonsense\r\n\r\n"), "HTTP/1.1 400 Bad Request");
    CHECK_EQ(b.ask("GET /api/state HTTP/1.1\r\nHost: localhost\r\n\r\n"), "HTTP/1.1 401 Unauthorized");
    CHECK_EQ(b.ran.size(), 1);
}

TEST(piecesAndErrors) {
    Bench b;
    b.listen();
    const std::string whole = b.request("POST /api/stop");
    const auto split = b.connect();
    split->deliver({whole.substr(0, 10)});
    b.executor->runAll();
    CHECK(split->reading() && !split->closed);
    split->deliver({whole.substr(10)});
    b.executor->runAll();
    CHECK(split->closed && !split->sent.empty());
    CHECK_EQ(b.ran.size(), 1);

    const auto broken = b.connect();
    broken->deliver({whole, false, true});
    b.executor->runAll();
    CHECK(broken->closed && broken->sent.empty());
    const auto left = b.connect();
    left->deliver({whole.substr(0, 10), true});
    b.executor->runAll();
    CHECK(left->closed && left->sent.empty());
    CHECK_EQ(b.ran.size(), 1);
}

TEST(outsidersAreNeverRead) {
    Bench b;
    b.listen();
    for (const char* ip : {"203.0.113.9", "2001:db8::1", ""}) {
        const auto outsider = b.connect(ip);
        CHECK(outsider->closed && !outsider->started && !outsider->reading());
    }
}

TEST(atMost32) {
    Bench b;
    b.listen();
    std::vector<std::shared_ptr<FakeConnection>> open;
    for (int i = 0; i < 32; ++i) open.push_back(b.connect());
    for (const auto& connection : open) CHECK(connection->reading());
    const auto refused = b.connect();
    CHECK(refused->closed && !refused->started);

    open[3]->close();                          // The client went away
    b.executor->runAll();
    CHECK(b.connect()->reading());
    CHECK(b.connect()->closed);
}

TEST(deadline) {
    Bench b;
    b.listen();
    const auto idle = b.connect();
    b.executor->advance(std::chrono::seconds(14));
    b.executor->runAll();
    CHECK(!idle->closed);
    idle->deliver({"GET / HT"});               // Sending something doesn't buy time
    b.executor->runAll();
    b.executor->advance(std::chrono::seconds(1));
    b.executor->runAll();
    CHECK(idle->closed && idle->sent.empty());
}

TEST(aNewTokenCountsAtOnce) {
    Bench b;
    b.listen();
    const std::string old = b.request("GET /api/state");
    CHECK_EQ(b.ask(old), "HTTP/1.1 200 OK");
    b.server->resetPairingToken();
    CHECK_EQ(b.ask(old), "HTTP/1.1 401 Unauthorized");
    CHECK_EQ(b.ask(b.request("GET /api/state")), "HTTP/1.1 200 OK");
}

TEST(stoppingClosesConnections) {
    Bench b;
    b.listen();
    const auto idle = b.connect();
    b.settings->setEnabled(false);
    b.server->apply();
    b.executor->runAll();
    CHECK(idle->closed);
    CHECK(b.connect()->closed);                // Accepted by the system just before the end

    b.settings->setEnabled(true);
    b.server->apply();
    const auto late = std::make_shared<FakeConnection>("192.168.1.20");
    b.network->ports[0]->accepted(late);
    b.executor->runAll();
    CHECK(late->closed && !late->started);     // Of the listener before
    CHECK(b.connect()->reading());
}

TEST(aReadThatComesAfterTheCloseIsDropped) {
    // Each way the server closes a connection, before the network has reported it closed.
    using Close = void (*)(Bench&);
    const Close ways[] = {
        [](Bench& b) { b.server->stop(); },
        [](Bench& b) { b.settings->setPort(9000); b.server->apply(); },
        [](Bench& b) { b.executor->advance(std::chrono::seconds(15)); },
    };
    for (const Close close : ways) {
        for (const bool whole : {true, false}) {
            Bench b;
            b.listen();
            const auto connection = b.connect();
            connection->slow = true;
            const std::string bytes = b.request("POST /api/next");
            close(b);
            connection->deliver({whole ? bytes : bytes.substr(0, 10)});
            b.executor->runAll();
            CHECK(connection->closed && connection->sent.empty());
            CHECK(b.ran.empty());
            CHECK_EQ(connection->late, 0);
            connection->tellClosed();
            b.executor->runAll();
        }
    }
}

TEST(anAnswerThatComesAfterTheCloseIsDropped) {
    Bench b;
    b.listen();
    const auto connection = b.connect();
    connection->slow = true;
    connection->deliver({b.request("POST /api/next")});
    b.executor->runLane("foo_jl_remote.server");
    b.server->stop();
    b.executor->runAll();
    CHECK_EQ(b.ran.size(), 1);                 // It was already waiting for the main thread
    CHECK(connection->closed && connection->sent.empty());
    CHECK_EQ(connection->late, 0);
}

TEST(quittingDuringARequest) {
    Bench b;
    b.listen();
    const auto waiting = b.connect();
    waiting->deliver({b.request("POST /api/play")});
    b.executor->runLane("foo_jl_remote.server");   // The player is asked after the quit
    b.server->shutdown();
    b.executor->runAll();
    CHECK(b.ran.empty());
    CHECK(waiting->closed);
}

TEST(theServerGoesBeforeItsCallbacks) {
    Bench b;
    b.listen();
    const auto waiting = b.connect();
    const auto idle = b.connect();
    waiting->deliver({b.request("POST /api/play")});
    b.executor->runLane("foo_jl_remote.server");
    const auto port = b.network->ports.back();
    port->changed({ListenerEvent::Kind::Waiting});
    b.server.reset();
    b.executor->runAll();
    CHECK(b.ran.empty());
    CHECK(port->stopped && waiting->closed && idle->closed);
    CHECK_EQ(b.changes(), "");
    port->changed({ListenerEvent::Kind::Ready});
    b.executor->runAll();
}

TEST(links) {
    Bench b;
    b.settings->setPort(9000);
    CHECK_EQ(b.server->links().size(), 1);
    CHECK_EQ(b.server->links().front(), "http://192.168.1.5:9000/#k=AAAAAAAAAAAAAAAAAAAAAA");

    Bench none;
    none.network->list.reset();
    CHECK(none.server->links().empty());
    CHECK_EQ(none.store->getString(kTokenKey, "none"), "none");
    none.network->list = std::vector<NetworkInterface>{};
    CHECK(none.server->links().empty());
    CHECK_EQ(none.settings->store().getString(kTokenKey, "none"), "AAAAAAAAAAAAAAAAAAAAAA");
}
