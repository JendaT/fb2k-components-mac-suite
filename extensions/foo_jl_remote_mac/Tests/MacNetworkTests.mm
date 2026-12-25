//
//  MacNetworkTests.mm
//
//  Listener and connections against real sockets. On the loopback address
//  only: a listener on all of them would make the firewall ask the user.
//

#import <Network/Network.h>

static nw_listener_t loopbackListener(const char* port, nw_parameters_t params) {
    nw_parameters_set_local_endpoint(params, nw_endpoint_create_host("127.0.0.1", port));
    return nw_listener_create(params);
}
#define nw_listener_create_with_port loopbackListener
#include "../src/Integration/MacNetwork.mm"
#undef nw_listener_create_with_port

#include "common/tests/Check.h"
#include <atomic>
#include <mutex>
#include <netinet/in.h>
#include <sys/socket.h>
#include <sys/time.h>
#include <unistd.h>

using namespace jl::remote;

namespace {

constexpr int kSeconds = 30;                   // Long, for a busy machine; nothing waits for it to pass

// Something another thread hands over.
template <class T> class Mailbox {
public:
    void put(T v) {
        { std::lock_guard lock(mutex_); values_.push_back(std::move(v)); }
        dispatch_semaphore_signal(count_);
    }
    std::optional<T> take(double seconds = kSeconds) {
        if (dispatch_semaphore_wait(count_, dispatch_time(DISPATCH_TIME_NOW, (int64_t)(seconds * NSEC_PER_SEC))) != 0) return std::nullopt;
        std::lock_guard lock(mutex_);
        T v = std::move(values_.front());
        values_.erase(values_.begin());
        return v;
    }
private:
    std::mutex mutex_;
    std::vector<T> values_;
    dispatch_semaphore_t count_ = dispatch_semaphore_create(0);
};

struct sockaddr_in loopback(int port) {
    struct sockaddr_in a = {};
    a.sin_len = sizeof(a);
    a.sin_family = AF_INET;
    a.sin_port = htons((uint16_t)port);
    a.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
    return a;
}

// A listening socket on a port that was free.
struct Occupied {
    int fd = socket(AF_INET, SOCK_STREAM, 0), port = 0;
    Occupied() {
        struct sockaddr_in a = loopback(0);
        CHECK_EQ(bind(fd, (struct sockaddr*)&a, sizeof(a)), 0);
        CHECK_EQ(listen(fd, 1), 0);
        socklen_t size = sizeof(a);
        getsockname(fd, (struct sockaddr*)&a, &size);
        port = ntohs(a.sin_port);
    }
    ~Occupied() { close(fd); }
};

struct Socket {
    int fd = socket(AF_INET, SOCK_STREAM, 0);
    explicit Socket(int port) {
        struct sockaddr_in a = loopback(port);
        CHECK_EQ(::connect(fd, (struct sockaddr*)&a, sizeof(a)), 0);
        struct timeval limit = {kSeconds, 0};
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &limit, sizeof(limit));
    }
    ~Socket() { ::close(fd); }
    void write(const std::string& s) { CHECK_EQ(::send(fd, s.data(), s.size(), 0), (ssize_t)s.size()); }
    // Up to the end the other side made.
    std::string rest() {
        std::string all;
        char buf[65536];
        ssize_t n;
        while ((n = recv(fd, buf, sizeof(buf), 0)) > 0) all.append(buf, (size_t)n);
        CHECK_EQ(n, 0);
        return all;
    }
};

struct Got { std::string bytes; bool ended = false, failed = false; };

struct Served {
    int port = Occupied().port;
    std::shared_ptr<Network> network = makeMacNetwork();
    std::shared_ptr<Mailbox<ListenerEvent>> events = std::make_shared<Mailbox<ListenerEvent>>();
    std::shared_ptr<Mailbox<std::shared_ptr<Connection>>> accepted = std::make_shared<Mailbox<std::shared_ptr<Connection>>>();
    std::unique_ptr<Listener> listener = network->makeListener(port);

    void start() {
        CHECK(listener);
        listener->start([events = events](const ListenerEvent& e) { events->put(e); },
                        [accepted = accepted](std::shared_ptr<Connection> c) { accepted->put(std::move(c)); });
    }
    void ready() {
        start();
        auto event = events->take();
        // Another program can take the port once it is free.
        for (int i = 0; i < 5 && event && event->addressInUse; ++i) {
            port = Occupied().port;
            listener = network->makeListener(port);
            start();
            event = events->take();
        }
        CHECK(event && event->kind == ListenerEvent::Kind::Ready);
    }
};

Got read(Connection& connection) {
    const auto box = std::make_shared<Mailbox<Got>>();
    connection.receive(65536, [box](const Connection::Read& r) { box->put({std::string(r.bytes), r.ended, r.failed}); });
    const auto got = box->take();
    CHECK(got);
    return got.value_or(Got{});
}

} // namespace

TEST(requestAndAnswer) {
    Served s;
    s.ready();
    Socket client(s.port);
    const auto connection = s.accepted->take().value_or(nullptr);
    CHECK(connection);
    if (!connection) return;
    CHECK_EQ(connection->address(), "127.0.0.1");

    const auto closed = std::make_shared<Mailbox<int>>();
    connection->start([closed] { closed->put(1); });
    client.write("first");
    CHECK_EQ(read(*connection).bytes, "first");
    client.write("second");
    shutdown(client.fd, SHUT_WR);
    Got got = read(*connection);
    if (!got.ended) got.ended = read(*connection).ended;   // The end may come by itself
    CHECK_EQ(got.bytes, "second");
    CHECK(got.ended && !got.failed);

    const std::string answer(300000, 'x');     // More than the buffers of a socket hold
    connection->send(answer);
    CHECK(client.rest() == answer);
    CHECK(closed->take());
    connection->close();
    CHECK(!closed->take(0.1));                 // Told once
}

TEST(closing) {
    Served s;
    s.ready();
    Socket started(s.port);
    if (const auto connection = s.accepted->take().value_or(nullptr)) {
        const auto closed = std::make_shared<Mailbox<int>>();
        const auto pending = std::make_shared<Mailbox<bool>>();
        connection->start([closed] { closed->put(1); });
        connection->receive(65536, [pending](const Connection::Read& r) { pending->put(r.bytes.empty() && (r.ended || r.failed)); });
        connection->close();
        CHECK_EQ(started.rest(), "");
        CHECK(closed->take());
        CHECK(pending->take().value_or(false));   // The read that was waiting ends too, as an end or as an error
    } else {
        CHECK(!"accepted");
    }

    Socket refused(s.port);
    if (const auto connection = s.accepted->take().value_or(nullptr)) connection->close();
    char byte;
    CHECK(recv(refused.fd, &byte, 1, 0) <= 0); // Closed before it was started

    s.listener->stop();
}

TEST(callsAfterTheEnd) {
    Served s;
    s.ready();
    for (int i = 0; i < 20; ++i) {
        Socket client(s.port);
        auto connection = s.accepted->take().value_or(nullptr);
        CHECK(connection);
        if (!connection) return;
        // The last reference goes inside the callback, as soon as the calls below are over.
        const auto held = std::make_shared<Mailbox<std::shared_ptr<Connection>>>();
        const auto closed = std::make_shared<Mailbox<int>>();
        connection->start([held, closed] { held->take(); closed->put(1); });
        connection->close();
        const auto late = std::make_shared<Mailbox<bool>>();
        connection->send("late");
        connection->receive(65536, [late](const Connection::Read& r) { late->put(r.bytes.empty() && (r.ended || r.failed)); });
        held->put(std::move(connection));
        CHECK_EQ(client.rest(), "");
        CHECK(closed->take());
        CHECK(late->take(0.05).value_or(true));   // It may stay unanswered
    }
}

TEST(aPortInUse) {
    Occupied other;
    Served s;
    s.port = other.port;
    s.listener = s.network->makeListener(other.port);
    s.start();
    const auto event = s.events->take();
    CHECK(event && event->kind == ListenerEvent::Kind::Failed && event->addressInUse);
    CHECK_EQ(event ? event->error : "", "Address already in use");
}

TEST(interfaces) {
    const auto all = makeMacNetwork()->interfaces();
    CHECK(all);
    bool loopbackSeen = false;
    for (const NetworkInterface& i : all.value_or(std::vector<NetworkInterface>())) {
        if (i.address == "127.0.0.1") loopbackSeen = i.loopback && i.running;
    }
    CHECK(loopbackSeen);
}

TEST(names) {
    using Reach = NetworkInterface::Reach;
    CHECK(reachOf("en0") == Reach::Preferred);
    CHECK(reachOf("en12") == Reach::Preferred);
    CHECK(reachOf("ppp0") == Reach::Normal);
    for (const char* name : {"bridge100", "utun3", "vmnet8", "awdl0", "llw0", "anpi1"}) CHECK(reachOf(name) == Reach::Unreachable);
    CHECK(reachOf(nullptr) == Reach::Unreachable);
}
