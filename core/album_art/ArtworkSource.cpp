#include "album_art/Retry.h"
#include "common/Numbers.h"
#include "common/Text.h"
#include "common/Url.h"

#include <algorithm>
#include <iterator>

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
    cancel();
    done_ = std::move(done);
    until_ = clock_->awake() + budget;
    limit(budget);
    begin(track);
}

void HttpSource::tracks(const std::string& albumId, TracksDone done) {
    cancel();
    tracksDone_ = std::move(done);
    if (left() <= Millis(0)) {
        endTracks({}, SourceError{ArtworkError::Timeout, "Out of time"});
        return;
    }
    limit(left());
    beginTracks(albumId);
}

void HttpSource::limit(Millis budget) {
    budget_ = executor_->after(budget, [weak = weak_from_this()] {
        const auto self = weak.lock();
        if (!self) return;
        const SourceError late{ArtworkError::Timeout, "Out of time", self->waitingFor_};
        if (self->tracksDone_) self->endTracks({}, late);
        else self->end(late);
    });
}

void HttpSource::cancel() {
    stop();
    done_ = nullptr;
    tracksDone_ = nullptr;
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

void HttpSource::endTracks(std::optional<TrackList> tracks, std::optional<SourceError> error) {
    const TracksDone done = std::exchange(tracksDone_, nullptr);
    stop();
    done(std::move(tracks), std::move(error));
}

Millis HttpSource::left() const { return std::chrono::floor<Millis>(until_ - clock_->awake()); }

void HttpSource::ask(HttpRequest request, std::function<void(const SourceReply&)> answer) {
    request.idleTimeout = kSourceTimeout;
    send(std::make_shared<Request>(Request{std::move(request), std::move(answer), {}}));
}

void HttpSource::send(std::shared_ptr<Request> request) {
    http_->send(request->http, running_, [weak = weak_from_this(), executor = executor_, token = running_, request](Result<HttpResponse> response) {
        // The source may go only on the main thread, so it isn't held here.
        executor->postMain([weak, token, request, reply = sourceReply(std::move(response))]() mutable {
            const auto self = weak.lock();
            if (!self || token.cancelled()) return;
            if (!reply.error && reply.status == 200) reply.error = self->refusalIn(reply);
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
    ask(std::move(request), [this, track](const SourceReply& reply) {
        std::optional<SourceError> error = failureOf(reply, service_.name);
        if (!error) found_ = service_.artwork(reply.text());
        const auto isIt = [mine = factsOf(track)](const RemoteArtwork& a) { return matchAlbum(mine, a.claim).level != MatchLevel::Wrong; };
        if (error || !service_.widerUrl || std::ranges::any_of(found_, isIt)) return end(std::move(error));
        HttpRequest wider;
        wider.url = service_.widerUrl(track);
        ask(std::move(wider), [this](const SourceReply& second) {
            std::optional<SourceError> failed = failureOf(second, service_.name);
            if (!failed) {
                for (RemoteArtwork& a : service_.artwork(second.text())) if (!isRepeated(found_, a)) found_.push_back(std::move(a));
            }
            end(std::move(failed));
        });
    });
}

void AlbumSearchSource::beginTracks(const std::string& albumId) { askPage(service_.tracksUrl(albumId), {}, 1); }

void AlbumSearchSource::askPage(std::string url, TrackList before, std::size_t page) {
    HttpRequest request;
    request.url = url;
    ask(std::move(request), [this, url, before = std::move(before), page](const SourceReply& reply) {
        if (auto error = failureOf(reply, service_.name)) {
            endTracks({}, std::move(error));
            return;
        }
        TrackPage got = service_.tracks(reply.text());
        if (!got.tracks || got.tracks->empty()) {
            endTracks({});
            return;
        }
        TrackList all = before;
        all.insert(all.end(), std::make_move_iterator(got.tracks->begin()), std::make_move_iterator(got.tracks->end()));
        const std::string host = url.substr(0, url.find('/', 8) + 1);   // the link goes to the same server, or nowhere
        if (!got.next.empty() && page < kMostPages && got.next.starts_with(host)) askPage(std::move(got.next), std::move(all), page + 1);
        else if (!got.next.empty() || all.size() < got.total) endTracks({});
        else endTracks(std::move(all));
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

static std::int64_t wholeIn(const Json& object, std::string_view key) {
    const Json* value = object.find(key);
    return value ? value->asInt().value_or(0) : 0;
}

int countIn(const Json& object, std::string_view key) {
    const std::int64_t n = wholeIn(object, key);
    return n > 0 && n <= 100000 ? static_cast<int>(n) : 0;
}

std::string idIn(const Json& object, std::string_view key) {
    const std::int64_t n = wholeIn(object, key);
    return n > 0 ? std::to_string(n) : std::string();
}

int yearIn(const Json& object, std::string_view key) {
    const auto year = num::parseUInt(textIn(object, key).value_or("").substr(0, 4));
    return year && *year >= 1000 ? static_cast<int>(*year) : 0;
}

bool isRepeated(const std::vector<RemoteArtwork>& earlier, const RemoteArtwork& artwork) {
    return std::ranges::any_of(earlier, [&](const RemoteArtwork& e) { return e.fullUrl == artwork.fullUrl && e.claim == artwork.claim; });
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
