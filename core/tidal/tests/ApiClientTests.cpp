// The request pipeline: a cancel while queued, on the wire, in a wait and during a token refresh; quitting is never
// retried; paged fetches stop on a cancel. After every case all slots must be back (a leaked one stops the client
// after four), and every completion must have run once. Also the listings sync relies on: what counts as complete.

#include "ClientHarness.h"
#include "common/Text.h"
#include "common/tests/Check.h"
#include "tidal/ApiUrls.h"

using namespace jl;
using namespace jl::tidal;

namespace {

/// What a completion reported.
template <class T> struct Outcome {
    int calls = 0;
    std::optional<T> value;
    std::optional<Failure> failure;

    Done<T> done() {
        return [this](const T *result, const std::optional<Failure> &why) {
            ++calls;
            value = result ? std::optional<T>(*result) : std::nullopt;
            failure = why;
        };
    }
    bool failedWith(ErrorCode code) const { return calls == 1 && !value && failure && failure->code == code; }
    bool succeeded() const { return calls == 1 && value && !failure; }
};
using Answered = Outcome<ApiAnswer>;

ApiCall get(const std::string &path) { return {.url = "https://api.tidal.com" + path}; }

std::int64_t ok(const Answered &o) { return o.value ? o.value->json.find("ok")->numberAsInt().value_or(-1) : -1; }

FakeHttp::Answer always(int status, std::string body = "") {
    return [=](const HttpRequest &) -> Result<HttpResponse> { return FakeHttp::text(status, body); };
}

/// The nth answer to the nth request, the last one to all that follow.
FakeHttp::Answer inTurn(std::vector<HttpResponse> answers) {
    return [answers = std::move(answers), n = std::make_shared<std::size_t>(0)](const HttpRequest &) -> Result<HttpResponse> {
        return answers[std::min((*n)++, answers.size() - 1)];
    };
}

struct Pipeline : ClientHarness {
    std::size_t sent() const { return http->requests().size(); }
    std::size_t sentTo(const std::string &path) const {
        return static_cast<std::size_t>(std::ranges::count_if(http->requests(), [&](const HttpRequest &r) {
            return r.url.starts_with("https://api.tidal.com" + path + "?");
        }));
    }
    std::string url(std::size_t n) const { return n < sent() ? http->requests()[n].url : ""; }
    int slots() const { return gates->shared.inUse(); }
    int sourceSlots() const { return gates->source.inUse(); }
    bool slotsBack() const { return slots() == 0 && sourceSlots() == 0; }
};

std::string trackItems(int first, int count, const std::string &last = "") {
    std::vector<std::string> items;
    for (int i = 0; i < count; ++i) items.push_back("{\"id\":" + std::to_string(first + i) + ",\"title\":\"t\"}");
    if (!last.empty()) items.push_back(last);
    return "[" + text::join(items, ",") + "]";
}

HttpResponse items(const std::string &list, int total = -1) {
    return FakeHttp::text(200, "{\"items\":" + list + (total < 0 ? "" : ",\"totalNumberOfItems\":" + std::to_string(total)) + "}");
}

}

TEST(encodings) {
    CHECK_EQ(formEncode("a b&c=d+e?f/g\u00e9"), "a%20b%26c=d%2Be%3Ff%2Fg%C3%A9");
    CHECK_EQ(queryValueEncode("a b&c=d+e?f/g"), "a%20b%26c%3Dd%2Be%3Ff%2Fg");
    CHECK_EQ(formBody({{"a", "1"}, {"b", "2&3"}}), "a=1&b=2%263");
    CHECK_EQ(formBody({}), "");
    CHECK_EQ(withCountryCode("https://x/y", "U&S"), "https://x/y?countryCode=U%26S");
    CHECK_EQ(withCountryCode("https://x/y?q=a%2Bb", "US"), "https://x/y?q=a%2Bb&countryCode=US");
    CHECK_EQ(withCountryCode("https://x/y?q=1&countryCode=SE&r=2", "US"), "https://x/y?q=1&countryCode=SE&r=2");
    CHECK_EQ(withCountryCode("https://x/y?countryCode", "US"), "https://x/y?countryCode");
    CHECK_EQ(withCountryCode("https://x/y?mycountryCode=1", "US"), "https://x/y?mycountryCode=1&countryCode=US");
}

TEST(gate) {
    RequestGate gate(2);
    std::string order;
    for (const char c : {'a', 'b', 'c', 'd'}) gate.acquire([&order, c] { order += c; });
    CHECK_EQ(order, "ab");
    CHECK_EQ(gate.inUse(), 2);
    gate.release();
    CHECK_EQ(order, "abc");
    CHECK_EQ(gate.inUse(), 2);
    gate.release();
    gate.release();
    CHECK_EQ(order, "abcd");
    CHECK_EQ(gate.inUse(), 1);
    gate.release();
    CHECK_EQ(gate.inUse(), 0);
}

TEST(plainRequest) {
    Pipeline p;
    p.http->setAnswer(always(200, R"({"ok":1})"));
    Answered o;
    const auto handle = p.api.request(get("/v1/plain"), o.done());
    CHECK(handle != nullptr);
    CHECK_EQ(p.sent(), 0u);   // never on the caller's thread
    p.answerAll();
    CHECK(o.succeeded());
    CHECK_EQ(ok(o), 1);
    CHECK_EQ(p.url(0), "https://api.tidal.com/v1/plain?countryCode=US");
    CHECK_EQ(p.http->requests()[0].idleTimeout.count(), 30000);
    CHECK_EQ(p.http->requests()[0].totalTimeout.count(), 60000);
    CHECK(handle->state() == RequestState::Done);
    CHECK(p.slotsBack());
}

TEST(extraHeadersReplaceTheOwn) {
    Pipeline p;
    p.http->setAnswer(always(204));
    Answered o;
    ApiCall call = get("/v1/x");
    call.headers = {{"accept", "text/plain"}, {"If-None-Match", "tag"}};
    p.api.request(call, o.done());
    p.answerAll();
    const Headers headers = p.http->requests()[0].headers;
    CHECK_EQ(header(headers, "Accept"), "text/plain");
    CHECK_EQ(header(headers, "If-None-Match"), "tag");
    CHECK_EQ(headers.size(), 3u);
    CHECK(o.succeeded() && o.value->json.asObject()->empty());
}

TEST(cancelOnTheWire) {
    Pipeline p;
    p.http->setAnswer(always(200, R"({"ok":1})"));
    Answered o;
    const auto handle = p.api.request(get("/v1/hang"), o.done());
    p.settle();
    CHECK_EQ(p.sent(), 1u);
    CHECK(handle->state() == RequestState::Running);
    handle->cancel();
    CHECK_EQ(o.calls, 0);
    p.answerAll();
    CHECK(o.failedWith(ErrorCode::Cancelled));
    CHECK_EQ(o.failure->message, "Cancelled");
    CHECK_EQ(o.failure->transportCode, 0);
    p.pass(5000);
    CHECK_EQ(o.calls, 1);
    CHECK_EQ(p.sent(), 1u);
    CHECK(p.slotsBack());
}

// The answer is in, but the cancel came first.
TEST(cancelAfterTheAnswer) {
    Pipeline p;
    Answered o;
    std::shared_ptr<RequestHandle> handle;
    p.api.setRefreshHandler([&](bool, const std::function<void(bool)> &) { CHECK(false); });
    int status = 0;
    // Cancelled in the middle of the answer; the stand-in then reports the cancel, as the network does.
    p.http->setAnswer([&](const HttpRequest &) -> Result<HttpResponse> {
        handle->cancel();
        return FakeHttp::text(status, "{}");
    });
    for (const int s : {200, 401, 429, 503}) {
        status = s;
        o = {};
        handle = p.api.request(get("/v1/late"), o.done());
        p.answerAll();
        p.pass(5000);
        CHECK(o.failedWith(ErrorCode::Cancelled));
        CHECK(p.slotsBack());
    }
    CHECK_EQ(p.sent(), 4u);
}

// Four requests take every slot; the fifth and sixth wait. Cancelled while they wait, they are never sent, and they
// report it once a slot frees up, giving it straight back.
TEST(cancelWhileQueued) {
    Pipeline p;
    p.http->setAnswer(always(200, R"({"ok":1})"));
    std::vector<Answered> outcomes(6);
    std::vector<std::shared_ptr<RequestHandle>> handles;
    for (std::size_t i = 0; i < 6; ++i) handles.push_back(p.api.request(get("/v1/q" + std::to_string(i)), outcomes[i].done()));
    p.settle();
    CHECK_EQ(p.sent(), 4u);
    CHECK_EQ(p.slots(), 4);
    CHECK_EQ(p.sourceSlots(), 0);
    for (const std::size_t i : {4u, 5u}) {
        CHECK(handles[i]->state() == RequestState::Queued);
        handles[i]->cancel();
    }
    p.settle();
    CHECK(outcomes[4].calls == 0 && outcomes[5].calls == 0);
    p.http->deliver();
    p.settle();
    CHECK(outcomes[4].failedWith(ErrorCode::Cancelled) && outcomes[5].failedWith(ErrorCode::Cancelled));
    p.answerAll();
    for (std::size_t i = 0; i < 4; ++i) CHECK(outcomes[i].succeeded() && ok(outcomes[i]) == 1);
    for (const auto &o : outcomes) CHECK_EQ(o.calls, 1);
    CHECK_EQ(p.sentTo("/v1/q4") + p.sentTo("/v1/q5"), 0u);
    CHECK(p.slotsBack());
}

// A GET answered 503 is retried after 500 ms.
TEST(cancelInARetryWait) {
    Pipeline p;
    p.http->setAnswer(always(503, R"({"status":503})"));
    Answered o;
    const auto handle = p.api.request(get("/v1/flaky"), o.done());
    p.answerAll();
    CHECK_EQ(p.sent(), 1u);
    p.pass(499);
    CHECK_EQ(o.calls, 0);
    CHECK_EQ(p.slots(), 1);
    CHECK_EQ(p.sent(), 1u);
    handle->cancel();
    CHECK_EQ(o.calls, 0);   // never inside cancel()
    p.settle();
    CHECK(o.failedWith(ErrorCode::Cancelled));
    CHECK(p.slotsBack());   // before the retry was due
    p.pass(5000);
    CHECK_EQ(p.sent(), 1u);
    CHECK_EQ(o.calls, 1);
    CHECK(p.slotsBack());
}

TEST(retryLadder) {
    Pipeline p;
    p.http->setAnswer(always(503));
    Answered o;
    p.api.request(get("/v1/down"), o.done());
    p.answerAll();
    p.pass(499);
    CHECK_EQ(p.sent(), 1u);
    p.pass(1);
    CHECK_EQ(p.sent(), 2u);
    p.answerAll();
    p.pass(999);
    CHECK_EQ(p.sent(), 2u);
    p.pass(1);
    CHECK_EQ(p.sent(), 3u);
    CHECK_EQ(p.slots(), 1);
    p.answerAll();
    CHECK(o.failedWith(ErrorCode::ServerError));
    p.pass(10000);
    CHECK_EQ(p.sent(), 3u);
    CHECK(p.slotsBack());
}

// Far more queued requests than a process has worker threads, while the first four wait for their retry. The retries
// must still run and every request end.
TEST(retryBehindManyQueued) {
    Pipeline p;
    p.http->setAnswer([n = std::make_shared<int>(0)](const HttpRequest &) -> Result<HttpResponse> {
        if ((*n)++ < 4) return Error{ErrorKind::Unreachable, -1005, "The line is down."};
        return FakeHttp::text(200, R"({"ok":1})");
    });
    std::vector<Answered> outcomes(300);
    for (auto &o : outcomes) p.api.request(get("/v1/many"), o.done());
    p.answerAll();
    CHECK_EQ(p.sent(), 4u);  // the four keep their slots over the wait
    CHECK_EQ(p.slots(), 4);
    p.runUntil([&] { return std::ranges::all_of(outcomes, [](const Answered &o) { return o.calls > 0; }); });
    CHECK(std::ranges::all_of(outcomes, [](const Answered &o) { return o.succeeded() && ok(o) == 1; }));
    CHECK_EQ(p.sent(), 304u);
    CHECK(p.slotsBack());
}

// After a 429 every request waits, not only the one that met it.
TEST(rateLimitHoldsTheNextRequest) {
    Pipeline p;
    p.http->setAnswer(inTurn({FakeHttp::text(429, ""), FakeHttp::text(200, R"({"ok":1})")}));
    Answered first, second, cancelled;
    ApiCall post = get("/v1/post");
    post.method = "POST";
    p.api.request(post, first.done());
    p.answerAll();
    CHECK(first.failedWith(ErrorCode::RateLimited));
    CHECK_EQ(first.failure->message, "Rate limited, retry after 1 seconds");
    CHECK_EQ(p.sent(), 1u);   // a POST is never sent twice

    p.api.request(get("/v1/next"), second.done());
    const auto handle = p.api.request(get("/v1/gone"), cancelled.done());
    p.settle();
    p.pass(500);
    CHECK_EQ(p.sent(), 1u);
    handle->cancel();
    p.settle();
    CHECK(cancelled.failedWith(ErrorCode::Cancelled));
    CHECK_EQ(p.slots(), 1);
    p.pass(500);
    CHECK_EQ(p.sent(), 2u);
    p.answerAll();
    CHECK(second.succeeded());
    CHECK_EQ(p.sentTo("/v1/gone"), 0u);
    CHECK(p.slotsBack());
}

// Only a request that succeeded starts the backoff at one second again.
TEST(successEndsTheBackoff) {
    Pipeline p;
    p.http->setAnswer(inTurn({FakeHttp::text(429, ""), FakeHttp::text(429, ""), FakeHttp::text(200, "{}"), FakeHttp::text(429, "")}));
    ApiCall post = get("/v1/post");
    post.method = "POST";
    const auto answered = [&] {
        Answered o;
        p.api.request(post, o.done());
        p.answerAll();
        p.pass(5000);   // longer than any wait so far
        p.answerAll();
        CHECK_EQ(o.calls, 1);
        return o.failure ? o.failure->message : std::string("ok");
    };
    CHECK_EQ(answered(), "Rate limited, retry after 1 seconds");
    CHECK_EQ(answered(), "Rate limited, retry after 2 seconds");
    CHECK_EQ(answered(), "ok");
    CHECK_EQ(answered(), "Rate limited, retry after 1 seconds");
    CHECK_EQ(p.sent(), 4u);
    CHECK(p.slotsBack());
}

// A sign-in or a token refresh that succeeded does so too.
TEST(newTokensEndTheBackoff) {
    using Request = std::function<void(ApiClient &, Done<Session>)>;
    const Request requests[] = {
        [](ApiClient &api, Done<Session> done) { api.pollForToken("device", std::move(done)); },
        [](ApiClient &api, Done<Session> done) { api.refreshToken(std::move(done)); },
        [](ApiClient &api, Done<Session> done) {
            api.exchangeCode("code", PkceState("invented-verifier", "0123456789abcdef", WallTime()), std::move(done));
        },
    };
    for (const Request &request : requests) {
        Pipeline p;
        p.http->setAnswer(inTurn({FakeHttp::text(429, ""),
                                  FakeHttp::text(200, R"({"access_token":"a","refresh_token":"r","expires_in":3600,"user":{"userId":1,"countryCode":"US"}})"),
                                  FakeHttp::text(429, "")}));
        ApiCall post = get("/v1/post");
        post.method = "POST";
        Answered before, after;
        p.api.request(post, before.done());
        p.answerAll();
        p.pass(5000);
        Outcome<Session> tokens;
        request(p.api, tokens.done());
        p.answerAll();
        CHECK(tokens.succeeded());
        p.api.request(post, after.done());
        p.answerAll();
        CHECK(after.failedWith(ErrorCode::RateLimited));
        CHECK_EQ(after.failure->message, "Rate limited, retry after 1 seconds");
    }
}

// The poll of the device sign-in: a 400 whose "error" is no text is a failure like any other.
TEST(pollWithAnUnreadableError) {
    for (const char *body : {R"({"error":5})", R"({"error":null})", R"({"error":{"code":"expired_token"}})", "[]", ""}) {
        Pipeline p;
        p.http->setAnswer(always(400, body));
        Outcome<Session> o;
        p.api.pollForToken("device", o.done());
        p.answerAll();
        CHECK(o.failedWith(ErrorCode::ServerError));
        CHECK_EQ(o.failure->message, "HTTP 400");
    }
}

// Cancelled while the forced refresh after a 401 runs: not replayed, although the refresh then succeeds.
TEST(cancelDuringARefresh) {
    Pipeline p;
    p.http->setAnswer(always(401, R"({"status":401})"));
    std::function<void(bool)> refreshed;
    bool forced = false;
    p.api.setRefreshHandler([&](bool force, std::function<void(bool)> done) {
        forced = force;
        refreshed = std::move(done);
    });
    Answered o;
    const auto handle = p.api.request(get("/v1/auth"), o.done());
    p.answerAll();
    CHECK(refreshed != nullptr);
    CHECK(forced);
    CHECK_EQ(p.slots(), 1);
    handle->cancel();
    refreshed(true);
    p.answerAll();
    CHECK(o.failedWith(ErrorCode::Cancelled));
    CHECK_EQ(p.sent(), 1u);
    CHECK(p.slotsBack());
}

TEST(refreshReplaysOnce) {
    Pipeline p;
    p.http->setAnswer(inTurn({FakeHttp::text(401, ""), FakeHttp::text(200, R"({"ok":2})")}));
    int refreshes = 0;
    p.api.setRefreshHandler([&](bool, const std::function<void(bool)> &done) {
        ++refreshes;
        p.api.setSession(testSession("newer", "1", "SE", p.inSeconds(3600)));
        done(true);
    });
    Answered o;
    p.api.request(get("/v1/auth"), o.done());
    p.answerAll();
    CHECK(o.succeeded());
    CHECK_EQ(ok(o), 2);
    CHECK_EQ(p.sent(), 2u);
    CHECK_EQ(refreshes, 1);
    CHECK_EQ(header(p.http->requests()[1].headers, "Authorization"), "Bearer newer");
    CHECK_EQ(p.url(1), "https://api.tidal.com/v1/auth?countryCode=SE");
    CHECK(p.slotsBack());

    // Refused again: no second refresh.
    p.http->setAnswer(always(401));
    Answered again;
    p.api.request(get("/v1/auth"), again.done());
    p.answerAll();
    CHECK_EQ(refreshes, 2);
    CHECK_EQ(p.sent(), 4u);
    CHECK(again.failure && again.calls == 1);
    CHECK(p.slotsBack());
}

// What quitting cancels wasn't cancelled by its request. That is final: a network failure, never retried.
TEST(quitting) {
    Pipeline p;
    p.http->setAnswer(always(200, "{}"));
    Answered o;
    const auto handle = p.api.request(get("/v1/quit"), o.done());
    p.settle();
    p.api.close();
    p.answerAll();
    CHECK(o.failedWith(ErrorCode::NetworkFailure));
    CHECK_EQ(o.failure->transportCode, 0);
    CHECK(!handle->isCancelled());
    p.pass(5000);
    CHECK_EQ(p.sent(), 1u);
    CHECK_EQ(o.calls, 1);
    CHECK(p.slotsBack());

    // Nothing is sent afterwards, by whichever client.
    Answered late, lateSource;
    Outcome<DeviceCode> signIn;
    p.api.request(get("/v1/late"), late.done());
    p.api.sourceClient().request(get("/v1/late"), lateSource.done());
    p.api.requestDeviceCode(signIn.done());
    p.pass(5000);
    CHECK(late.failedWith(ErrorCode::NetworkFailure) && lateSource.failedWith(ErrorCode::NetworkFailure));
    CHECK(signIn.failedWith(ErrorCode::NetworkFailure));
    CHECK_EQ(p.sent(), 1u);
    CHECK(p.slotsBack());
}

TEST(transportFailureCarriesItsCode) {
    for (const auto &[kind, code] : {std::pair(ErrorKind::Timeout, -1001), std::pair(ErrorKind::Unreachable, -1009)}) {
        Pipeline p;
        p.http->setAnswer([kind = kind, code = code](const HttpRequest &) -> Result<HttpResponse> { return Error{kind, code, "no luck"}; });
        Answered o;
        p.api.request(get("/v1/search?query=secret"), o.done());
        p.runUntil([&] { return o.calls > 0; });
        CHECK_EQ(p.sent(), 3u);
        CHECK(o.failedWith(ErrorCode::NetworkFailure));
        CHECK_EQ(o.failure->message, "no luck");
        CHECK_EQ(o.failure->transportCode, code);
        CHECK_EQ(o.failure->timedOut, kind == ErrorKind::Timeout);
        CHECK(p.slotsBack());
    }
}

// Page 1 full, page 2 on its way: a cancel ends page 2 and starts no page 3.
TEST(pagedFetchCancel) {
    Pipeline p;
    p.http->setAnswer(always(200, "{\"items\":" + trackItems(1000, 100) + "}"));
    Outcome<ListOf<Track>> o;
    const auto operation = p.api.allAlbumTracks("77", false, o.done());
    p.settle();
    p.http->deliver();
    p.settle();
    CHECK_EQ(p.sent(), 2u);
    operation->cancel();
    p.answerAll();
    CHECK(o.failedWith(ErrorCode::Cancelled));
    p.pass(5000);
    CHECK_EQ(p.sent(), 2u);
    CHECK_EQ(o.calls, 1);
    CHECK(p.slotsBack());

    // Uncancelled: 100 + 3 tracks over two pages.
    p.http->setAnswer(inTurn({items(trackItems(1000, 100)), items(trackItems(1, 3))}));
    Outcome<ListOf<Track>> full;
    p.api.allAlbumTracks("77", false, full.done());
    p.answerAll();
    CHECK(full.succeeded() && full.value->size() == 103);
    CHECK_EQ(p.sent(), 4u);
    CHECK(p.url(3).find("offset=100") != std::string::npos);
    CHECK(p.slotsBack());
}

TEST(searchUrls) {
    Pipeline p;
    p.http->setAnswer(always(200, R"({"tracks":{"items":[{"id":5}],"totalNumberOfItems":9}})"));
    Outcome<ListOf<Track>> o;
    p.api.searchTracks("a b&c", 50, 0, o.done());
    p.answerAll();
    CHECK(o.succeeded() && o.value->size() == 1);
    CHECK_EQ(p.url(0), "https://api.tidal.com/v1/search?query=a%20b%26c&types=TRACKS&limit=50&offset=0&countryCode=US");

    Outcome<SearchResults> all;
    p.api.search("q", kAllSearchKinds, 10, 20, all.done());
    p.answerAll();
    CHECK_EQ(p.url(1), "https://api.tidal.com/v1/search?query=q&types=TRACKS,ALBUMS,ARTISTS,PLAYLISTS&limit=10&offset=20&countryCode=US");
    CHECK(all.succeeded() && all.value->present == SearchTracks);

    Outcome<ListOf<Track>> none;
    CHECK(p.api.searchTracks("", 50, 0, none.done()) == nullptr);
    CHECK(none.succeeded() && none.value->empty());
    CHECK(p.slotsBack());
}

// The shared four held by requests on the wire: two source requests still go out and two more wait for the source
// gate's two slots. A cancel, queued or running, gives a source slot back once, and the shared four are never touched.
TEST(sourceGate) {
    Pipeline p;
    p.http->setAnswer(always(200, R"({"ok":1})"));
    const ApiClient source = p.api.sourceClient().sourceClient();
    std::vector<Answered> shared(4), outcomes(4), again(3);
    std::vector<std::shared_ptr<RequestHandle>> handles;
    for (std::size_t i = 0; i < 4; ++i) p.api.request(get("/v1/shared" + std::to_string(i)), shared[i].done());
    for (std::size_t i = 0; i < 4; ++i) handles.push_back(source.request(get("/v1/source" + std::to_string(i)), outcomes[i].done()));
    p.settle();
    CHECK_EQ(p.sentTo("/v1/source0") + p.sentTo("/v1/source1"), 2u);
    CHECK_EQ(p.sent(), 6u);
    CHECK_EQ(p.sourceSlots(), 2);
    CHECK_EQ(p.slots(), 4);
    CHECK(handles[2]->state() == RequestState::Queued && handles[3]->state() == RequestState::Queued);

    // One waiting and one running cancelled. The running one's slot goes to the third, which gives it straight back.
    handles[2]->cancel();
    handles[0]->cancel();
    p.http->deliver(4);
    p.settle();
    CHECK(outcomes[0].failedWith(ErrorCode::Cancelled) && outcomes[2].failedWith(ErrorCode::Cancelled));
    CHECK_EQ(p.sentTo("/v1/source3"), 1u);
    CHECK_EQ(p.sourceSlots(), 2);
    CHECK_EQ(p.slots(), 4);

    handles[1]->cancel();
    handles[3]->cancel();
    p.http->deliver(4);
    p.http->deliver(4);
    p.settle();
    for (const auto &o : outcomes) CHECK(o.failedWith(ErrorCode::Cancelled));
    CHECK_EQ(p.sentTo("/v1/source2"), 0u);
    CHECK_EQ(p.sourceSlots(), 0);
    CHECK_EQ(p.slots(), 4);

    // A slot given back twice would let three through now.
    const std::size_t before = p.sent();
    for (std::size_t i = 0; i < 3; ++i) source.request(get("/v1/again" + std::to_string(i)), again[i].done());
    p.settle();
    CHECK_EQ(p.sent() - before, 2u);
    p.answerAll();
    for (const auto &o : again) CHECK(o.succeeded() && ok(o) == 1);
    for (const auto &o : shared) CHECK(o.succeeded());
    CHECK(p.slotsBack());
}

// A source client is its owner's in all but the gate.
TEST(sourceClientShares) {
    Pipeline p;
    p.http->setAnswer(inTurn({FakeHttp::text(401, ""), FakeHttp::text(200, R"({"ok":3})")}));
    const ApiClient source = p.api.sourceClient();
    int refreshes = 0;
    p.api.setRefreshHandler([&](bool, const std::function<void(bool)> &done) { ++refreshes; done(true); });
    Answered o;
    source.request(get("/v1/auth"), o.done());
    p.answerAll();
    CHECK(o.succeeded() && ok(o) == 3);
    CHECK_EQ(refreshes, 1);
    CHECK_EQ(p.sent(), 2u);
    CHECK_EQ(p.url(0), "https://api.tidal.com/v1/auth?countryCode=US");
    CHECK(p.slotsBack());

    // A new session on the owner is the source client's at once.
    p.api.setSession(testSession("test-access-2", "1", "SE", p.inSeconds(3600)));
    Answered after;
    source.request(get("/v1/after"), after.done());
    p.answerAll();
    CHECK_EQ(p.url(2), "https://api.tidal.com/v1/after?countryCode=SE");

    // Page 2 on its way holds a source slot and no shared one. The owner's close() ends it.
    p.http->setAnswer(always(200, "{\"items\":" + trackItems(1000, 100) + "}"));
    Outcome<ListOf<Track>> paged;
    source.allAlbumTracks("77", false, paged.done());
    p.settle();
    p.http->deliver();
    p.settle();
    CHECK_EQ(p.sent(), 5u);
    CHECK_EQ(p.sourceSlots(), 1);
    CHECK_EQ(p.slots(), 0);
    p.api.close();
    p.answerAll();
    CHECK(paged.failedWith(ErrorCode::NetworkFailure));
    CHECK(p.slotsBack());
}

// MARK: Complete listings

namespace {

template <class Model> using Fetch = std::function<void(const ApiClient &api, Done<ListOf<Model>> done)>;

template <class Model> struct Fetched {
    Outcome<ListOf<Model>> outcome;
    std::vector<std::string> urls;
    std::size_t count() const { return outcome.succeeded() ? outcome.value->size() : SIZE_MAX; }
};

template <class Model> Fetched<Model> fetched(const Fetch<Model> &fetch, FakeHttp::Answer answer) {
    Pipeline p;
    Fetched<Model> f;
    p.http->setAnswer(std::move(answer));
    fetch(p.api, f.outcome.done());
    p.answerAll();
    CHECK_EQ(f.outcome.calls, 1);
    CHECK(p.slotsBack());
    for (const auto &r : p.http->requests()) f.urls.push_back(r.url);
    return f;
}

}

TEST(completeTrackFetches) {
    const std::pair<Fetch<Track>, int> fetches[] = {
        {[](const ApiClient &api, Done<ListOf<Track>> done) { api.allPlaylistTracks("p", true, std::move(done)); }, 200},
        {[](const ApiClient &api, Done<ListOf<Track>> done) { api.allFavoriteTracks(std::move(done)); }, 200},
        {[](const ApiClient &api, Done<ListOf<Track>> done) { api.allAlbumTracks("77", true, std::move(done)); }, 100},
    };
    for (const auto &[fetch, limit] : fetches) {
        // Answers that say nothing about the tracks.
        for (const auto &silent : {FakeHttp::text(204, ""), FakeHttp::text(200, ""), FakeHttp::text(200, "{}"), items("[]", 9)}) {
            CHECK(fetched<Track>(fetch, inTurn({silent})).outcome.failedWith(ErrorCode::InvalidResponse));
        }
        CHECK_EQ(fetched<Track>(fetch, inTurn({items("[]")})).count(), 0u);

        // The second page says nothing: not the end of the list.
        CHECK(fetched<Track>(fetch, inTurn({items(trackItems(1, limit)), FakeHttp::text(204, "")})).outcome.failedWith(ErrorCode::InvalidResponse));

        // A video in a full page: left out, the next page still follows.
        const auto video = fetched<Track>(fetch, inTurn({items(trackItems(1, limit - 1, R"({"item":{"id":5000},"type":"video"})")), items(trackItems(1000, 3))}));
        CHECK_EQ(video.count(), static_cast<std::size_t>(limit + 2));
        CHECK(video.urls.back().find("offset=" + std::to_string(limit)) != std::string::npos);

        // A short page below the stated total is not the end.
        const auto shortPage = fetched<Track>(fetch, inTurn({items(trackItems(1, 3), 5), items(trackItems(4, 2), 5)}));
        CHECK_EQ(shortPage.count(), 5u);
        CHECK_EQ(shortPage.urls.size(), 2u);
        CHECK(shortPage.urls.back().find("offset=3") != std::string::npos);
        CHECK(fetched<Track>(fetch, inTurn({items(trackItems(1, 3), 5), items("[]", 5)})).outcome.failedWith(ErrorCode::InvalidResponse));
        CHECK_EQ(fetched<Track>(fetch, inTurn({items(trackItems(1, 1, R"({"item":{"id":2},"type":"video"})"), 2)})).count(), 1u);

        // An entry that can't be read fails the fetch.
        CHECK(fetched<Track>(fetch, inTurn({items(trackItems(1, 2, R"({"title":"no id"})"))})).outcome.failedWith(ErrorCode::InvalidResponse));
    }

    // Outside sync such an entry is left out, and doesn't end the paging.
    const Fetch<Track> lenient = [](const ApiClient &api, Done<ListOf<Track>> done) { api.allPlaylistTracks("p", false, std::move(done)); };
    CHECK_EQ(fetched<Track>(lenient, inTurn({items(trackItems(1, 199, R"({"title":"no id"})")), items(trackItems(1000, 1))})).count(), 200u);
}

TEST(paginationCeiling) {
    const Fetch<Track> favorites = [](const ApiClient &api, Done<ListOf<Track>> done) { api.allFavoriteTracks(std::move(done)); };
    const auto endless = fetched<Track>(favorites, inTurn({items(trackItems(1, 200))}));
    CHECK(endless.outcome.failedWith(ErrorCode::Internal));
    CHECK_EQ(endless.outcome.failure->message, "favorite tracks exceeds 10000 items");
    CHECK_EQ(endless.urls.size(), 50u);
}

TEST(completePlaylistListing) {
    const Fetch<Playlist> fetch = [](const ApiClient &api, Done<ListOf<Playlist>> done) { api.userPlaylists(std::move(done)); };
    const std::string a = R"({"uuid":"a","title":"A"})", b = R"({"uuid":"b","title":"B"})";
    const HttpResponse good = items("[" + a + "," + b + "]", 2), end = items("[]", 2);
    const HttpResponse repeated = items("[" + a + "," + a + "]", 2), tooFew = items("[" + a + "]", 2);

    CHECK_EQ(fetched<Playlist>(fetch, inTurn({items("[" + a + "," + b + "]")})).count(), 2u);
    // What the first reading answers, page by page.
    const std::vector<HttpResponse> bad[] = {{repeated}, {tooFew, end}, {items("[]")}};
    for (const auto &pages : bad) {
        auto once = pages, twice = pages;
        once.push_back(good);
        twice.insert(twice.end(), pages.begin(), pages.end());
        const auto second = fetched<Playlist>(fetch, inTurn(once));
        CHECK_EQ(second.count(), 2u);
        CHECK_EQ(second.urls.size(), pages.size() + 1);
        const auto refused = fetched<Playlist>(fetch, inTurn(twice));
        CHECK(refused.outcome.failedWith(ErrorCode::InvalidResponse));
        CHECK_EQ(refused.urls.size(), 2 * pages.size());
    }
    CHECK_EQ(fetched<Playlist>(fetch, inTurn({tooFew, items("[" + b + "]", 2)})).count(), 2u);
    CHECK_EQ(fetched<Playlist>(fetch, inTurn({items("[]", 0)})).count(), 0u);
}

TEST(createPlaylistAnswer) {
    for (const auto &[answer, isGood] : {std::pair(FakeHttp::text(201, R"({"uuid":"new","title":"New"})"), true),
                                         std::pair(FakeHttp::text(204, ""), false),
                                         std::pair(FakeHttp::text(201, R"({"title":"New"})"), false)}) {
        Pipeline p;
        p.http->setAnswer(inTurn({answer}));
        Outcome<Playlist> o;
        p.api.createPlaylist("New", "", o.done());
        p.answerAll();
        if (isGood) CHECK(o.succeeded() && o.value->uuid == "new");
        else CHECK(o.failedWith(ErrorCode::InvalidResponse));
        CHECK_EQ(p.sent(), 1u);
        CHECK(p.slotsBack());
    }
}
