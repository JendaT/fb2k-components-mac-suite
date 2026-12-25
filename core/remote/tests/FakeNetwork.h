#pragma once

#include "common/tests/Check.h"
#include "remote/Listener.h"
#include <memory>
#include <utility>
#include <vector>

JL_COMPONENT_BEGIN(remote)

struct FakeConnection final : Connection {
    explicit FakeConnection(std::string ip) : ip_(std::move(ip)) {}
    std::string address() const override { return ip_; }
    void start(std::function<void()> closed) override { started = true; closed_ = std::move(closed); }
    void receive(std::size_t most, std::function<void(const Read&)> done) override {
        if (closed) { ++late; return; }
        CHECK(started && !reading());
        CHECK_EQ(most, 65536);
        done_ = std::move(done);
    }
    void send(std::string bytes) override {
        if (closed) { ++late; return; }
        sent += bytes;
        close();
    }
    void close() override {
        closed = true;
        if (!slow) tellClosed();
    }
    void tellClosed() { if (auto told = std::exchange(closed_, nullptr)) told(); }

    bool reading() const { return static_cast<bool>(done_); }
    void deliver(const Read& read) { if (auto done = std::exchange(done_, nullptr)) done(read); }

    bool started = false, closed = false;
    bool slow = false;                         // closed is reported by tellClosed() alone, as a network thread does it later
    int late = 0;                              // Reads and answers asked of it after close()
    std::string sent;

private:
    std::string ip_;
    std::function<void()> closed_;
    std::function<void(const Read&)> done_;
};

struct FakeNetwork final : Network {
    struct Port {
        int number = 0;
        bool started = false, stopped = false;
        std::function<void(const ListenerEvent&)> changed;
        std::function<void(std::shared_ptr<Connection>)> accepted;
    };
    struct FakeListener final : Listener {
        explicit FakeListener(std::shared_ptr<Port> p) : port(std::move(p)) {}
        void start(std::function<void(const ListenerEvent&)> changed, std::function<void(std::shared_ptr<Connection>)> accepted) override {
            port->started = true;
            port->changed = std::move(changed);
            port->accepted = std::move(accepted);
        }
        void stop() override { port->stopped = true; }
        std::shared_ptr<Port> port;
    };
    std::unique_ptr<Listener> makeListener(int number) override {
        if (refuse) return nullptr;
        ports.push_back(std::make_shared<Port>(Port{number}));
        return std::make_unique<FakeListener>(ports.back());
    }
    std::optional<std::vector<NetworkInterface>> interfaces() override { return list; }

    bool refuse = false;
    std::vector<std::shared_ptr<Port>> ports;
    std::optional<std::vector<NetworkInterface>> list = std::vector<NetworkInterface>{{"192.168.1.5", NetworkInterface::Reach::Preferred, true}};
};

JL_COMPONENT_END
