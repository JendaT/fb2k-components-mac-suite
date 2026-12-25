#include "album_art/ArtworkSource.h"
#include "common/Text.h"
#include "common/Url.h"

JL_COMPONENT_BEGIN(album_art)

SourceError missingNames() { return {ArtworkError::InvalidMetadata, "Missing artist or album"}; }

SourceReply sourceReply(Result<HttpResponse> response) {
    if (response) return {.error = std::nullopt, .status = response.value().status, .body = std::move(response.value().body)};
    const Error& e = response.error();
    if (e.kind == ErrorKind::Timeout) return {.error = SourceError{ArtworkError::Timeout, "Request timed out"}, .body = {}};
    if (e.kind == ErrorKind::Unreachable) return {.error = SourceError{ArtworkError::NetworkUnavailable, "Network unavailable"}, .body = {}};
    // Another panel's cancel; the client gives no reason with it.
    if (e.kind == ErrorKind::Cancelled) return {.error = SourceError{ArtworkError::ApiError, "cancelled"}, .body = {}};
    // The message goes to the log, where the address doesn't belong: it has the names of what the user listens to.
    return {.error = SourceError{ArtworkError::ApiError, std::string(failureReason(e))}, .body = {}};
}

void HttpSource::cancel() {
    cancelled_ = true;
    request_.cancel();
}

void HttpSource::send(HttpRequest request, CancelToken& slot, std::function<void(const SourceReply&)> answer) {
    slot = CancelToken();
    request.idleTimeout = kSourceTimeout;
    http_->send(std::move(request), slot, [weak = weak_from_this(), answer = std::move(answer)](Result<HttpResponse> response) {
        const auto self = weak.lock();
        if (!self || self->cancelled_) return;
        self->executor_->postMain([self, answer, reply = sourceReply(std::move(response))] { answer(reply); });
    });
}

void HttpSource::finish(const SourceReply& reply, std::string_view service, Parser artwork, const Done& done) {
    if (reply.error) done({}, reply.error);
    else if (reply.status != 200) done({}, SourceError{ArtworkError::ApiError, std::string(service) + " error: " + std::to_string(reply.status)});
    else done(artwork(reply.text()), std::nullopt);
}

void AlbumSearchSource::search(const TrackInfo& track, Done done) {
    renew();
    if (!track.searchable()) {
        done({}, missingNames());
        return;
    }
    HttpRequest request;
    request.url = service_.url(track);
    send(std::move(request), [service = service_, done = std::move(done)](const SourceReply& reply) { finish(reply, service.name, service.artwork, done); });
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
