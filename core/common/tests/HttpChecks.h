#pragma once
#include "common/Http.h"
#include "common/Numbers.h"
#include "common/Text.h"
#include "common/tests/Check.h"
#include <atomic>
#include <chrono>
#include <condition_variable>
#include <map>
#include <mutex>
#include <thread>
// What every HttpClient has to do, asked of a server in this program. A test that includes this defines:
std::shared_ptr<jl::HttpClient> newClient(const jl::HttpClientOptions& options);
extern const bool seesCutChunks;                                   // whether a chunked body that breaks off is an error. For NSURLSession it is the whole
extern const bool unpacks;                                         // Wine's WinHTTP can't
struct Socket {
    virtual ~Socket() = default;                                   // closes
    virtual int read(char* into, int most) = 0;                    // 0 or less: the end
    virtual bool write(std::string_view s) = 0;                    // false: the other side has gone
    virtual void shut() = 0;                                       // any thread; the two above return
};
struct Port {
    virtual ~Port() = default;
    virtual int number() const = 0;
    virtual std::unique_ptr<Socket> accept() = 0;                  // nullptr after shut()
    virtual void shut() = 0;
};
std::unique_ptr<Port> openPort();                                  // on 127.0.0.1

namespace {
using namespace std::chrono_literals;
using jl::ErrorKind;
using jl::HttpRequest;
using jl::HttpResponse;
using jl::Result;
constexpr auto kLong = 120s;                                       // the machine may be busy

struct Asked { std::string method, path; jl::Headers headers; std::string body; };
std::string reply(int status, const std::string& headers, const std::string& body) {
    return "HTTP/1.1 " + std::to_string(status) + " Status\r\nContent-Length: " + std::to_string(body.size()) + "\r\n" + headers + "\r\n" + body;
}

class Server {
public:
    using Answer = std::function<void(const Asked&, Socket&)>;     // writes the response; the connection stays open after it
    explicit Server(Answer answer) : answer_(std::move(answer)), thread_([this] { accept(); }) {}
    ~Server() {
        port_->shut();
        thread_.join();
        { const std::lock_guard l(mutex_); for (const auto& s : sockets_) s->shut(); }
        for (std::thread& t : threads_) t.join();
    }
    std::string url(const std::string& path, const std::string& host = "127.0.0.1") const { return "http://" + host + ':' + std::to_string(port_->number()) + path; }
    std::vector<Asked> asked() { const std::lock_guard l(mutex_); return asked_; }
    bool waitFor(std::size_t requests) { std::unique_lock l(mutex_); return came_.wait_for(l, kLong, [&] { return asked_.size() >= requests; }); }

private:
    void accept() {
        while (std::shared_ptr<Socket> s = port_->accept()) {
            const std::lock_guard l(mutex_);
            sockets_.push_back(s);
            threads_.emplace_back([this, s] { serve(*s); });
        }
    }
    void serve(Socket& s) {
        std::string text;
        while (true) {
            std::size_t end;
            char buffer[4096];
            while ((end = text.find("\r\n\r\n")) == std::string::npos) { const int n = s.read(buffer, sizeof buffer); if (n <= 0) return; text.append(buffer, static_cast<std::size_t>(n)); }
            Asked a;
            const std::string head = text.substr(0, end);
            text.erase(0, end + 4);
            const auto lines = jl::text::split(head, "\r\n");
            const auto first = jl::text::split(lines[0], " ");
            a.method = first[0];
            a.path = first.size() > 1 ? first[1] : "";
            for (std::size_t i = 1; i < lines.size(); ++i) { const auto colon = lines[i].find(':'); a.headers.emplace_back(lines[i].substr(0, colon), jl::text::trim(lines[i].substr(colon + 1))); }
            const std::size_t length = static_cast<std::size_t>(jl::num::parseUInt(jl::header(a.headers, "Content-Length")).value_or(0));
            while (text.size() < length) { const int n = s.read(buffer, sizeof buffer); if (n <= 0) return; text.append(buffer, static_cast<std::size_t>(n)); }
            a.body = text.substr(0, length);
            text.erase(0, length);
            { const std::lock_guard l(mutex_); asked_.push_back(a); came_.notify_all(); }
            answer_(a, s);
        }
    }
    const Answer answer_;
    const std::unique_ptr<Port> port_ = openPort();
    std::mutex mutex_;
    std::condition_variable came_;
    std::vector<Asked> asked_;
    std::vector<std::shared_ptr<Socket>> sockets_;
    std::vector<std::thread> threads_;
    std::thread thread_;
};

struct Waiting {
    std::mutex mutex;
    std::condition_variable changed;
    std::optional<Result<HttpResponse>> result;
    std::atomic<int> calls = 0;
    Result<HttpResponse> wait() {
        std::unique_lock l(mutex);
        const bool came = changed.wait_for(l, kLong, [&] { return result.has_value(); });
        CHECK(came);
        return came ? *result : Result<HttpResponse>(jl::Error{ErrorKind::Failed, -1, "no answer"});
    }
    bool has() { const std::lock_guard l(mutex); return result.has_value(); }
};
std::shared_ptr<Waiting> send(jl::HttpClient& c, HttpRequest r, const jl::CancelToken& cancel = {}) {
    const auto w = std::make_shared<Waiting>();
    std::unique_lock held(w->mutex);                               // done inside send would hang here
    c.send(std::move(r), cancel, [w](Result<HttpResponse> a) { ++w->calls; const std::lock_guard l(w->mutex); w->result = std::move(a); w->changed.notify_all(); });
    return w;
}
std::string textOf(const Result<HttpResponse>& r) { return r ? std::string(r.value().body.begin(), r.value().body.end()) : "(error " + r.error().message + ")"; }
int statusOf(const Result<HttpResponse>& r) { return r ? r.value().status : -1; }
ErrorKind kindOf(const Result<HttpResponse>& r) { return r ? ErrorKind::None : r.error().kind; }
void echo(const Asked& a, Socket& s) { s.write(reply(200, "X-Path: " + a.path + "\r\n", a.method + ' ' + a.path + ' ' + a.body)); }
std::string chunk(const std::string& s) { return jl::num::hex(s.size()) + "\r\n" + s + "\r\n"; }
const std::string kChunked = "HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n";
}

TEST(requestAndResponse) {
    Server server([](const Asked& a, Socket& s) {
        if (a.path == "/none") s.write(reply(404, "", "nothing here"));
        else if (a.path == "/login") s.write(reply(401, "WWW-Authenticate: Basic realm=\"x\"\r\n", "who"));
        else echo(a, s);
    });
    const auto c = newClient({.userAgent = "jl-test/1"});
    const auto r = send(*c, {.url = server.url("/a?b=c%20d"), .headers = {{"X-One", "1"}, {"Accept", "text/plain"}}})->wait();
    CHECK_EQ(textOf(r), "GET /a?b=c%20d ");
    CHECK_EQ(statusOf(r), 200);
    CHECK(r && jl::header(r.value().headers, "x-path") == "/a?b=c%20d");
    CHECK(r && r.value().finalUrl == server.url("/a?b=c%20d"));
    CHECK_EQ(textOf(send(*c, {.method = "POST", .url = server.url("/p"), .headers = {{"Content-Type", "text/x"}}, .body = {'h', 'i'}})->wait()), "POST /p hi");
    CHECK_EQ(textOf(send(*c, {.method = "PUT", .url = server.url("/p"), .body = jl::Bytes(300000, 'z')})->wait()), "PUT /p " + std::string(300000, 'z'));
    CHECK_EQ(statusOf(send(*c, {.method = "DELETE", .url = server.url("/p")})->wait()), 200);
    const auto none = c->sendAndWait({.url = server.url("/none")}, nullptr);
    CHECK_EQ(statusOf(none), 404);
    CHECK_EQ(textOf(none), "nothing here");
    const auto asked = server.asked();
    CHECK_EQ(asked.size(), 5u);
    if (asked.size() < 2) return;
    CHECK_EQ(jl::header(asked[0].headers, "User-Agent"), "jl-test/1");
    CHECK_EQ(jl::header(asked[0].headers, "X-One"), "1");
    CHECK_EQ(jl::header(asked[0].headers, "Accept"), "text/plain");
    CHECK_EQ(jl::header(asked[1].headers, "Content-Type"), "text/x");
    CHECK_EQ(statusOf(send(*c, {.url = server.url("/login")})->wait()), 401);
}

TEST(whatIsNotSent) {
    Server server(echo);
    const auto c = newClient({});
    CHECK_EQ(kindOf(send(*c, {.url = "ftp://127.0.0.1/"})->wait()), ErrorKind::Malformed);
    CHECK_EQ(kindOf(send(*c, {.url = ""})->wait()), ErrorKind::Malformed);
    CHECK_EQ(kindOf(send(*c, {.url = server.url("/"), .headers = {{"A", "b\r\nEvil: 1"}}})->wait()), ErrorKind::Malformed);
    CHECK_EQ(kindOf(c->sendAndWait({.url = "file:///etc/hosts"}, nullptr)), ErrorKind::Malformed);
    const jl::CancelToken cancel;
    cancel.cancel();
    CHECK_EQ(kindOf(send(*c, {.url = server.url("/")}, cancel)->wait()), ErrorKind::Cancelled);
    int number = 0;
    { const auto port = openPort(); number = port->number(); }
    CHECK_EQ(kindOf(send(*c, {.url = "http://127.0.0.1:" + std::to_string(number) + "/"})->wait()), ErrorKind::Unreachable);
}

TEST(redirectsKeepSecretsAtHome) {
    int port = 0;
    Server server([&](const Asked& a, Socket& s) {
        const auto to = [&](const std::string& host, const std::string& path) { s.write(reply(302, "Location: http://" + host + ':' + std::to_string(port) + path + "\r\n", "moved")); };
        if (a.path == "/same") to("127.0.0.1", "/end");
        else if (a.path == "/other") to("localhost", "/end");
        else if (a.path == "/there") to("localhost", "/back");
        else if (a.path == "/back") to("127.0.0.1", "/end");
        else echo(a, s);
    });
    port = static_cast<int>(jl::num::parseInt(server.url("").substr(17)).value_or(0));
    const auto c = newClient({});
    const auto last = [&](const std::string& path) {
        const auto r = send(*c, {.url = server.url(path), .headers = {{"Authorization", "Bearer x"}, {"Cookie", "a=b"}, {"X-Own", "1"}}})->wait();
        CHECK_EQ(statusOf(r), 200);
        CHECK(r && r.value().finalUrl == server.url("/end", path == "/other" ? "localhost" : "127.0.0.1"));
        return server.asked().back().headers;
    };
    const jl::Headers same = last("/same");
    CHECK_EQ(jl::header(same, "Authorization"), "Bearer x");
    CHECK_EQ(jl::header(same, "Cookie"), "a=b");
    CHECK_EQ(jl::header(same, "X-Own"), "1");
    for (const char* path : {"/other", "/there"}) {
        const jl::Headers h = last(path);
        CHECK_EQ(jl::header(h, "Authorization"), "");
        CHECK_EQ(jl::header(h, "Cookie"), "");
        CHECK_EQ(jl::header(h, "X-Own"), "1");
    }
}

TEST(redirectsKeepTheSystemsOwnHeaders) {
    Server server([](const Asked& a, Socket& s) { if (a.path == "/go") s.write(reply(302, "Location: /end\r\n", "moved")); else echo(a, s); });
    const auto c = newClient({.userAgent = "jl-test/1"});
    for (const char* method : {"GET", "POST"}) {
        CHECK_EQ(textOf(send(*c, {.method = method, .url = server.url("/go"), .headers = {{"X-Own", "1"}}, .body = jl::Bytes(*method == 'P' ? 2 : 0, 'x')})->wait()), "GET /end ");
        const auto asked = server.asked();
        const jl::Headers &before = asked[asked.size() - 2].headers, &after = asked.back().headers;
        for (const char* name : {"Accept", "Accept-Encoding", "Accept-Language", "User-Agent", "X-Own"}) CHECK_EQ(jl::header(after, name), jl::header(before, name));
        CHECK_EQ(jl::header(after, "Accept"), "*/*");
        for (const char* name : {"Content-Type", "Content-Length", "Referer"}) CHECK_EQ(jl::header(after, name), "");
    }
}

TEST(aHeaderGivenTwice) {
    Server server([](const Asked& a, Socket& s) { if (a.path == "/go") s.write(reply(302, "Location: /end\r\n", "moved")); else echo(a, s); });
    const auto c = newClient({});
    CHECK_EQ(statusOf(send(*c, {.url = server.url("/go"), .headers = {{"X-A", "1"}, {"Cookie", "a=1"}, {"x-a", "2"}, {"Cookie", "b=2"}}})->wait()), 200);
    CHECK_EQ(server.asked().size(), 2u);
    for (const Asked& a : server.asked()) {
        CHECK_EQ(jl::header(a.headers, "X-A"), "1, 2");
        CHECK_EQ(jl::header(a.headers, "Cookie"), "a=1; b=2");
        CHECK_EQ(std::ranges::count_if(a.headers, [](const auto& h) { return jl::text::equalsAsciiCase(h.first, "x-a") || jl::text::equalsAsciiCase(h.first, "cookie"); }), 2);
    }
}

TEST(redirectsCanBeRefusedAndChanged) {
    Server server([](const Asked& a, Socket& s) {
        if (a.path == "/go") s.write(reply(302, "Location: /end\r\n", "moved"));
        else if (a.path == "/round") s.write(reply(302, "Location: /round\r\n", ""));
        else if (a.path == "/away") s.write(reply(302, "Location: ftp://127.0.0.1/x\r\n", ""));
        else if (a.path == "/nowhere") s.write(reply(302, "", "no address"));
        else if (a.path == "/keep") s.write(reply(307, "Location: /end\r\n", ""));
        else echo(a, s);
    });
    const auto c = newClient({});
    const auto refused = send(*c, {.url = server.url("/go"), .onRedirect = [](jl::Redirect& r) { r.follow = false; }})->wait();
    CHECK_EQ(statusOf(refused), 302);
    CHECK(refused && jl::header(refused.value().headers, "Location") == "/end" && refused.value().finalUrl == server.url("/go"));
    std::string seen;
    const auto changed = send(*c, {.url = server.url("/go"), .onRedirect = [&](jl::Redirect& r) { seen = r.url; r.headers.emplace_back("X-New", "2"); }})->wait();
    CHECK_EQ(statusOf(changed), 200);
    CHECK_EQ(seen, server.url("/end"));
    CHECK_EQ(jl::header(server.asked().back().headers, "X-New"), "2");
    CHECK_EQ(textOf(send(*c, {.method = "POST", .url = server.url("/go"), .headers = {{"Content-Type", "text/x"}}, .body = {'h', 'i'}})->wait()), "GET /end ");
    CHECK_EQ(jl::header(server.asked().back().headers, "Content-Type"), "");
    CHECK_EQ(textOf(send(*c, {.method = "POST", .url = server.url("/keep"), .headers = {{"Content-Type", "text/x"}}, .body = {'h', 'i'}})->wait()), "POST /end hi");
    CHECK_EQ(jl::header(server.asked().back().headers, "Content-Type"), "text/x");
    CHECK_EQ(kindOf(send(*c, {.url = server.url("/round")})->wait()), ErrorKind::Failed);
    CHECK_EQ(statusOf(send(*c, {.url = server.url("/nowhere")})->wait()), 302);
    const auto away = send(*c, {.url = server.url("/away")})->wait();
    CHECK(statusOf(away) == 302 || kindOf(away) == ErrorKind::Malformed);   // the Mac doesn't always ask us about it
}

TEST(sizesAreLimited) {
    Server server([](const Asked& a, Socket& s) {
        if (a.method == "HEAD") s.write("HTTP/1.1 200 OK\r\nContent-Length: 5000\r\n\r\n");
        else if (a.path == "/chunks") s.write(kChunked + chunk(std::string(600, 'a')) + chunk(std::string(400, 'b')) + chunk(""));
        else s.write(reply(200, "", std::string(1000, 'x')));
    });
    const auto c = newClient({});
    for (const char* path : {"/plain", "/chunks"}) {
        CHECK_EQ(textOf(send(*c, {.url = server.url(path), .maxBytes = 1000})->wait()).size(), 1000u);
        CHECK_EQ(kindOf(send(*c, {.url = server.url(path), .maxBytes = 999})->wait()), ErrorKind::TooLarge);
        std::uint64_t got = 0;
        CHECK_EQ(kindOf(send(*c, {.url = server.url(path), .maxBytes = 700, .sink = [&](jl::ByteView v) { got += v.size(); return true; }})->wait()), ErrorKind::TooLarge);
        CHECK(got <= 700);
    }
    CHECK_EQ(statusOf(send(*c, {.method = "HEAD", .url = server.url("/x"), .maxBytes = 10})->wait()), 200);
}

TEST(packedBodies) {                                               // 100000 times "a"
    const std::string packed = std::string("\x1F\x8B\x08\x00\x00\x00\x00\x00\x02\xFF\xED\xC1\x31\x01\x00\x00\x00\xC2\xA0\xAC\xEB\x5F\xC2\x1A\x1E\x40\x01", 27) + std::string(96, '\0') + std::string("\xAF\x06\x87\xFA\xE2\x1B\xA0\x86\x01\x00", 10);
    Server server([&](const Asked&, Socket& s) { s.write(reply(200, "Content-Encoding: gzip\r\n", packed)); });
    const auto c = newClient({});
    if (!unpacks) { CHECK_EQ(kindOf(send(*c, {.url = server.url("/")})->wait()), ErrorKind::Failed); return; }
    bool known = false;
    const auto r = send(*c, {.url = server.url("/"), .maxBytes = 100000, .progress = [&](std::uint64_t, std::optional<std::uint64_t> total) { known = known || total; }})->wait();
    CHECK(textOf(r) == std::string(100000, 'a'));
    CHECK(!known);
    CHECK_EQ(kindOf(send(*c, {.url = server.url("/"), .maxBytes = 99999})->wait()), ErrorKind::TooLarge);
}

TEST(sinkAndProgress) {
    const std::string body(3'000'000, 'b');
    Server server([&](const Asked&, Socket& s) { s.write(reply(200, "", body)); });
    const auto c = newClient({});
    std::atomic<int> inside = 0;
    std::atomic<bool> together = false;
    const auto alone = [&](const auto& f) { if (++inside != 1) together = true; f(); --inside; };
    std::uint64_t got = 0, told = 0;
    std::optional<std::uint64_t> total;
    const auto r = send(*c, {.url = server.url("/"),
        .progress = [&](std::uint64_t n, std::optional<std::uint64_t> t) { alone([&] { CHECK(n > told); told = n; total = t; }); },
        .sink = [&](jl::ByteView v) { alone([&] { got += v.size(); }); return true; }})->wait();
    CHECK(r && r.value().body.empty());
    CHECK_EQ(got, body.size());
    CHECK_EQ(told, body.size());
    CHECK_EQ(total.value_or(0), body.size());
    CHECK(!together);
    int calls = 0;
    CHECK_EQ(kindOf(send(*c, {.url = server.url("/"), .sink = [&](jl::ByteView) { ++calls; return false; }})->wait()), ErrorKind::Cancelled);
    CHECK_EQ(calls, 1);
}

TEST(aSlowSinkHoldsTheServerBack) {
    constexpr std::size_t kPiece = 1 << 20, kPieces = 128;
    std::atomic<std::size_t> written = 0;
    Server server([&](const Asked&, Socket& s) {
        s.write("HTTP/1.1 200 OK\r\nContent-Length: " + std::to_string(kPiece * kPieces) + "\r\n\r\n");
        const std::string piece(kPiece, 'x');
        for (std::size_t i = 0; i < kPieces && s.write(piece); ++i) ++written;
    });
    const auto c = newClient({});
    std::size_t got = 0, ahead = 0;
    const auto r = send(*c, {.url = server.url("/"), .idleTimeout = 3s, .sink = [&](jl::ByteView v) {   // on a busy machine even this server is silent for 300 ms
        if (got == 0) { std::this_thread::sleep_for(4s); ahead = written; }   // longer than the server may be silent
        got += v.size();
        return true;
    }})->wait();
    CHECK_EQ(statusOf(r), 200);
    CHECK_EQ(got, kPiece * kPieces);
    CHECK(ahead < kPieces / 2);
}

TEST(cancelling) {
    Server server([](const Asked& a, Socket& s) {
        if (a.path == "/silent") return;
        s.write("HTTP/1.1 200 OK\r\nContent-Length: 1000000\r\n\r\nabc");
    });
    const auto c = newClient({});
    for (const char* path : {"/silent", "/started"}) {
        const jl::CancelToken cancel;
        const auto w = send(*c, {.url = server.url(path)}, cancel);
        CHECK(server.waitFor(path[2] == 'i' ? 1 : 2));
        std::this_thread::sleep_for(50ms);
        CHECK(!w->has());
        std::thread([cancel] { cancel.cancel(); }).join();
        CHECK_EQ(kindOf(w->wait()), ErrorKind::Cancelled);
        cancel.cancel();
        std::this_thread::sleep_for(20ms);
        CHECK_EQ(w->calls.load(), 1);
    }
    const auto start = std::chrono::steady_clock::now();
    CHECK_EQ(kindOf(c->sendAndWait({.url = server.url("/silent")}, [&] { return std::chrono::steady_clock::now() - start > 100ms; })), ErrorKind::Cancelled);
}

TEST(timeouts) {
    Server server([](const Asked& a, Socket& s) {
        if (a.path == "/silent") return;
        if (a.path == "/stops") { s.write("HTTP/1.1 200 OK\r\nContent-Length: 1000\r\n\r\nabc"); return; }
        s.write(kChunked);
        for (int i = 0; i < (a.path == "/slow" ? 10 : 600); ++i) { if (!s.write(chunk("abc"))) return; std::this_thread::sleep_for(50ms); }
        s.write(chunk(""));
    });
    const auto c = newClient({});
    CHECK_EQ(kindOf(send(*c, {.url = server.url("/silent"), .idleTimeout = 200ms})->wait()), ErrorKind::Timeout);
    CHECK_EQ(kindOf(send(*c, {.url = server.url("/stops"), .idleTimeout = 200ms})->wait()), ErrorKind::Timeout);
    CHECK_EQ(kindOf(send(*c, {.url = server.url("/endless"), .totalTimeout = 400ms})->wait()), ErrorKind::Timeout);
    CHECK_EQ(textOf(send(*c, {.url = server.url("/slow"), .idleTimeout = 10s, .totalTimeout = 25s})->wait()), "abcabcabcabcabcabcabcabcabcabc");
    CHECK_EQ(textOf(send(*c, {.url = server.url("/slow"), .idleTimeout = jl::Millis::max(), .totalTimeout = jl::Millis::max()})->wait()).size(), 30u);
}

TEST(aBrokenConnectionIsNoResponse) {
    Server server([](const Asked& a, Socket& s) {
        if (a.path == "/short") s.write("HTTP/1.1 200 OK\r\nContent-Length: 1000\r\n\r\nabc");
        else if (a.path == "/chunk") s.write(kChunked + chunk("abc"));
        s.shut();
    });
    const auto c = newClient({});
    for (const char* path : {"/short", "/nothing"}) CHECK_EQ(kindOf(send(*c, {.url = server.url(path)})->wait()), ErrorKind::Unreachable);
    CHECK_EQ(kindOf(send(*c, {.url = server.url("/chunk")})->wait()), seesCutChunks ? ErrorKind::Unreachable : ErrorKind::None);
}

TEST(messagesKeepSecrets) {
    Server server([](const Asked& a, Socket& s) {
        if (a.path.starts_with("/round")) s.write(reply(302, "Location: /round?token=secret\r\n", ""));
        else if (a.path.starts_with("/large")) s.write(reply(200, "", "0123456789"));
        else if (a.path.starts_with("/broken")) s.shut();
    });
    const auto c = newClient({});
    const auto message = [&](HttpRequest r, const jl::CancelToken& cancel = {}) {
        const auto answer = send(*c, std::move(r), cancel)->wait();
        CHECK(!answer);
        return answer ? std::string() : answer.error().message;
    };
    const std::string query = "?api_key=secret";
    CHECK(message({.url = server.url("/round" + query)}).starts_with(server.url("/round") + ": "));
    CHECK(message({.url = server.url("/broken" + query)}).starts_with(server.url("/broken") + ": "));
    CHECK_EQ(message({.url = server.url("/large" + query), .maxBytes = 5}), server.url("/large"));
    CHECK_EQ(message({.url = server.url("/silent" + query), .totalTimeout = jl::Millis(200)}), server.url("/silent"));
    const jl::CancelToken cancel;
    cancel.cancel();
    CHECK(message({.url = server.url("/" + query)}, cancel).find("secret") == std::string::npos);
    CHECK(message({.url = "ftp://x/" + query}).find("secret") == std::string::npos);
}

TEST(destroyingTheClientEndsAll) {
    Server server([](const Asked&, Socket&) {});
    auto c = newClient({});
    std::vector<std::shared_ptr<Waiting>> all;
    for (int i = 0; i < 3; ++i) all.push_back(send(*c, {.url = server.url("/")}));
    server.waitFor(1);
    c = nullptr;
    for (const auto& w : all) { CHECK_EQ(kindOf(w->wait()), ErrorKind::Cancelled); CHECK_EQ(w->calls.load(), 1); }
}

TEST(cookiesAndCache) {
    Server server([](const Asked&, Socket& s) { s.write(reply(200, "Set-Cookie: k=v; Path=/\r\nCache-Control: max-age=1000\r\n", "x")); });
    for (const bool cookies : {false, true}) {
        const auto c = newClient({.cookies = cookies});
        const std::size_t before = server.asked().size();
        for (int i = 0; i < 2; ++i) CHECK_EQ(statusOf(send(*c, {.url = server.url("/")})->wait()), 200);
        const auto asked = server.asked();
        CHECK_EQ(asked.size(), before + 2);                        // the second one isn't from a cache
        CHECK_EQ(jl::header(asked.back().headers, "Cookie"), cookies ? "k=v" : "");
    }
}

TEST(manyAtOnce) {
    Server server([](const Asked& a, Socket& s) { std::this_thread::sleep_for(20ms); echo(a, s); });
    const auto c = newClient({.connectionsPerHost = 4});
    std::vector<std::shared_ptr<Waiting>> all;
    for (int i = 0; i < 40; ++i) all.push_back(send(*c, {.url = server.url("/" + std::to_string(i))}));
    for (int i = 0; i < 40; ++i) CHECK_EQ(textOf(all[static_cast<std::size_t>(i)]->wait()), "GET /" + std::to_string(i) + " ");
}
