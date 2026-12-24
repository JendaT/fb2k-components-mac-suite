#include "Services.h"
#include "common/tests/HttpChecks.h"
#include <arpa/inet.h>
#include <netinet/in.h>
#include <sys/socket.h>
#include <unistd.h>

const bool seesCutChunks = false, unpacks = true;
std::shared_ptr<jl::HttpClient> newClient(const jl::HttpClientOptions& options) { return jl::makeHttpClient(options); }

namespace {
struct MacSocket final : Socket {
    explicit MacSocket(int fd) : fd(fd) { const int on = 1; ::setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, sizeof on); }
    ~MacSocket() override { ::close(fd); }
    int read(char* into, int most) override { return static_cast<int>(::recv(fd, into, static_cast<std::size_t>(most), 0)); }
    bool write(std::string_view s) override {
        while (!s.empty()) { const ssize_t n = ::send(fd, s.data(), s.size(), 0); if (n <= 0) return false; s.remove_prefix(static_cast<std::size_t>(n)); }
        return true;
    }
    void shut() override { ::shutdown(fd, SHUT_RDWR); }
    const int fd;
};
struct MacPort final : Port {
    MacPort() : fd(::socket(AF_INET, SOCK_STREAM, 0)) {
        sockaddr_in a{};
        a.sin_family = AF_INET;
        a.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
        ::bind(fd, reinterpret_cast<sockaddr*>(&a), sizeof a);
        ::listen(fd, 64);
        socklen_t size = sizeof a;
        ::getsockname(fd, reinterpret_cast<sockaddr*>(&a), &size);
        port = ntohs(a.sin_port);
    }
    ~MacPort() override { ::close(fd); }
    int number() const override { return port; }
    std::unique_ptr<Socket> accept() override {
        const int s = ::accept(fd, nullptr, nullptr);
        if (s < 0 || stopped) { if (s >= 0) ::close(s); return nullptr; }
        return std::make_unique<MacSocket>(s);
    }
    void shut() override {                                         // a connection of our own wakes accept
        stopped = true;
        sockaddr_in a{};
        a.sin_family = AF_INET;
        a.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
        a.sin_port = htons(static_cast<std::uint16_t>(port));
        const int s = ::socket(AF_INET, SOCK_STREAM, 0);
        ::connect(s, reinterpret_cast<sockaddr*>(&a), sizeof a);
        ::close(s);
    }
    const int fd;
    int port = 0;
    std::atomic<bool> stopped = false;
};
}
std::unique_ptr<Port> openPort() { return std::make_unique<MacPort>(); }
