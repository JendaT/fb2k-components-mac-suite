#include <winsock2.h>
#include <ws2tcpip.h>
#include "Services.h"
#include "common/tests/HttpChecks.h"

const bool isWindows = GetProcAddress(GetModuleHandleW(L"ntdll.dll"), "wine_get_version") == nullptr;
const bool seesCutChunks = isWindows, unpacks = isWindows;
std::shared_ptr<jl::HttpClient> newClient(const jl::HttpClientOptions& options) { return jl::makeHttpClient(options); }

namespace {
struct Library { Library() { WSADATA d; WSAStartup(MAKEWORD(2, 2), &d); } };
struct WinSocket final : Socket {
    explicit WinSocket(SOCKET s) : s(s) {}
    ~WinSocket() override { closesocket(s); }
    int read(char* into, int most) override { return recv(s, into, most, 0); }
    bool write(std::string_view t) override {
        while (!t.empty()) { const int n = ::send(s, t.data(), static_cast<int>(t.size()), 0); if (n <= 0) return false; t.remove_prefix(static_cast<std::size_t>(n)); }
        return true;
    }
    void shut() override { shutdown(s, SD_BOTH); CancelIoEx(reinterpret_cast<HANDLE>(s), nullptr); }   // the second ends a read that waits already
    const SOCKET s;
};
struct WinPort final : Port {
    WinPort() {
        static const Library library;
        s = socket(AF_INET, SOCK_STREAM, 0);
        bind(s, reinterpret_cast<sockaddr*>(&at), sizeof at);
        listen(s, 64);
        int size = sizeof at;
        getsockname(s, reinterpret_cast<sockaddr*>(&at), &size);
    }
    ~WinPort() override { closesocket(s); }
    int number() const override { return ntohs(at.sin_port); }
    std::unique_ptr<Socket> accept() override {
        const SOCKET c = ::accept(s, nullptr, nullptr);
        if (c == INVALID_SOCKET || stopped) { if (c != INVALID_SOCKET) closesocket(c); return nullptr; }
        return std::make_unique<WinSocket>(c);
    }
    void shut() override {                                         // a connection of our own wakes accept
        stopped = true;
        const SOCKET c = socket(AF_INET, SOCK_STREAM, 0);
        connect(c, reinterpret_cast<const sockaddr*>(&at), sizeof at);
        closesocket(c);
    }
    static sockaddr_in local() { sockaddr_in a{}; a.sin_family = AF_INET; a.sin_addr.s_addr = htonl(INADDR_LOOPBACK); return a; }
    SOCKET s = INVALID_SOCKET;
    sockaddr_in at = local();
    std::atomic<bool> stopped = false;
};
}
std::unique_ptr<Port> openPort() { return std::make_unique<WinPort>(); }
