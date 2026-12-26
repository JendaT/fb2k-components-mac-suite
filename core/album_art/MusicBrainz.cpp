#include "album_art/MusicBrainz.h"
#include "common/Codec.h"
#include "common/Url.h"

#include <algorithm>

JL_COMPONENT_BEGIN(album_art)

namespace {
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
                              {"fmt", "json"}, {"limit", "25"}}, url::Allowed::FormValue);
}

std::vector<Release> musicBrainzReleases(std::string_view reply) {
    std::vector<Release> out;
    const Json json = jsonObject(reply);
    for (const Json& release : arrayIn(json, "releases")) {
        auto id = textIn(release, "id");
        if (!id) continue;
        const Json* group = release.find("release-group");
        std::string artist;                                        // "A", " & ", "B"
        for (const Json& credit : arrayIn(release, "artist-credit")) {
            const Json* join = credit.find("joinphrase");
            artist += textIn(credit, "name").value_or("") + (join ? textOf(*join).value_or("") : "");
        }
        out.push_back({.id = std::move(*id), .groupId = group ? textIn(*group, "id") : std::nullopt, .artist = std::move(artist), .album = textIn(release, "title").value_or(""),
                       .year = yearIn(release, "date"), .trackCount = countIn(release, "track-count")});
    }
    return out;
}

std::optional<TrackList> musicBrainzTracks(std::string_view reply) {
    TrackList out;
    const Json json = jsonObject(reply);
    for (const Json& medium : arrayIn(json, "media")) {
        for (const Json& t : arrayIn(medium, "tracks")) {
            const Json* length = t.find("length");
            out.push_back({.disc = countIn(medium, "position"), .number = countIn(t, "position"), .title = textIn(t, "title").value_or(""),
                           .seconds = (length ? length->numberAsDouble().value_or(0) : 0) / 1000});
        }
    }
    return out.empty() ? std::nullopt : std::optional(std::move(out));
}

std::string musicBrainzUserAgent(const std::optional<std::string>& program, const std::optional<std::string>& version) {
    return program.value_or("foobar2000-albumart") + "/" + version.value_or("1.0") + " (https://github.com/foo-plugins/foobar2000-components)";
}

void MusicBrainz::lookup(const TrackInfo& track, Millis budget, CancelToken cancel, Done done) {
    const bool tagged = track.releaseId && isReleaseId(*track.releaseId);
    if (tagged || !track.searchable()) {
        executor_->postMain([cancel, done = std::move(done), id = tagged ? track.releaseId : std::nullopt] {
            if (cancel.cancelled()) return;
            if (id) done({Release{*id, {}}}, std::nullopt);
            else done({}, missingNames());
        });
        return;
    }
    ask(musicBrainzUrl(track), budget, std::move(cancel), [done = std::move(done)](const SourceReply& reply, std::optional<SourceError> error) {
        std::vector<Release> releases;
        if (!error) releases = musicBrainzReleases(reply.text());
        if (!error && releases.empty()) error = SourceError{ArtworkError::NoResults, "No matching release found"};
        done(std::move(releases), std::move(error));
    });
}

void MusicBrainz::tracks(const std::string& releaseId, Millis budget, CancelToken cancel, ArtworkSource::TracksDone done) {
    ask("https://musicbrainz.org/ws/2/release/" + releaseId + "?inc=recordings&fmt=json", budget, std::move(cancel),
        [done = std::move(done)](const SourceReply& reply, std::optional<SourceError> error) {
            done(error ? std::nullopt : musicBrainzTracks(reply.text()), std::move(error));
        });
}

void MusicBrainz::ask(std::string url, Millis budget, CancelToken cancel, Answer answer) {
    const MonoTime now = clock_->awake();
    waiting_.push_back({.url = std::move(url), .cancel = std::move(cancel), .answer = std::move(answer), .until = now + budget, .due = now, .retry = {}});
    work();
}

// Sends the one that is due first, of equal ones the first to come, and is back when the next may go.
void MusicBrainz::work() {
    std::erase_if(waiting_, [](const Lookup& l) { return l.cancel.cancelled(); });
    if (waiting_.empty()) return;
    const auto first = std::ranges::min_element(waiting_, {}, [this](const Lookup& l) { return std::max(l.due, next_); });
    const MonoTime now = clock_->awake(), due = std::max(first->due, next_);
    if (due <= now) {
        Lookup lookup = std::move(*first);
        waiting_.erase(first);
        next_ = now + kPause;
        send(std::move(lookup));
        work();
        return;
    }
    timer_ = executor_->after(std::chrono::ceil<Millis>(due - now), [weak = weak_from_this()] { if (const auto self = weak.lock()) self->work(); });
}

void MusicBrainz::send(Lookup lookup) {
    HttpRequest request;
    request.url = lookup.url;
    request.headers = {{"User-Agent", userAgent_}, {"Accept", "application/json"}};
    request.idleTimeout = kSourceTimeout;
    const CancelToken cancel = lookup.cancel;
    http_->send(std::move(request), cancel, [weak = weak_from_this(), executor = executor_, lookup = std::move(lookup)](Result<HttpResponse> response) {
        executor->postMain([weak, lookup, reply = sourceReply(std::move(response))]() mutable {
            const auto self = weak.lock();
            if (!self || lookup.cancel.cancelled()) return;
            const MonoTime now = self->clock_->awake();
            if (const auto wait = lookup.retry.next(reply, std::chrono::floor<Millis>(lookup.until - now))) {
                lookup.due = now + *wait;
                self->waiting_.push_back(std::move(lookup));
                self->work();
                return;
            }
            std::optional<SourceError> error = failureOf(reply, kName);
            if (error) error->service = kName;
            lookup.answer(reply, std::move(error));
        });
    });
}

JL_COMPONENT_END
