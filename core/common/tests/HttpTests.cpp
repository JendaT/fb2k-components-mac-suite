#include "common/Http.h"
#include "common/tests/Check.h"
using namespace jl;
using Step = RedirectChain::Step;

namespace {
HttpRequest withSecrets(std::string url) {
    return {.url = std::move(url), .headers = {{"authorization", "Bearer x"}, {"COOKIE", "a=b"}, {"Proxy-Authorization", "y"}, {"X-Own", "1"}, {"Content-Type", "text/x"}}};
}
bool secretsAfter(const char* first, std::initializer_list<const char*> hops) {
    const HttpRequest r = withSecrets(first);
    RedirectChain chain(r, r.url);
    for (const char* hop : hops) CHECK_EQ(chain.next(hop, false), Step::Follow);
    const bool a = !header(chain.headers(), "Authorization").empty(), c = !header(chain.headers(), "Cookie").empty(), p = !header(chain.headers(), "proxy-authorization").empty();
    CHECK(a == c && c == p);
    CHECK_EQ(header(chain.headers(), "x-own"), "1");
    return a;
}
}

TEST(headersAreFoundInAnyCase) {
    const Headers h{{"Content-Type", "a"}, {"content-type", "b"}, {"X", ""}};
    CHECK_EQ(header(h, "CONTENT-TYPE"), "a");
    CHECK_EQ(header(h, "X"), "");
    CHECK_EQ(header(h, "Content"), "");
}

TEST(secretsStayWithTheirServer) {
    CHECK(secretsAfter("https://api.example.com/a", {"https://api.example.com/b"}));
    CHECK(secretsAfter("https://api.example.com/a", {"https://API.example.com:443/b"}));
    CHECK(secretsAfter("http://example.com/a", {"https://example.com/a"}));
    CHECK(!secretsAfter("https://api.example.com/a", {"https://example.com/"}));
    CHECK(!secretsAfter("https://api.example.com/a", {"https://api.example.com.evil.net/"}));
    CHECK(!secretsAfter("https://api.example.com/a", {"https://api.example.com@evil.net/"}));
    CHECK(!secretsAfter("https://api.example.com/a", {"http://api.example.com/a"}));       // readable on the way
    CHECK(!secretsAfter("https://api.example.com/a", {"https://api.example.com:8443/a"}));
    CHECK(!secretsAfter("http://example.com:8080/a", {"https://example.com/a"}));
    CHECK(!secretsAfter("https://a.com/", {"https://b.com/", "https://a.com/"}));           // b.com chose this address
}

TEST(redirectSteps) {
    const HttpRequest plain = withSecrets("http://a.com/");
    RedirectChain body(plain, plain.url);
    CHECK_EQ(body.next("http://a.com/b", true), Step::Follow);
    CHECK_EQ(header(body.headers(), "Content-Type"), "");
    CHECK_EQ(header(body.headers(), "Authorization"), "Bearer x");
    for (const char* bad : {"ftp://a.com/", "file:///etc/passwd", "a", "http:///x", ""}) { RedirectChain c(plain, plain.url); CHECK_EQ(c.next(bad, false), Step::Refused); }

    RedirectChain ring(plain, plain.url);
    for (int i = 0; i < 20; ++i) CHECK_EQ(ring.next("http://a.com/", false), Step::Follow);
    CHECK_EQ(ring.next("http://a.com/", false), Step::TooMany);

    HttpRequest own = plain;
    std::vector<std::string> asked;
    own.onRedirect = [&](Redirect& r) {
        asked.push_back(r.url);
        CHECK_EQ(header(r.headers, "Authorization"), "");
        r.headers.emplace_back("Extra", r.url.ends_with("bad") ? "a\r\nHost: b" : "2");
        if (r.url.ends_with("stop")) r.follow = false;
    };
    RedirectChain c(own, own.url);
    CHECK_EQ(c.next("http://b.com/1", false), Step::Follow);
    CHECK_EQ(header(c.headers(), "extra"), "2");
    CHECK_EQ(c.next("http://b.com/bad", false), Step::Refused);
    CHECK_EQ(c.next("http://b.com/stop", false), Step::Refused);
    CHECK_EQ(asked.size(), 3u);
}

TEST(aNameGivenTwiceIsOneLine) {
    const HttpRequest r{.url = "http://a.com/", .headers = {{"X-A", "1"}, {"Cookie", "a=1"}, {"x-a", "2"}, {"cookie", "b=2"}, {"X-B", ""}, {"X-B", "3"}},
        .onRedirect = [](Redirect& next) { next.headers.emplace_back("X-A", "4"); }};
    RedirectChain chain(r, r.url);
    CHECK((chain.headers() == Headers{{"X-A", "1, 2"}, {"Cookie", "a=1; b=2"}, {"X-B", "3"}}));
    CHECK_EQ(chain.next("http://a.com/b", false), Step::Follow);
    CHECK((chain.headers() == Headers{{"X-A", "1, 2, 4"}, {"Cookie", "a=1; b=2"}, {"X-B", "3"}}));
}

TEST(methodsAfterARedirect) {
    CHECK_EQ(redirectedMethod(302, "POST").value_or(""), "GET");
    CHECK_EQ(redirectedMethod(301, "PUT").value_or(""), "PUT");
    CHECK_EQ(redirectedMethod(303, "DELETE").value_or(""), "GET");
    CHECK_EQ(redirectedMethod(307, "POST").value_or(""), "POST");
    CHECK_EQ(redirectedMethod(308, "POST").value_or(""), "POST");
    for (const int other : {200, 300, 304, 305, 404}) CHECK(!redirectedMethod(other, "GET"));
}

TEST(requestsThatArentSent) {
    const auto ok = [](HttpRequest r) { return static_cast<bool>(checkRequest(r)); };
    CHECK(ok({.url = "https://a.com/x?y=z"}));
    CHECK(ok({.url = "HTTP://[::1]:8080/"}));
    for (const char* bad : {"", "a.com/x", "ftp://a.com/", "file:///a", "http://", "javascript:alert(1)"}) CHECK(!ok({.url = bad}));
    CHECK(!ok({.method = "GET /x HTTP/1.1\r\nA:", .url = "http://a.com/"}));
    CHECK(!ok({.method = "", .url = "http://a.com/"}));
    CHECK(!ok({.url = "http://a.com/", .headers = {{"A", "b\r\nC: d"}}}));
    CHECK(!ok({.url = "http://a.com/", .headers = {{"A", "b\nC: d"}}}));
    CHECK(!ok({.url = "http://a.com/", .headers = {{"A: b\r\nC", "d"}}}));
    CHECK(!ok({.url = "http://a.com/", .headers = {{"", "d"}}}));
    CHECK(!ok({.url = "http://a.com/", .headers = {{"A", "\xFF"}}}));
    CHECK(ok({.url = "http://a.com/", .headers = {{"A", ""}, {"B", "\xC3\xA9"}}}));
    CHECK_EQ(checkRequest({.url = "http://a.com/a b"}).value(), "http://a.com/a%20b");
}

TEST(addressesForMessages) {
    CHECK_EQ(shownAddress("https://api.x.org:81/2.0/a%20b?api_key=secret&q=1#f"), "https://api.x.org:81/2.0/a%20b");
    CHECK_EQ(shownAddress("https://me:secret@x.org/a@b?c"), "https://x.org/a@b");
    CHECK_EQ(shownAddress("https://me:se/cret@x.org?c"), "https://me:se/cret@x.org");   // the host ends at the first slash
    CHECK_EQ(shownAddress("https://x.org?token=1"), "https://x.org");
    CHECK_EQ(shownAddress("http://[::1]:80/x#t"), "http://[::1]:80/x");
    CHECK_EQ(shownAddress("no address?secret"), "no address");
    CHECK_EQ(shownAddress(""), "");
}

TEST(reasonsWithoutAddresses) {
    const auto reason = [](const char* message) { return std::string(failureReason({ErrorKind::Failed, 0, message})); };
    CHECK_EQ(reason("https://x.org:81/a: The network connection was lost."), "The network connection was lost.");
    CHECK_EQ(reason("https://x.org/a: too long: 5"), "too long: 5");
    CHECK_EQ(reason("https://x.org/a"), "");
    CHECK_EQ(reason("not an http address"), "not an http address");
    CHECK_EQ(reason("no page at https://x.org: gone"), "no page at https://x.org: gone");
    CHECK_EQ(reason(""), "");
}
