#include "cloud_streamer/RangeFetch.h"
#include "common/tests/Check.h"
#include "common/tests/Fakes.h"

using namespace jl;
using namespace jl::cloud_streamer;

static RangeResponse answered(Result<HttpResponse> answer, HttpRequest* sent = nullptr) {
    const auto http = std::make_shared<FakeHttp>([answer](const HttpRequest&) { return answer; });
    RangeResponse out;
    int told = 0;
    rangeFetchOver(http)("https://cdn.example/a?x=1%2F2", 100, 5, [&](const RangeResponse& r) { out = r; ++told; });
    CHECK_EQ(told, 0);
    http->deliverAll();
    CHECK_EQ(told, 1);
    CHECK_EQ(http->requests().size(), 1);
    if (sent) *sent = http->requests().at(0);
    return out;
}
static HttpResponse part(int status, const std::string& range) {
    HttpResponse response = FakeHttp::text(status, "sound");
    if (!range.empty()) response.headers = {{"content-range", range}};
    return response;
}

TEST(range) {
    HttpRequest sent;
    const RangeResponse r = answered(part(206, "bytes 100-104/2000"), &sent);
    CHECK_EQ(r.status, 206);
    CHECK_EQ(r.totalSize, 2000);
    CHECK(r.message.empty());
    CHECK(r.data && std::string(r.data->begin(), r.data->end()) == "sound");
    CHECK_EQ(sent.method, "GET");
    CHECK_EQ(sent.url, "https://cdn.example/a?x=1%2F2");
    CHECK(sent.headers == Headers{{"Range", "bytes=100-104"}, {"Accept-Encoding", "identity"}});
    CHECK(sent.idleTimeout == Millis(15000) && sent.totalTimeout == Millis(30000));
    CHECK(!rangeHttpOptions().cookies && !rangeHttpOptions().diskCache);
}

TEST(otherAnswers) {
    RangeResponse r = answered(part(200, ""));
    CHECK(r.status == 200 && r.totalSize == 0 && r.message.empty() && r.data->size() == 5);
    r = answered(part(403, ""));
    CHECK(r.status == 403 && r.message.empty());
    const auto failed = [](ErrorKind kind, const std::string& message) {
        const RangeResponse response = answered(Error{kind, 0, message});
        CHECK_EQ(response.status, 0);
        CHECK(!response.data);
        return response.message;
    };
    CHECK_EQ(failed(ErrorKind::Unreachable, "https://cdn.example/a: Could not connect to the server."), "Could not connect to the server.");
    CHECK_EQ(failed(ErrorKind::Timeout, "https://cdn.example/a"), "The request timed out.");
    CHECK_EQ(failed(ErrorKind::Failed, "https://cdn.example/a"), "the request failed");
}

TEST(noRequest) {
    const auto http = std::make_shared<FakeHttp>();
    for (const auto& [link, length] : {std::pair<std::string, uint64_t>{"\xff", 5}, {"", 5}, {"http://127.0.0.1:1/a", 0}}) {
        bool told = false;
        rangeFetchOver(http)(link, 0, length, [&](const RangeResponse& r) {
            told = true;
            CHECK_EQ(r.status, 0);
            CHECK_EQ(r.message, "the stream's address is not valid");
        });
        CHECK(told);                                               // inside the call
    }
    CHECK(http->requests().empty());
}
