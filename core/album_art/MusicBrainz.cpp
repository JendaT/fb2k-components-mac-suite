#include "album_art/MusicBrainz.h"
#include "common/Codec.h"
#include "common/Url.h"

#include <algorithm>

JL_COMPONENT_BEGIN(album_art)

namespace {
constexpr std::chrono::seconds kLongestWait{30};
constexpr std::int64_t kMinScore = 80;                             // of 100

std::string escapedLucene(std::string_view s) {
    std::string out;
    for (const char c : s) {
        if (std::string_view("+-&|!(){}[]^\"~*?:\\/").find(c) != std::string_view::npos) out += '\\';
        out += c;
    }
    return out;
}
}  // namespace

bool isReleaseId(std::string_view id) { return id.size() == 36 && Uuid::parse(id); }

std::string musicBrainzUrl(const TrackInfo& track) {
    return "https://musicbrainz.org/ws/2/release/?" +
           url::composeQuery({{"query", "release:\"" + escapedLucene(track.album) + "\" AND artist:\"" + escapedLucene(track.albumArtist) + "\""},
                              {"fmt", "json"}, {"limit", "5"}});
}

std::optional<std::string> musicBrainzReleaseId(std::string_view reply) {
    const Json json = jsonObject(reply);
    for (const Json& release : arrayIn(json, "releases")) {
        const Json* score = release.find("score");
        if (score && score->numberAsInt().value_or(kMinScore) < kMinScore) continue;
        if (auto id = textIn(release, "id")) return id;
    }
    return std::nullopt;
}

std::string musicBrainzUserAgent(const std::optional<std::string>& program, const std::optional<std::string>& version) {
    return program.value_or("foobar2000-albumart") + "/" + version.value_or("1.0") + " (https://github.com/foo-plugins/foobar2000-components)";
}

MusicBrainz::MusicBrainz(std::shared_ptr<HttpClient> http, std::shared_ptr<Executor> executor, std::shared_ptr<Clock> clock, std::string userAgent)
    : http_(std::move(http)), executor_(std::move(executor)), clock_(std::move(clock)), userAgent_(std::move(userAgent)),
      bucket_(1, 1, clock_->wall()), lane_(executor_->makeLane("musicbrainz", Priority::Default)) {}

void MusicBrainz::lookup(const TrackInfo& track, Done done) {
    if (track.releaseId && isReleaseId(*track.releaseId)) {
        executor_->postMain([done = std::move(done), id = *track.releaseId] { done(id, std::nullopt); });
        return;
    }
    if (!track.searchable()) {
        executor_->postMain([done = std::move(done)] { done(std::nullopt, missingNames()); });
        return;
    }
    cancelled_ = false;
    add(Lookup{musicBrainzUrl(track), std::move(done)});
}

void MusicBrainz::cancel() {
    cancelled_ = true;
    add(std::nullopt);
}

void MusicBrainz::add(Job job) {
    lane_->post([self = shared_from_this(), job = std::move(job)] {
        self->jobs_.push_back(job);
        if (!self->waiting_) self->work();
    });
}

void MusicBrainz::work() {
    while (!jobs_.empty()) {
        if (jobs_.front() && !mayGo()) return;
        Job job = std::move(jobs_.front());
        jobs_.pop_front();
        if (!job) request_.cancel();
        else if (!cancelled_) send(std::move(*job));
    }
}

// False: the timer goes on with the work. A cancelled lookup waits for its turn too, and after the longest wait one goes
// out in any case.
bool MusicBrainz::mayGo() {
    const WallTime now = clock_->wall();
    if (!deadline_) deadline_ = now + kLongestWait;
    if (bucket_.tryTake(now) || now >= *deadline_) {
        deadline_.reset();
        return true;
    }
    waiting_ = true;
    timer_ = lane_->after(std::min(bucket_.waitFor(now), std::chrono::ceil<Millis>(*deadline_ - now)), [weak = weak_from_this()] {
        const auto self = weak.lock();
        if (!self) return;
        self->waiting_ = false;
        self->work();
    });
    return false;
}

void MusicBrainz::send(Lookup lookup) {
    HttpRequest request;
    request.url = lookup.url;
    request.headers = {{"User-Agent", userAgent_}, {"Accept", "application/json"}};
    request.idleTimeout = kSourceTimeout;
    request_ = CancelToken();
    http_->send(std::move(request), request_, [weak = weak_from_this(), lookup = std::move(lookup)](Result<HttpResponse> response) {
        const auto self = weak.lock();
        if (!self || self->cancelled_) return;
        const SourceReply reply = sourceReply(std::move(response), lookup.url);
        std::optional<std::string> id;
        std::optional<SourceError> error = reply.error;
        if (!error && reply.status == 503) error = SourceError{ArtworkError::RateLimited, "Rate limited by MusicBrainz"};
        if (!error && reply.status != 200) error = SourceError{ArtworkError::ApiError, "MusicBrainz error: " + std::to_string(reply.status)};
        if (!error) id = musicBrainzReleaseId(reply.text());
        if (!error && !id) error = SourceError{ArtworkError::NoResults, "No matching release found"};
        self->executor_->postMain([done = lookup.done, id, error] { done(id, error); });
    });
}

JL_COMPONENT_END
