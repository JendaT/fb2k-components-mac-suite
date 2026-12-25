#import <Foundation/Foundation.h>
#include "common/tests/Check.h"
#include "../src/Services/RangeFetch.h"
#include <arpa/inet.h>
#include <condition_variable>
#include <mutex>
#include <netinet/in.h>
#include <sys/socket.h>
#include <thread>
#include <unistd.h>

using namespace cloud_streamer;

// One answer for each connection, by the path.
struct Server {
    int listener = socket(AF_INET, SOCK_STREAM, 0), port = 0;
    std::mutex mutex;
    std::string request;

    Server() {
        sockaddr_in a{};
        a.sin_family = AF_INET;
        a.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
        bind(listener, (sockaddr*)&a, sizeof a);
        listen(listener, 16);
        socklen_t size = sizeof a;
        getsockname(listener, (sockaddr*)&a, &size);
        port = ntohs(a.sin_port);
        std::thread([this] { for (int s; (s = accept(listener, nullptr, nullptr)) >= 0;) answer(s); }).detach();
    }
    void answer(int s) {
        std::string got;
        char part[4096];
        while (got.find("\r\n\r\n") == std::string::npos) {
            const ssize_t n = recv(s, part, sizeof part, 0);
            if (n <= 0) { close(s); return; }
            got.append(part, (size_t)n);
        }
        { std::lock_guard<std::mutex> lock(mutex); request = got; }
        std::string head = "HTTP/1.1 206 Partial Content\r\nContent-Range: bytes 100-104/2000\r\nSet-Cookie: a=b\r\n";
        if (got.starts_with("GET /whole")) head = "HTTP/1.1 200 OK\r\n";
        if (got.starts_with("GET /refused")) head = "HTTP/1.1 403 Forbidden\r\n";
        const std::string all = head + "Content-Length: 5\r\nConnection: close\r\n\r\nsound";
        send(s, all.data(), all.size(), 0);
        close(s);
    }
    std::string last() { std::lock_guard<std::mutex> lock(mutex); return request; }
    std::string address(const std::string& path) const { return "http://127.0.0.1:" + std::to_string(port) + path; }
};
static Server& server = *new Server;

static RangeResponse fetched(const std::string& link, uint64_t offset = 100, uint64_t length = 5) {
    std::mutex mutex;
    std::condition_variable changed;
    bool done = false;
    RangeResponse out;
    fetchRange(link, offset, length, [&](const RangeResponse& r) {
        std::lock_guard<std::mutex> lock(mutex);
        out = r;
        done = true;
        changed.notify_all();
    });
    std::unique_lock<std::mutex> lock(mutex);
    CHECK(changed.wait_for(lock, std::chrono::seconds(20), [&] { return done; }));
    return out;
}
static bool sent(const std::string& line) { return server.last().find("\r\n" + line + "\r\n") != std::string::npos; }

TEST(range) {
    for (int turn = 0; turn < 2; ++turn) {                         // the second would bring the cookie back
        const RangeResponse r = fetched(server.address("/a?x=1%2F2"));
        CHECK_EQ(r.status, 206);
        CHECK_EQ(r.totalSize, 2000);
        CHECK(r.message.empty());
        CHECK(r.data && std::string(r.data->begin(), r.data->end()) == "sound");
        CHECK(server.last().starts_with("GET /a?x=1%2F2 HTTP/1.1\r\n"));
        CHECK(sent("Range: bytes=100-104"));
        CHECK(sent("Accept-Encoding: identity"));
        CHECK_EQ(server.last().find("Cookie"), std::string::npos);
    }
}

TEST(otherAnswers) {
    RangeResponse r = fetched(server.address("/whole"));
    CHECK(r.status == 200 && r.totalSize == 0 && r.message.empty() && r.data->size() == 5);
    r = fetched(server.address("/refused"));
    CHECK(r.status == 403 && r.message.empty());
    r = fetched("http://127.0.0.1:1/a");
    CHECK_EQ(r.status, 0);
    CHECK(!r.data);
    CHECK_EQ(r.message, "Could not connect to the server.");
}

TEST(noRequest) {
    for (const auto& [link, length] : {std::pair<std::string, uint64_t>{"\xff", 5}, {"http://127.0.0.1:1/a", 0}}) {
        bool told = false;
        fetchRange(link, 0, length, [&](const RangeResponse& r) {
            told = true;
            CHECK_EQ(r.status, 0);
            CHECK_EQ(r.message, "the stream's address is not valid");
        });
        CHECK(told);                                               // inside the call
    }
}
