#include "common/tests/Check.h"
#include "remote/ConnectionSession.h"

using namespace jl::remote;
using Action = ConnectionSession::Action;

namespace {

const std::string kToken = "AAECAwQFBgcICQoLDA0ODw";
const std::string kPhone = "192.168.1.20";

std::string request(const std::string& line, const std::string& token = kToken, const std::string& more = {}) {
    return line + " HTTP/1.1\r\nHost: 192.168.1.5:8890\r\n" + (token.empty() ? "" : "X-Fb2k-Remote: " + token + "\r\n") + more + "\r\n";
}

ConnectionSession::Step once(const std::string& bytes, const std::string& ip = kPhone, const std::string& token = kToken) {
    ConnectionSession session(ip);
    return session.received(bytes, false, token);
}

} // namespace

TEST(admission) {
    CHECK(admitConnection(kPhone, 0));
    CHECK(admitConnection("::ffff:192.168.1.20", 31));
    CHECK(!admitConnection(kPhone, 32));
    CHECK(!admitConnection("203.0.113.9", 0));
    CHECK(!admitConnection("2001:db8::1", 0));
    CHECK(!admitConnection("", 0));            // The address couldn't be read
    CHECK_EQ(kMaxConnections, 32);
    CHECK_EQ(kConnectionTimeoutSeconds, 15);
    CHECK_EQ(kMaxReceiveChunk, 65536);
}

TEST(aRequestInPieces) {
    const std::string whole = request("POST /api/volume?db=-20", kToken, "Content-Length: 5\r\n") + "hello";
    ConnectionSession session(kPhone);
    for (std::size_t i = 0; i + 1 < whole.size(); ++i) {
        CHECK(session.received(whole.substr(i, 1), false, kToken).action == Action::Receive);
    }
    const auto step = session.received(whole.substr(whole.size() - 1), false, kToken);
    CHECK(step.action == Action::RunRoute);
    CHECK(step.route == Route::Volume);
    CHECK_EQ(step.request.query, "db=-20");
    CHECK_EQ(step.request.body, "hello");
}

TEST(theEndOfTheClient) {
    ConnectionSession whole(kPhone);
    CHECK(whole.received(request("GET /api/state"), true, kToken).action == Action::RunRoute);

    ConnectionSession half(kPhone);
    CHECK(half.received("GET / HTTP/1.1\r\n", false, kToken).action == Action::Receive);
    CHECK(half.received("", true, kToken).action == Action::Close);

    ConnectionSession nothing(kPhone);
    CHECK(nothing.received("", true, kToken).action == Action::Close);
}

TEST(oneRequestOnly) {
    ConnectionSession session(kPhone);
    const std::string next = request("POST /api/next");
    CHECK(session.received(next + next, false, kToken).action == Action::RunRoute);
    CHECK(session.received(next, false, kToken).action == Action::Close);
    CHECK(session.received("", true, kToken).action == Action::Close);

    ConnectionSession refused(kPhone);
    CHECK(refused.received("nonsense\r\n\r\n", false, kToken).action == Action::Respond);
    CHECK(refused.received(next, false, kToken).action == Action::Close);
}

TEST(refusals) {
    const auto status = [](const ConnectionSession::Step& step) {
        CHECK(step.action == Action::Respond);
        CHECK_EQ(step.response.body, reasonPhrase(step.response.status));
        return step.response.status;
    };
    CHECK_EQ(status(once("nonsense\r\n\r\n")), 400);
    CHECK_EQ(status(once("GET / HTTP/1.1\r\nHost: " + std::string(9000, 'a'))), 431);
    CHECK_EQ(status(once(request("POST /api/next", kToken, "Content-Length: 16385\r\n"))), 413);
    CHECK_EQ(status(once(request("POST /api/next", kToken, "Transfer-Encoding: chunked\r\n"))), 501);
    CHECK_EQ(status(once(request("GET /api/state", ""))), 401);
    CHECK_EQ(status(once(request("GET /api/state"), kPhone, "another")), 401);
    CHECK_EQ(status(once(request("GET /api/state", ""), kPhone, "")), 401);
    CHECK_EQ(status(once(request("GET /api/state"), "203.0.113.9")), 403);
    CHECK_EQ(status(once("GET / HTTP/1.1\r\nHost: evil.example\r\n\r\n")), 403);
    CHECK_EQ(status(once(request("GET /api/play"))), 405);
    CHECK_EQ(status(once(request("GET /api/nothing"))), 404);
}

TEST(theTokenOfTheMoment) {
    ConnectionSession session(kPhone);
    const std::string whole = request("GET /api/state");
    CHECK(session.received(whole.substr(0, 20), false, kToken).action == Action::Receive);
    const auto step = session.received(whole.substr(20), false, "replacedMeanwhile");
    CHECK(step.action == Action::Respond);
    CHECK_EQ(step.response.status, 401);
}

TEST(page) {
    CHECK(once(request("GET /", "")).action == Action::SendPage);
    CHECK(once(request("GET /index.html", "")).action == Action::SendPage);

    const std::string bytes = serialize(pageResponse("<html>"));
    CHECK_EQ(bytes,
             "HTTP/1.1 200 OK\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: 6\r\nConnection: close\r\n"
             "X-Content-Type-Options: nosniff\r\nCache-Control: no-cache\r\n"
             "Content-Security-Policy: default-src 'self'; script-src 'unsafe-inline'; style-src 'unsafe-inline'; "
             "img-src 'self' data:; connect-src 'self'; frame-ancestors 'none'\r\n\r\n<html>");
    CHECK_EQ(pageResponse(std::nullopt).status, 500);
    CHECK_EQ(pageResponse(std::nullopt).body, "Internal Server Error");
}
