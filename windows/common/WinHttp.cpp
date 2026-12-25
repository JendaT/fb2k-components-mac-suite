#include "Services.h"
#include "WinSupport.h"
#include "common/Numbers.h"
#include "common/Text.h"
#include "common/Url.h"
#include <winhttp.h>
#include <algorithm>
JL_BEGIN
namespace {
using win::Handle;
constexpr DWORD kChunk = 65536;

struct Closer { void operator()(HINTERNET h) const { WinHttpCloseHandle(h); } };
using Internet = std::unique_ptr<void, Closer>;

std::uint64_t awakeNow() { ULONGLONG t = 0; QueryUnbiasedInterruptTime(&t); return t; }   // 100 ns; stands still in sleep

Error errorOf(DWORD code, const std::string& address) {
    ErrorKind kind = ErrorKind::Failed;
    switch (code) {
        case ERROR_WINHTTP_TIMEOUT: kind = ErrorKind::Timeout; break;
        case ERROR_WINHTTP_OPERATION_CANCELLED: kind = ErrorKind::Cancelled; break;
        case ERROR_WINHTTP_INVALID_URL: case ERROR_WINHTTP_UNRECOGNIZED_SCHEME: kind = ErrorKind::Malformed; break;
        case ERROR_WINHTTP_NAME_NOT_RESOLVED: case ERROR_WINHTTP_CANNOT_CONNECT: case ERROR_WINHTTP_CONNECTION_ERROR:
        case ERROR_WINHTTP_INVALID_SERVER_RESPONSE: kind = ErrorKind::Unreachable; break;   // the last one also if the connection closed without a word
        default: break;
    }
    return {kind, static_cast<int>(code), address + ": WinHTTP error " + std::to_string(code)};
}

// One request handle. WinHTTP writes into the buffer and calls back until it has said HANDLE_CLOSING, so this lives until then.
struct Call {
    Handle event{CreateEventW(nullptr, FALSE, FALSE, nullptr)};
    std::atomic<DWORD> error = 0, bytes = 0;
    std::vector<std::uint8_t> buffer = std::vector<std::uint8_t>(kChunk);
};
void CALLBACK called(HINTERNET, DWORD_PTR context, DWORD status, void* information, DWORD length) noexcept {
    const auto held = reinterpret_cast<std::shared_ptr<Call>*>(context);
    if (!held) return;
    Call& c = **held;
    switch (status) {
        case WINHTTP_CALLBACK_STATUS_HANDLE_CLOSING: delete held; return;
        case WINHTTP_CALLBACK_STATUS_REQUEST_ERROR: c.error = static_cast<const WINHTTP_ASYNC_RESULT*>(information)->dwError; break;
        case WINHTTP_CALLBACK_STATUS_READ_COMPLETE: c.bytes = length; break;
        case WINHTTP_CALLBACK_STATUS_DATA_AVAILABLE: case WINHTTP_CALLBACK_STATUS_WRITE_COMPLETE: c.bytes = *static_cast<const DWORD*>(information); break;
        case WINHTTP_CALLBACK_STATUS_SENDREQUEST_COMPLETE: case WINHTTP_CALLBACK_STATUS_HEADERS_AVAILABLE: break;
        default: return;
    }
    SetEvent(c.event.get());
}

bool setNumber(HINTERNET h, DWORD option, DWORD value) { return WinHttpSetOption(h, option, &value, sizeof value) != 0; }

struct Session {
    Internet handle;
    bool cookies = false;
    CancelToken closing;
};

class Exchange {
public:
    Exchange(std::shared_ptr<Session> session, HttpRequest request, std::function<bool()> stopped)
        : session_(std::move(session)), request_(std::move(request)), stopped_(std::move(stopped)) {}

    Result<HttpResponse> run() {
        auto url = checkRequest(request_);
        if (!url) return url.error();
        address_ = shownAddress(url.value());
        if (!session_->handle) return Error{ErrorKind::Failed, 0, "WinHTTP isn't there"};
        RedirectChain chain(request_, url.value());
        std::string at = url.value(), method = request_.method;
        for (bool withBody = true;;) {
            const auto status = ask(at, method, chain.headers(), withBody);
            if (!status) return status.error();
            const auto nextMethod = redirectedMethod(status.value(), method);
            const std::string_view location = header(response_.headers, "Location");
            if (nextMethod && !location.empty()) {
                const auto resolved = url::resolve(at, location);
                const auto next = resolved ? url::cleanLikeNSURL(*resolved) : std::nullopt;
                const bool dropsBody = *nextMethod != method;
                const auto step = next ? chain.next(*next, dropsBody) : RedirectChain::Step::Refused;
                if (step == RedirectChain::Step::TooMany) return Error{ErrorKind::Failed, status.value(), address_ + ": too many redirects"};
                active();
                if (step == RedirectChain::Step::Follow) {
                    withBody = withBody && !dropsBody;
                    method = *nextMethod;
                    at = *next;
                    continue;
                }
            }
            response_.status = status.value();
            response_.finalUrl = at;
            if (const auto e = readBody(method)) return *e;
            return std::move(response_);
        }
    }

private:
    void active() { activeAt_ = awakeNow(); }
    std::optional<Error> ending() const {
        if (session_->closing.cancelled() || (stopped_ && stopped_())) return Error{ErrorKind::Cancelled, 0, address_};
        const std::uint64_t now = awakeNow();
        const auto passed = [&](std::uint64_t since, Millis limit) { return limit.count() > 0 && (now - since) / 10'000 >= static_cast<std::uint64_t>(limit.count()); };
        if (passed(startedAt_, request_.totalTimeout) || passed(activeAt_, request_.idleTimeout)) return Error{ErrorKind::Timeout, 0, address_};
        return std::nullopt;
    }
    // For what has just been started.
    std::optional<Error> wait(BOOL started) {
        if (!started) return errorOf(GetLastError(), address_);
        while (true) {
            // What has come counts before the clock: this thread may have stood still while it came.
            const bool came = WaitForSingleObject(call_->event.get(), static_cast<DWORD>(kHttpPoll.count())) == WAIT_OBJECT_0;
            if (came && !call_->error) active();
            if (const auto e = ending()) return e;
            if (!came) continue;
            if (const DWORD code = call_->error) return errorOf(code, address_);
            return std::nullopt;
        }
    }

    Result<int> ask(const std::string& at, const std::string& method, const Headers& headers, bool withBody) {
        const auto parts = url::split(at);
        const auto host = parts ? win::wide(parts->host) : std::nullopt;
        if (!host) return Error{ErrorKind::Malformed, 0, shownAddress(at)};
        const bool secure = text::equalsAsciiCase(parts->scheme, "https");
        std::string target = parts->path.empty() ? "/" : parts->path;
        if (parts->hasQuery) target += '?' + parts->query;
        const HINTERNET session = session_->handle.get();
        requestHandle_.reset();
        connection_.reset(WinHttpConnect(session, host->c_str(), static_cast<INTERNET_PORT>(parts->port.value_or(secure ? 443 : 80)), 0));
        if (!connection_) return errorOf(GetLastError(), address_);
        requestHandle_.reset(WinHttpOpenRequest(connection_.get(), win::wide(method)->c_str(), win::wide(target).value_or(L"/").c_str(), nullptr, WINHTTP_NO_REFERER, WINHTTP_DEFAULT_ACCEPT_TYPES,
            WINHTTP_FLAG_ESCAPE_DISABLE | WINHTTP_FLAG_ESCAPE_DISABLE_QUERY | (secure ? WINHTTP_FLAG_SECURE : 0)));
        const HINTERNET r = requestHandle_.get();
        if (!r) return errorOf(GetLastError(), address_);

        call_ = std::make_shared<Call>();
        auto held = std::make_unique<std::shared_ptr<Call>>(call_);
        DWORD_PTR context = reinterpret_cast<DWORD_PTR>(held.get());
        if (!WinHttpSetOption(r, WINHTTP_OPTION_CONTEXT_VALUE, &context, sizeof context)) return errorOf(GetLastError(), address_);
        (void)held.release();                                      // the callback deletes it

        // Redirects are ours: WinHTTP would hand all headers on. So are passwords: it would offer those of the user.
        setNumber(r, WINHTTP_OPTION_DISABLE_FEATURE, WINHTTP_DISABLE_REDIRECTS | WINHTTP_DISABLE_AUTHENTICATION | (session_->cookies ? 0 : WINHTTP_DISABLE_COOKIES));
        unpacks_ = setNumber(r, WINHTTP_OPTION_DECOMPRESSION, WINHTTP_DECOMPRESSION_FLAG_ALL);   // since Windows 8.1. Without it none is asked for
        if (secure) WinHttpSetOption(r, WINHTTP_OPTION_CLIENT_CERT_CONTEXT, WINHTTP_NO_CLIENT_CERT_CONTEXT, 0);
        Headers all = headers;
        if (header(all, "Accept").empty()) all.emplace_back("Accept", "*/*");
        for (const auto& [name, value] : all) {
            const std::wstring line = win::wide(name).value_or(L"") + L": " + win::wide(value).value_or(L"");
            if (!WinHttpAddRequestHeaders(r, line.c_str(), static_cast<DWORD>(line.size()), WINHTTP_ADDREQ_FLAG_ADD | WINHTTP_ADDREQ_FLAG_REPLACE)) return errorOf(GetLastError(), address_);
        }

        ByteView body = withBody ? ByteView(request_.body) : ByteView();
        if (body.size() > UINT32_MAX) return Error{ErrorKind::TooLarge, 0, address_};
        if (const auto e = wait(WinHttpSendRequest(r, WINHTTP_NO_ADDITIONAL_HEADERS, 0, WINHTTP_NO_REQUEST_DATA, 0, static_cast<DWORD>(body.size()), context))) return *e;
        while (!body.empty()) {
            // From a buffer that outlives us, should we stop waiting.
            const std::size_t n = std::min<std::size_t>(body.size(), kChunk);
            std::copy_n(body.begin(), n, call_->buffer.begin());
            if (const auto e = wait(WinHttpWriteData(r, call_->buffer.data(), static_cast<DWORD>(n), nullptr))) return *e;
            body = body.subspan(std::min<std::size_t>(call_->bytes, n));
        }
        if (const auto e = wait(WinHttpReceiveResponse(r, nullptr))) return *e;

        DWORD status = 0, size = sizeof status;
        if (!WinHttpQueryHeaders(r, WINHTTP_QUERY_STATUS_CODE | WINHTTP_QUERY_FLAG_NUMBER, WINHTTP_HEADER_NAME_BY_INDEX, &status, &size, WINHTTP_NO_HEADER_INDEX)) return errorOf(GetLastError(), address_);
        size = 0;
        WinHttpQueryHeaders(r, WINHTTP_QUERY_RAW_HEADERS_CRLF, WINHTTP_HEADER_NAME_BY_INDEX, nullptr, &size, WINHTTP_NO_HEADER_INDEX);
        std::wstring raw(size / sizeof(wchar_t), L'\0');
        if (!raw.empty() && !WinHttpQueryHeaders(r, WINHTTP_QUERY_RAW_HEADERS_CRLF, WINHTTP_HEADER_NAME_BY_INDEX, raw.data(), &size, WINHTTP_NO_HEADER_INDEX)) return errorOf(GetLastError(), address_);
        response_.headers.clear();
        const std::string text = win::narrow(raw);
        for (const std::string_view line : text::split(text, "\r\n")) {
            const std::size_t colon = line.find(':');
            if (colon == std::string_view::npos || colon == 0) continue;   // the status line, the end
            response_.headers.emplace_back(line.substr(0, colon), text::trim(line.substr(colon + 1), text::TrimSet::Ascii));
        }
        return static_cast<int>(status);
    }

    std::optional<Error> readBody(const std::string& method) {
        std::optional<std::uint64_t> total;
        const std::string_view packed = header(response_.headers, "Content-Encoding");
        const bool hasBody = method != "HEAD" && response_.status != 204 && response_.status != 304;
        if (hasBody && (packed.empty() || text::equalsAsciiCase(packed, "identity")) && header(response_.headers, "Transfer-Encoding").empty())
            total = num::parseUInt(header(response_.headers, "Content-Length"));
        if (hasBody && !unpacks_ && (text::equalsAsciiCase(packed, "gzip") || text::equalsAsciiCase(packed, "deflate"))) return Error{ErrorKind::Failed, 0, address_ + ": a packed body"};
        const Error tooLarge{ErrorKind::TooLarge, 0, address_};
        if (total && *total > request_.maxBytes) return tooLarge;
        if (total && !request_.sink) response_.body.reserve(static_cast<std::size_t>(std::min<std::uint64_t>(*total, 64 << 20)));   // the server's word alone doesn't get more
        std::uint64_t received = 0;
        while (hasBody) {
            // Reading alone may wait until the buffer is full, and what comes slowly would look like silence.
            if (const auto e = wait(WinHttpQueryDataAvailable(requestHandle_.get(), nullptr))) return e;
            if (call_->bytes == 0) break;
            if (const auto e = wait(WinHttpReadData(requestHandle_.get(), call_->buffer.data(), std::min<DWORD>(call_->bytes, kChunk), nullptr))) return e;
            const ByteView piece(call_->buffer.data(), std::min<std::size_t>(call_->bytes, kChunk));
            if (piece.empty()) break;
            if (piece.size() > request_.maxBytes - received) return tooLarge;
            received += piece.size();
            if (!request_.sink) response_.body.insert(response_.body.end(), piece.begin(), piece.end());
            else if (!request_.sink(piece)) return Error{ErrorKind::Cancelled, 0, address_};
            if (request_.progress) request_.progress(received, total);
            active();
        }
        if (total && received < *total) return Error{ErrorKind::Unreachable, 0, address_ + ": the connection broke"};
        return std::nullopt;
    }

    const std::shared_ptr<Session> session_;
    const HttpRequest request_;
    const std::function<bool()> stopped_;
    std::string address_;                                          // for messages
    const std::uint64_t startedAt_ = awakeNow();
    std::uint64_t activeAt_ = startedAt_;
    HttpResponse response_;
    std::shared_ptr<Call> call_;
    bool unpacks_ = false;
    Internet connection_, requestHandle_;                          // the request goes first
};

struct Work { std::shared_ptr<Session> session; HttpRequest request; CancelToken cancel; HttpDone done; };
void CALLBACK runWork(PTP_CALLBACK_INSTANCE, void* context) noexcept {
    const std::unique_ptr<Work> w(static_cast<Work*>(context));
    auto result = Exchange(w->session, std::move(w->request), [c = w->cancel] { return c.cancelled(); }).run();
    if (w->cancel.cancelled() || w->session->closing.cancelled()) result = Error{ErrorKind::Cancelled, 0, "cancelled"};
    std::exchange(w->done, nullptr)(std::move(result));
}

class WinHttp final : public HttpClient {
public:
    explicit WinHttp(const HttpClientOptions& options) : session_(std::make_shared<Session>()) {
        const std::wstring agent = win::wide(options.userAgent.empty() ? "foobar2000" : options.userAgent).value_or(L"foobar2000");
        // The user's proxy settings; before Windows 8.1 the machine's.
        session_->handle.reset(WinHttpOpen(agent.c_str(), WINHTTP_ACCESS_TYPE_AUTOMATIC_PROXY, WINHTTP_NO_PROXY_NAME, WINHTTP_NO_PROXY_BYPASS, WINHTTP_FLAG_ASYNC));
        if (!session_->handle) session_->handle.reset(WinHttpOpen(agent.c_str(), WINHTTP_ACCESS_TYPE_DEFAULT_PROXY, WINHTTP_NO_PROXY_NAME, WINHTTP_NO_PROXY_BYPASS, WINHTTP_FLAG_ASYNC));
        const HINTERNET h = session_->handle.get();
        if (!h) return;
        session_->cookies = options.cookies;
        WinHttpSetStatusCallback(h, called, WINHTTP_CALLBACK_FLAG_ALL_COMPLETIONS | WINHTTP_CALLBACK_FLAG_HANDLES, 0);
        WinHttpSetTimeouts(h, 0, 0, 0, 0);                         // ours are kept in Exchange
        setNumber(h, WINHTTP_OPTION_RECEIVE_RESPONSE_TIMEOUT, 0xFFFFFFFF);
        setNumber(h, WINHTTP_OPTION_MAX_CONNS_PER_SERVER, options.connectionsPerHost > 0 ? static_cast<DWORD>(options.connectionsPerHost) : 6);   // 6 is NSURLSession's
    }
    ~WinHttp() override { session_->closing.cancel(); }

    void send(HttpRequest request, CancelToken cancel, HttpDone done) override {
        TP_CALLBACK_ENVIRON environment;
        InitializeThreadpoolEnvironment(&environment);
        SetThreadpoolCallbackRunsLong(&environment);               // each request keeps a thread waiting
        Work* work = new Work{session_, std::move(request), std::move(cancel), std::move(done)};
        while (!TrySubmitThreadpoolCallback(runWork, work, &environment)) Sleep(1);   // out of memory. done has to come
        DestroyThreadpoolEnvironment(&environment);
    }
    Result<HttpResponse> sendAndWait(HttpRequest request, const std::function<bool()>& aborted) override { return Exchange(session_, std::move(request), aborted).run(); }

private:
    const std::shared_ptr<Session> session_;
};
}
std::shared_ptr<HttpClient> makeHttpClient(const HttpClientOptions& options) { return std::make_shared<WinHttp>(options); }
JL_END
