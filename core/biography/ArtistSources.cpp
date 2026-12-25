#include "biography/ArtistSources.h"
#include "biography/ImageReplies.h"
#include "biography/LastFmReply.h"
#include "biography/MusicBrainzReply.h"
#include "biography/Names.h"
#include "biography/ReplyValues.h"
#include "biography/RequestQueue.h"
#include "biography/WikipediaReply.h"
#include "common/Text.h"
JL_COMPONENT_BEGIN(biography)
namespace {
constexpr Millis kShortTimeout{10000};
constexpr std::string_view kCancelled = "Request cancelled", kNotJson = "Invalid JSON response";
constexpr std::string_view kMostNamesakes = "25";

struct Service {
    std::string_view lane, log;                                    // the log's prefix, empty: it keeps quiet
    RateLimit rate;
    Millis timeout = kShortTimeout;
    bool asksForJson = false;                                      // with an Accept header
    std::string_view notFound = {};                                // what 404 means, empty: nothing special
    std::string_view timedOut = {};                                // empty: a timeout is like any other network error
    RetryRule retry = {};
};
constexpr Service kLastFm{.lane = "com.foobar2000.biography.lastfm", .log = "[Biography] ", .rate = kLastFmRate, .timeout = kDefaultRequestTimeout,
                          .notFound = "Artist not found"};
constexpr Service kMusicBrainz{.lane = "com.foobar2000.biography.musicbrainz", .log = "", .rate = kMusicBrainzRate, .asksForJson = true,
                               .notFound = "Not found"};
constexpr Service kWikipedia{.lane = "com.foobar2000.biography.wikipedia", .log = "", .rate = kWikipediaRate, .asksForJson = true,
                             .notFound = "Not found", .retry = {.leastIfBusy = kWikimediaBusy}};
constexpr Service kFanartTv{.lane = "com.foobar2000.biography.fanarttv", .log = "[Gallery/FanartTV] ", .rate = kFanartTvRate,
                            .notFound = "Artist not found", .timedOut = "Request timed out"};
constexpr Service kAudioDb{.lane = "com.foobar2000.biography.audiodb", .log = "[Gallery/AudioDB] ", .rate = kAudioDbRate,
                           .timedOut = "Request timed out"};
constexpr Service kDeezer{.lane = "com.foobar2000.biography.deezer", .log = "[Gallery/Deezer] ", .rate = kDeezerRate};

Error problem(Problem p, std::string_view message) {
    using enum ErrorKind;
    ErrorKind kind = Failed;
    switch (p) {
    case Problem::Network: kind = Unreachable; break;
    case Problem::InvalidReply: case Problem::NoId: kind = Malformed; break;
    case Problem::NotFound: kind = NotFound; break;
    case Problem::Cancelled: kind = Cancelled; break;
    case Problem::Timeout: kind = Timeout; break;
    case Problem::Other: case Problem::Busy: case Problem::OtherArtist: break;
    }
    return {kind, static_cast<int>(p), std::string(message)};
}

// The connection's message without the address before it. There is no space in an address, so the first ": " ends it.
std::string withoutAddress(const Error& e) {
    std::string_view message = e.message;
    if (const std::size_t address = message.find("://"); address != message.npos) {
        const std::size_t end = message.find(": ", address);
        message = end == message.npos ? std::string_view() : message.substr(end + 2);
    }
    if (!message.empty() && message.find("://") == message.npos) return std::string(message);
    return e.kind == ErrorKind::Timeout ? "The request timed out." : "The connection failed.";
}

// "+" is escaped too: many servers read it as a space.
std::string queryUrl(std::string_view base, const url::Query& query) { return std::string(base) + "?" + url::composeQuery(query, url::Allowed::FormValue); }
std::string_view textOf(const HttpResponse& r) { return {reinterpret_cast<const char*>(r.body.data()), r.body.size()}; }
std::string seconds(MonoTime t) { return num::fixed(std::chrono::duration<double>(t).count(), 2) + "s"; }

Result<Json> objectIn(const HttpResponse& response) {
    auto json = parseJson(textOf(response));
    if (!json || !json.value().asObject()) return problem(Problem::InvalidReply, kNotJson);
    return json;
}
}

struct ArtistSources::State {
    using Answer = std::function<void(Result<HttpResponse>, MonoTime took)>;
    using Reply = std::function<void(Result<Json> object, MonoTime took)>;

    std::shared_ptr<HttpClient> http;
    std::shared_ptr<Clock> clock;
    std::shared_ptr<Log> log;
    ServiceKeys keys;
    std::shared_ptr<RequestQueue> lastFm, musicBrainz, wikipedia, fanartTv, audioDb, deezer;

    static void say(Log& log, const Service& service, const std::string& what) { if (!service.log.empty()) log.line(std::string(service.log) + what); }

    // One request with its repetitions. The state is weak, so that nothing more is sent once the owner is gone, and it isn't locked
    // in the client's callback, since the client mustn't end within it. The queue is weak there because it holds the callback.
    static void send(std::weak_ptr<State> weak, const Service& service, const std::shared_ptr<RequestQueue>& queue, const std::string& url,
                     const CancelToken& cancel, int tries, Answer done) {
        queue->post(cancel, [weak = std::move(weak), weakQueue = std::weak_ptr(queue), service, url, cancel, tries, done = std::move(done)](bool itsTurn) {
            const auto state = weak.lock();
            if (!itsTurn || !state) { done(problem(Problem::Cancelled, kCancelled), {}); return; }
            HttpRequest request;
            request.url = url;
            request.idleTimeout = service.timeout;
            if (service.asksForJson) request.headers = {{"Accept", "application/json"}};
            const MonoTime start = state->clock->awake();
            state->http->send(std::move(request), cancel, [weak, weakQueue, service, url, cancel, tries, done, start, clock = state->clock,
                                                           log = state->log](Result<HttpResponse> response) {
                const Retry next = retry(service.retry, tries, response, clock->wall());
                const auto queue = weakQueue.lock();
                if (queue && next.hold > Millis(0)) queue->hold(next.hold);
                if (queue && next.again && !cancel.cancelled()) {
                    say(*log, service, (response ? "Busy" : "No connection") + std::string(", asking again in ") + seconds(next.hold));
                    send(weak, service, queue, url, cancel, tries + 1, done);
                    return;
                }
                done(cancel.cancelled() ? problem(Problem::Cancelled, kCancelled) : std::move(response), clock->awake() - start);
            });
        });
    }

    static void ask(std::weak_ptr<State> weak, std::shared_ptr<Log> log, const Service& service, const std::shared_ptr<RequestQueue>& queue,
                    const std::string& url, const CancelToken& cancel, Reply done) {
        send(std::move(weak), service, queue, url, cancel, 1, [log = std::move(log), service, cancel,
                                                               done = std::move(done)](Result<HttpResponse> response, MonoTime took) {
            done(cancel.cancelled() ? problem(Problem::Cancelled, kCancelled) : read(service, *log, took, response), took);
        });
    }

    static Result<Json> read(const Service& service, Log& log, MonoTime took, const Result<HttpResponse>& response) {
        const auto say = [&](const std::string& what) { State::say(log, service, what); };
        if (!response) {
            if (response.error().kind == ErrorKind::Cancelled) return response.error();
            const std::string why = withoutAddress(response.error());
            if (response.error().kind == ErrorKind::Timeout && !service.timedOut.empty()) {
                say("Timeout after " + seconds(took));
                return problem(Problem::Timeout, service.timedOut);
            }
            say("Network error: " + why);
            return problem(Problem::Network, why);
        }
        const int status = response.value().status;
        if (status == 404 && !service.notFound.empty()) {
            say(std::string(service.notFound));
            return problem(Problem::NotFound, service.notFound);
        }
        if (isBusy(response.value())) {
            say("Busy");
            return problem(Problem::Busy, "The service is busy");
        }
        if (status != 200) {
            const std::string what = "HTTP " + std::to_string(status);
            say(what);
            return problem(Problem::Network, what);
        }
        auto json = objectIn(response.value());
        if (!json) say(std::string(kNotJson));
        return json;
    }
};

ArtistSources::ArtistSources(std::shared_ptr<HttpClient> http, Executor& executor, std::shared_ptr<Clock> clock, std::shared_ptr<Log> log, ServiceKeys keys)
    : state_(std::make_shared<State>()) {
    const auto queue = [&](const Service& s) {
        return std::make_shared<RequestQueue>(executor.makeLane(std::string(s.lane), Priority::Default), clock, s.rate);
    };
    state_->lastFm = queue(kLastFm);
    state_->musicBrainz = queue(kMusicBrainz);
    state_->wikipedia = queue(kWikipedia);
    state_->fanartTv = queue(kFanartTv);
    state_->audioDb = queue(kAudioDb);
    state_->deezer = queue(kDeezer);
    state_->http = std::move(http);
    state_->clock = std::move(clock);
    state_->log = std::move(log);
    state_->keys = std::move(keys);
}

// ---- Texts

static Result<Biography> readLastFm(const Json& reply, std::string_view artist, WallTime now) {
    if (reply.find("error")) {
        const std::int64_t code = countIn(reply, "error").value_or(0);
        const std::string* message = textIn(reply, "message");
        return problem(code == 6 ? Problem::NotFound : code == 29 ? Problem::Busy : Problem::Other, message ? *message : "Unknown error");
    }
    const Json* found = reply.find("artist");
    if (!found) return problem(Problem::InvalidReply, "Missing artist data");
    auto biography = readLastFmArtist(*found, artist, now);
    if (!biography) return problem(Problem::InvalidReply, kNotJson);
    return std::move(*biography);
}

void ArtistSources::lastFmBiography(const std::string& artist, const CancelToken& cancel, Done<Biography> done) {
    const std::string url = queryUrl(kLastFmApiBaseUrl, {{"method", "artist.getinfo"}, {"artist", artist}, {"api_key", state_->keys.lastFm},
                                                         {"format", "json"}, {"autocorrect", "1"}, {"lang", "en"}});
    State::ask(state_, state_->log, kLastFm, state_->lastFm, url, cancel, [clock = state_->clock, artist, done = std::move(done)](Result<Json> reply, MonoTime) {
        done(reply ? readLastFm(reply.value(), artist, clock->wall()) : reply.error());
    });
}

// A phrase in MusicBrainz's search.
static std::string phrase(std::string_view s) {
    return "\"" + text::replaceLikeNSString(text::replaceLikeNSString(std::string(s), "\\", "\\\\"), "\"", "\\\"") + "\"";
}

void ArtistSources::namesakes(const std::string& name, const CancelToken& cancel, Done<std::vector<Namesake>> done) {
    if (name.empty()) { done(problem(Problem::InvalidReply, "Artist name required")); return; }
    const std::string url = queryUrl(std::string(kMusicBrainzApiBaseUrl) + "artist",
                                     {{"query", "artist:" + phrase(name) + " OR alias:" + phrase(name)}, {"fmt", "json"}, {"limit", std::string(kMostNamesakes)}});
    State::ask(state_, state_->log, kMusicBrainz, state_->musicBrainz, url, cancel, [name, done = std::move(done)](Result<Json> reply, MonoTime) {
        if (reply) done(namesakesIn(reply.value(), name));
        else done(reply.error());
    });
}

void ArtistSources::artistsOnRelease(const std::string& releaseId, const CancelToken& cancel, Done<std::vector<Namesake>> done) {
    if (!isMusicBrainzId(releaseId)) { done(problem(Problem::NoId, "Malformed MusicBrainz ID")); return; }
    const std::string base = std::string(kMusicBrainzApiBaseUrl) + "release/" + url::encode(releaseId, url::Allowed::Path);
    State::ask(state_, state_->log, kMusicBrainz, state_->musicBrainz, queryUrl(base, {{"inc", "artist-credits"}, {"fmt", "json"}}), cancel,
                [done = std::move(done)](Result<Json> reply, MonoTime) {
        if (reply) done(artistsOfRelease(reply.value()));
        else done(reply.error());
    });
}

void ArtistSources::artistsByAlbum(const std::string& name, const std::string& album, const CancelToken& cancel, Done<std::vector<Namesake>> done) {
    if (name.empty() || album.empty()) { done(problem(Problem::InvalidReply, "Artist and album required")); return; }
    const std::string url = queryUrl(std::string(kMusicBrainzApiBaseUrl) + "release",
                                     {{"query", "release:" + phrase(album) + " AND artist:" + phrase(name)}, {"fmt", "json"}, {"limit", std::string(kMostNamesakes)}});
    State::ask(state_, state_->log, kMusicBrainz, state_->musicBrainz, url, cancel, [album, done = std::move(done)](Result<Json> reply, MonoTime) {
        if (reply) done(artistsOfReleases(reply.value(), album));
        else done(reply.error());
    });
}

void ArtistSources::lookUpWikidataId(const std::string& mbid, const CancelToken& cancel, Done<std::optional<std::string>> done) {
    if (!isMusicBrainzId(mbid)) { done(problem(Problem::InvalidReply, "Malformed MusicBrainz ID")); return; }
    const std::string base = std::string(kMusicBrainzApiBaseUrl) + "artist/" + url::encode(mbid, url::Allowed::Path);
    State::ask(state_, state_->log, kMusicBrainz, state_->musicBrainz, queryUrl(base, {{"inc", "url-rels"}, {"fmt", "json"}}), cancel,
                [done = std::move(done)](Result<Json> reply, MonoTime) {
        if (reply) done(wikidataId(reply.value()));
        else done(reply.error());
    });
}

void ArtistSources::wikipediaText(const std::string& wikidataId, const CancelToken& cancel, Done<std::string> done) {
    if (wikidataId.empty()) { done(problem(Problem::InvalidReply, "Wikidata QID required")); return; }
    const std::string url = queryUrl("https://www.wikidata.org/w/api.php", {{"action", "wbgetentities"}, {"ids", wikidataId}, {"props", "sitelinks"},
                                                                            {"sitefilter", "enwiki"}, {"format", "json"}});
    // The state isn't locked in the callback, since the client mustn't end within it. The queue is weak because it holds this callback.
    State::ask(state_, state_->log, kWikipedia, state_->wikipedia, url, cancel, [weak = std::weak_ptr(state_), log = state_->log,
                                                                                 weakQueue = std::weak_ptr(state_->wikipedia), cancel,
                                                                                 done = std::move(done)](Result<Json> reply, MonoTime) {
        if (!reply) { done(reply.error()); return; }
        const auto title = englishTitle(reply.value());
        if (!title) { done(problem(Problem::NotFound, "No English Wikipedia article")); return; }
        const auto article = url::cleanLikeNSURL(std::string(kWikipediaApiBaseUrl) + "page/summary/"
                                                 + url::encode(text::replaceLikeNSString(*title, " ", "_"), url::Allowed::Path, "/"));
        if (!article) { done(problem(Problem::InvalidReply, "Invalid article title")); return; }
        const auto queue = weakQueue.lock();
        if (!queue) { done(problem(Problem::Cancelled, kCancelled)); return; }
        State::ask(weak, log, kWikipedia, queue, *article, cancel, [done](Result<Json> summary, MonoTime) {
            if (!summary) { done(summary.error()); return; }
            if (auto text = articleSummary(summary.value())) done(std::move(*text));
            else done(problem(Problem::NotFound, "Article has no usable summary"));
        });
    });
}

// ---- Images

static std::string countOf(const std::vector<ArtistImage>& images) { return std::to_string(images.size()) + " images"; }

void ArtistSources::imagesFromFanartTv(const std::string& mbid, const CancelToken& cancel, Done<std::vector<ArtistImage>> done) {
    if (mbid.empty()) { done(problem(Problem::NoId, "MusicBrainz ID required")); return; }
    if (!isMusicBrainzId(mbid)) { done(problem(Problem::NoId, "Malformed MusicBrainz ID")); return; }
    const std::string url = queryUrl(std::string(kFanartTvApiBaseUrl) + url::encode(mbid, url::Allowed::Path), {{"api_key", state_->keys.fanartTv}});
    State::ask(state_, state_->log, kFanartTv, state_->fanartTv, url, cancel, [log = state_->log, done = std::move(done)](Result<Json> reply, MonoTime took) {
        if (!reply) { done(reply.error()); return; }
        auto images = fanartTvImages(reply.value());
        log->line(std::string(kFanartTv.log) + countOf(images) + " in " + seconds(took));
        done(std::move(images));
    });
}

static Result<NamedImages> readAudioDb(const Json& reply, const std::string& asked, std::string& note) {
    const Json::Array* artists = arrayIn(reply, "artists");
    if (!artists || artists->empty()) {
        note = "Artist not found: " + asked;
        return problem(Problem::NotFound, "Artist not found");
    }
    const Json& artist = artists->front();
    const std::string* name = textIn(artist, "strArtist");
    if (!artist.asObject() || (!name && artist.find("strArtist"))) return problem(Problem::InvalidReply, "Invalid artist data");
    if (name && matchNames(*name, asked) < NameMatch::Folded) {
        note = "Artist mismatch: '" + *name + "' vs '" + asked + "', discarding";
        return problem(Problem::OtherArtist, "Artist name mismatch");
    }
    const std::string* mbid = textIn(artist, "strMusicBrainzID");
    return NamedImages{audioDbImages(artist), mbid && isMusicBrainzId(*mbid) ? std::optional(text::lower(*mbid)) : std::nullopt};
}

void ArtistSources::imagesFromAudioDb(const std::string& artist, const CancelToken& cancel, Done<NamedImages> done) {
    if (artist.empty()) { done(problem(Problem::InvalidReply, "Artist name required")); return; }
    const std::string url = queryUrl(std::string(kAudioDbApiBaseUrl) + state_->keys.audioDb + "/search.php", {{"s", artist}});
    State::ask(state_, state_->log, kAudioDb, state_->audioDb, url, cancel, [log = state_->log, artist, done = std::move(done)](Result<Json> reply, MonoTime took) {
        if (!reply) { done(reply.error()); return; }
        std::string note;
        auto images = readAudioDb(reply.value(), artist, note);
        if (images) note = countOf(images.value().images) + " in " + seconds(took);
        if (!note.empty()) log->line(std::string(kAudioDb.log) + note);
        done(std::move(images));
    });
}

static std::vector<ArtistImage> readDeezer(const Json& reply, const std::string& asked, const std::function<void(const std::string&)>& say) {
    const Json* results = reply.find("data");
    if (!results || !results->asArray() || results->asArray()->empty()) { say("No results for " + asked); return {}; }
    const Json* artist = deezerArtist(*results, asked);
    if (!artist) { say("No acceptable match for " + asked); return {}; }
    say("Matched: " + *textIn(*artist, "name"));
    std::vector<ArtistImage> images;
    if (auto image = deezerImage(*artist)) images.push_back(std::move(*image));
    say(countOf(images) + " for " + asked);
    return images;
}

void ArtistSources::imagesFromDeezer(const std::string& artist, const CancelToken& cancel, Done<std::vector<ArtistImage>> done) {
    if (artist.empty()) { done(std::vector<ArtistImage>()); return; }
    const std::string url = queryUrl("https://api.deezer.com/search/artist", {{"q", artist}, {"limit", "5"}});
    const auto say = [log = state_->log](const std::string& what) { State::say(*log, kDeezer, what); };
    say("Searching: " + url);
    State::ask(state_, state_->log, kDeezer, state_->deezer, url, cancel, [say, artist, done = std::move(done)](Result<Json> reply, MonoTime) {
        if (reply) done(readDeezer(reply.value(), artist, say));
        else done(reply.error());
    });
}
JL_COMPONENT_END
