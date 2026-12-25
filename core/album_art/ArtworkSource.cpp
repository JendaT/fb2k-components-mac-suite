#include "album_art/Retry.h"
#include "common/Numbers.h"
#include "common/Text.h"
#include "common/Url.h"

#include <algorithm>

JL_COMPONENT_BEGIN(album_art)

SourceError missingNames() { return {ArtworkError::InvalidMetadata, "Missing artist or album"}; }

SourceReply sourceReply(Result<HttpResponse> response) {
    if (response) {
        HttpResponse& r = response.value();
        SourceReply reply{.error = std::nullopt, .status = r.status, .body = std::move(r.body)};
        if (const auto seconds = num::parseUInt(header(r.headers, "Retry-After"))) reply.retryAfter = std::chrono::seconds(std::min<std::uint64_t>(*seconds, 86400));
        return reply;
    }
    const Error& e = response.error();
    if (e.kind == ErrorKind::Timeout) return {.error = SourceError{ArtworkError::Timeout, "Request timed out"}, .body = {}};
    if (e.kind == ErrorKind::Unreachable) return {.error = SourceError{ArtworkError::NetworkUnavailable, "Network unavailable"}, .body = {}};
    // The message goes to the log, where the address doesn't belong: it has the names of what the user listens to.
    return {.error = SourceError{ArtworkError::ApiError, std::string(failureReason(e))}, .body = {}};
}

std::optional<SourceError> failureOf(const SourceReply& reply, std::string_view service) {
    if (reply.error) return reply.error;
    if (reply.status == 200) return std::nullopt;
    if (reply.busy()) return SourceError{ArtworkError::RateLimited, "Rate limited by " + std::string(service)};
    return SourceError{ArtworkError::ApiError, std::string(service) + " error: " + std::to_string(reply.status)};
}

struct HttpSource::Request {
    HttpRequest http;
    std::function<void(const SourceReply&)> answer;
    Retry retry;
};

void HttpSource::search(const TrackInfo& track, Millis budget, Done done) {
    stop();
    done_ = std::move(done);
    until_ = clock_->awake() + budget;
    budget_ = executor_->after(budget, [weak = weak_from_this()] {
        if (const auto self = weak.lock()) self->end(SourceError{ArtworkError::Timeout, "Out of time", self->waitingFor_});
    });
    begin(track);
}

void HttpSource::cancel() {
    stop();
    done_ = nullptr;
}

void HttpSource::stop() {
    budget_.reset();
    repeat_.reset();
    running_.cancel();
    running_ = CancelToken();
    waitingFor_.clear();
    found_.clear();
}

void HttpSource::end(std::optional<SourceError> error) {
    const Done done = std::exchange(done_, nullptr);
    std::vector<RemoteArtwork> found = std::exchange(found_, {});
    stop();
    done(std::move(found), std::move(error));
}

Millis HttpSource::left() const { return std::chrono::floor<Millis>(until_ - clock_->awake()); }

void HttpSource::ask(HttpRequest request, std::function<void(const SourceReply&)> answer) {
    request.idleTimeout = kSourceTimeout;
    send(std::make_shared<Request>(Request{std::move(request), std::move(answer), {}}));
}

void HttpSource::send(std::shared_ptr<Request> request) {
    http_->send(request->http, running_, [weak = weak_from_this(), executor = executor_, token = running_, request](Result<HttpResponse> response) {
        // The source may go only on the main thread, so it isn't held here.
        executor->postMain([weak, token, request, reply = sourceReply(std::move(response))] {
            const auto self = weak.lock();
            if (!self || token.cancelled()) return;
            const std::optional<Millis> wait = request->retry.next(reply, self->left());
            if (!wait) {
                request->answer(reply);
                return;
            }
            self->repeat_ = self->executor_->after(*wait, [weak, request] { if (const auto again = weak.lock()) again->send(request); });
        });
    });
}

void AlbumSearchSource::begin(const TrackInfo& track) {
    if (!track.searchable()) {
        end(missingNames());
        return;
    }
    HttpRequest request;
    request.url = service_.url(track);
    ask(std::move(request), [this](const SourceReply& reply) {
        std::optional<SourceError> error = failureOf(reply, service_.name);
        if (!error) found_ = service_.artwork(reply.text());
        end(std::move(error));
    });
}

Json jsonObject(std::string_view reply) {
    auto json = parseJson(reply);
    return json && json.value().asObject() ? std::move(json.value()) : Json();
}

const Json::Array& arrayIn(const Json& object, std::string_view key) {
    static const Json::Array none;
    const Json* value = object.find(key);
    const Json::Array* array = value ? value->asArray() : nullptr;
    return array ? *array : none;
}

std::optional<std::string> textOf(const Json& value) {
    const std::string* s = value.asString();
    if (!s) return std::nullopt;
    return s->starts_with("\xEF\xBB\xBF") ? s->substr(3) : *s;
}

std::optional<std::string> textIn(const Json& object, std::string_view key) {
    const Json* value = object.find(key);
    std::optional<std::string> s = value ? textOf(*value) : std::nullopt;
    return s && !s->empty() ? s : std::nullopt;
}

std::string replacedText(std::string_view s, std::string_view from, std::string_view to) {
    std::string out;
    std::size_t start = 0;
    while (const auto match = text::find(s, from, 0, start)) {
        out.append(s, start, match->at - start);
        out += to;
        start = match->at + match->length;
    }
    return out.append(s, start);
}

std::vector<std::string> largerLink(std::string_view given, std::string_view larger) {
    std::optional<std::string> link = larger == given ? std::nullopt : url::cleanLikeNSURL(larger);
    return link ? std::vector{std::move(*link)} : std::vector<std::string>{};
}

JL_COMPONENT_END
