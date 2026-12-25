//
//  BrokenConnectionTests.mm
//  foo_jl_scrobble_mac
//
//  A Pleroma server in this program that takes a play and then hangs up, asked
//  with the system's HTTP client. Pleroma can't recognise a play it already has.
//

#include "Services.h"

#include <arpa/inet.h>
#include <netinet/in.h>
#include <sys/socket.h>
#include <unistd.h>

#include <atomic>
#include <thread>

#include "common/Numbers.h"
#include "common/tests/Check.h"
#include "common/tests/Fakes.h"
#include "scrobble/TokenBackends.h"

using namespace jl;
using namespace jl::scrobble;
using Outcome = SubmitResult::Outcome;

namespace {

/// Reads each request to its end, writes the same bytes and closes
class HangingUp {
public:
    explicit HangingUp(std::string bytes) : bytes_(std::move(bytes)), socket_(::socket(AF_INET, SOCK_STREAM, 0)) {
        address_.sin_family = AF_INET;
        address_.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
        CHECK_EQ(::bind(socket_, reinterpret_cast<sockaddr *>(&address_), sizeof address_), 0);
        CHECK_EQ(::listen(socket_, 8), 0);
        socklen_t size = sizeof address_;
        ::getsockname(socket_, reinterpret_cast<sockaddr *>(&address_), &size);
        thread_ = std::thread([this] { serve(); });
    }
    ~HangingUp() {
        ending_ = true;
        const int wakes = ::socket(AF_INET, SOCK_STREAM, 0);
        ::connect(wakes, reinterpret_cast<sockaddr *>(&address_), sizeof address_);
        ::close(wakes);
        thread_.join();
        ::close(socket_);
    }
    std::string url() const { return "http://127.0.0.1:" + std::to_string(ntohs(address_.sin_port)); }
    int plays() const { return plays_; }

private:
    void serve() {
        while (true) {
            const int client = ::accept(socket_, nullptr, nullptr);
            if (ending_ || client < 0) {
                if (client >= 0) ::close(client);
                return;
            }
            const int on = 1;
            ::setsockopt(client, SOL_SOCKET, SO_NOSIGPIPE, &on, sizeof on);
            std::string text;
            char buffer[4096];
            while (!isWhole(text)) {
                const ssize_t n = ::recv(client, buffer, sizeof buffer, 0);
                if (n <= 0) break;
                text.append(buffer, static_cast<std::size_t>(n));
            }
            if (isWhole(text)) ++plays_;
            ::send(client, bytes_.data(), bytes_.size(), 0);
            ::close(client);
        }
    }
    static bool isWhole(const std::string &text) {
        const std::size_t end = text.find("\r\n\r\n"), length = text.find("Content-Length: ");
        if (end == std::string::npos) return false;
        return length == std::string::npos || text.size() >= end + 4 + static_cast<std::size_t>(std::atoi(text.c_str() + length + 16));
    }
    const std::string bytes_;
    const int socket_;
    sockaddr_in address_{};
    std::atomic<bool> ending_ = false;
    std::atomic<int> plays_ = 0;
    std::thread thread_;
};

/// The system's client, but each answer is there when send returns
struct Waiting final : HttpClient {
    const std::shared_ptr<HttpClient> real = makeHttpClient(ServiceHttp::httpOptions());
    void send(HttpRequest request, CancelToken, HttpDone done) override { done(real->sendAndWait(std::move(request), nullptr)); }
    Result<HttpResponse> sendAndWait(HttpRequest request, const std::function<bool()> &aborted) override { return real->sendAndWait(std::move(request), aborted); }
};

Outcome submitTo(const std::string &server) {
    const auto clock = std::make_shared<ManualClock>(fromUnixSeconds(1760000000));
    const auto executor = std::make_shared<ManualExecutor>(clock);
    ServiceHttp http(std::make_shared<Waiting>(), executor);
    PleromaBackend backend(http);
    backend.setCredentials({server, "", "token", ""});
    std::optional<Outcome> outcome;
    backend.submit({makeTrack("Artist", "Title", 200, clock->wall())}, [&](const SubmitResult &r) { outcome = r.outcome; });
    executor->runMain();
    CHECK(outcome.has_value());
    return outcome.value_or(Outcome::Accepted);
}

} // namespace

TEST(play_that_arrived_is_not_sent_again) {
    for (const char *answer : {"", "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: 1000\r\n\r\n{\"title\":"}) {
        HangingUp server(answer);
        test::report(submitTo(server.url()) == Outcome::Drop, __FILE__, __LINE__, answer);
        CHECK_EQ(server.plays(), 1);
    }
}

// As in 1.5.0, which can post these twice
TEST(answers_cut_elsewhere_are_retried) {
    for (const char *answer : {"HTTP/1.1 200 OK\r\nContent-Le", "HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n9\r\n{\"title\":\r\n"}) {
        HangingUp server(answer);
        test::report(submitTo(server.url()) == Outcome::Retry, __FILE__, __LINE__, answer);
        CHECK_EQ(server.plays(), 1);
    }
}

TEST(play_that_never_left_is_retried) {
    std::string nobody;
    { nobody = HangingUp("").url(); }
    CHECK(submitTo(nobody) == Outcome::Retry);
}
