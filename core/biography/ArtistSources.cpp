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

struct Service {
    std::string_view lane, log;                                    // the log's prefix, empty: it keeps quiet
    RateLimit rate;
    Millis timeout = kShortTimeout;
    bool asksForJson = false;                                      // with an Accept header
    std::string_view notFound = {};                                // what 404 means, empty: nothing special
    std::string_view timedOut = {};                                // empty: a timeout is like any other network error
    bool limits429 = false, limits503 = false;
};
constexpr Service kLastFm{.lane = "com.foobar2000.biography.lastfm", .log = "[Biography] ", .rate = kLastFmRate, .timeout = kDefaultRequestTimeout};
constexpr Service kMusicBrainz{.lane = "com.foobar2000.biography.musicbrainz", .log = "", .rate = kMusicBrainzRate, .asksForJson = true,
                               .notFound = "Not found", .limits429 = true, .limits503 = true};
constexpr Service kWikipedia{.lane = "com.foobar2000.biography.wikipedia", .log = "", .rate = kWikipediaRate, .asksForJson = true,
                             .notFound = "Not found"};
constexpr Service kFanartTv{.lane = "com.foobar2000.biography.fanarttv", .log = "[Gallery/FanartTV] ", .rate = kFanartTvRate,
                            .notFound = "Artist not found", .timedOut = "Request timed out", .limits429 = true};
constexpr Service kAudioDb{.lane = "com.foobar2000.biography.audiodb", .log = "[Gallery/AudioDB] ", .rate = kAudioDbRate,
                           .timedOut = "Request timed out", .limits429 = true};
constexpr std::string_view kDeezerLog = "[Gallery/Deezer] ";

Error problem(Problem p, std::string_view message) {
    using enum ErrorKind;
    ErrorKind kind = Failed;
    switch (p) {
    case Problem::Network: kind = Unreachable; break;
    case Problem::InvalidReply: case Problem::NoId: kind = Malformed; break;
    case Problem::NotFound: kind = NotFound; break;
    case Problem::Cancelled: kind = Cancelled; break;
    case Problem::Timeout: kind = Timeout; break;
    case Problem::Other: case Problem::RateLimited: case Problem::OtherArtist: break;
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
    using Reply = std::function<void(Result<Json> object, MonoTime took)>;

    std::shared_ptr<HttpClient> http;
    std::shared_ptr<Clock> clock;
    std::shared_ptr<Log> log;
    ServiceKeys keys;
    std::shared_ptr<RequestQueue> lastFm, musicBrainz, wikipedia, fanartTv, audioDb;

    // Without an address the request fails when its turn comes. The state is weak, so that nothing more is sent once the owner is gone.
    static void ask(std::weak_ptr<State> weak, const Service& service, const std::shared_ptr<RequestQueue>& queue, std::optional<std::string> url,
                    const CancelToken& cancel, Reply done) {
        queue->post(cancel, [weak = std::move(weak), service, url = std::move(url), cancel, done = std::move(done)](bool itsTurn) {
            const auto state = weak.lock();
            if (!itsTurn || !state) { done(problem(Problem::Cancelled, kCancelled), {}); return; }
            if (!url) { done(problem(Problem::NoId, "Malformed MusicBrainz ID"), {}); return; }
            HttpRequest request;
            request.url = *url;
            request.idleTimeout = service.timeout;
            if (service.asksForJson) request.headers = {{"Accept", "application/json"}};
            const MonoTime start = state->clock->awake();
            state->http->send(std::move(request), cancel, [clock = state->clock, log = state->log, service, cancel, done, start](Result<HttpResponse> response) {
                const MonoTime took = clock->awake() - start;
                done(cancel.cancelled() ? problem(Problem::Cancelled, kCancelled) : read(service, *log, took, response), took);
            });
        });
    }

    static Result<Json> read(const Service& service, Log& log, MonoTime took, const Result<HttpResponse>& response) {
        const auto say = [&](const std::string& what) { if (!service.log.empty()) log.line(std::string(service.log) + what); };
        if (!response) {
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
        if ((status == 429 && service.limits429) || (status == 503 && service.limits503)) {
            say("Rate limited");
            return problem(Problem::RateLimited, "Rate limited");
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
        return problem(code == 6 ? Problem::NotFound : code == 29 ? Problem::RateLimited : Problem::Other, message ? *message : "Unknown error");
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
    State::ask(state_, kLastFm, state_->lastFm, url, cancel, [clock = state_->clock, artist, done = std::move(done)](Result<Json> reply, MonoTime) {
        done(reply ? readLastFm(reply.value(), artist, clock->wall()) : reply.error());
    });
}

void ArtistSources::lookUpArtistId(const std::string& artist, const CancelToken& cancel, Done<std::optional<std::string>> done) {
    if (artist.empty()) { done(problem(Problem::InvalidReply, "Artist name required")); return; }
    const std::string quoted = "artist:\"" + text::replaceLikeNSString(text::replaceLikeNSString(artist, "\\", "\\\\"), "\"", "\\\"") + "\"";
    const std::string url = queryUrl(std::string(kMusicBrainzApiBaseUrl) + "artist", {{"query", quoted}, {"fmt", "json"}, {"limit", "5"}});
    State::ask(state_, kMusicBrainz, state_->musicBrainz, url, cancel, [artist, done = std::move(done)](Result<Json> reply, MonoTime) {
        if (reply) done(bestMusicBrainzId(reply.value(), artist));
        else done(reply.error());
    });
}

void ArtistSources::lookUpWikidataId(const std::string& mbid, const CancelToken& cancel, Done<std::optional<std::string>> done) {
    if (!isMusicBrainzId(mbid)) { done(problem(Problem::InvalidReply, "Malformed MusicBrainz ID")); return; }
    const std::string base = std::string(kMusicBrainzApiBaseUrl) + "artist/" + url::encode(mbid, url::Allowed::Path);
    State::ask(state_, kMusicBrainz, state_->musicBrainz, queryUrl(base, {{"inc", "url-rels"}, {"fmt", "json"}}), cancel,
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
    State::ask(state_, kWikipedia, state_->wikipedia, url, cancel, [weak = std::weak_ptr(state_), weakQueue = std::weak_ptr(state_->wikipedia), cancel,
                                                                    done = std::move(done)](Result<Json> reply, MonoTime) {
        if (!reply) { done(reply.error()); return; }
        const auto title = englishTitle(reply.value());
        if (!title) { done(problem(Problem::NotFound, "No English Wikipedia article")); return; }
        const auto article = url::cleanLikeNSURL(std::string(kWikipediaApiBaseUrl) + "page/summary/"
                                                 + url::encode(text::replaceLikeNSString(*title, " ", "_"), url::Allowed::Path, "/"));
        if (!article) { done(problem(Problem::InvalidReply, "Invalid article title")); return; }
        const auto queue = weakQueue.lock();
        if (!queue) { done(problem(Problem::Cancelled, kCancelled)); return; }
        State::ask(weak, kWikipedia, queue, *article, cancel, [done](Result<Json> summary, MonoTime) {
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
    std::optional<std::string> url;
    if (isMusicBrainzId(mbid)) url = queryUrl(std::string(kFanartTvApiBaseUrl) + url::encode(mbid, url::Allowed::Path), {{"api_key", state_->keys.fanartTv}});
    State::ask(state_, kFanartTv, state_->fanartTv, url, cancel, [log = state_->log, done = std::move(done)](Result<Json> reply, MonoTime took) {
        if (!reply) { done(reply.error()); return; }
        auto images = fanartTvImages(reply.value());
        log->line(std::string(kFanartTv.log) + countOf(images) + " in " + seconds(took));
        done(std::move(images));
    });
}

static Result<std::vector<ArtistImage>> readAudioDb(const Json& reply, const std::string& asked, std::string& note) {
    const Json::Array* artists = arrayIn(reply, "artists");
    if (!artists || artists->empty()) {
        note = "Artist not found: " + asked;
        return problem(Problem::NotFound, "Artist not found");
    }
    const Json& artist = artists->front();
    const std::string* name = textIn(artist, "strArtist");
    if (!artist.asObject() || (!name && artist.find("strArtist"))) return problem(Problem::InvalidReply, "Invalid artist data");
    if (name && matchNames(*name, asked) == NameMatch::None) {
        note = "Artist mismatch: '" + *name + "' vs '" + asked + "', discarding";
        return problem(Problem::OtherArtist, "Artist name mismatch");
    }
    return audioDbImages(artist);
}

void ArtistSources::imagesFromAudioDb(const std::string& artist, const CancelToken& cancel, Done<std::vector<ArtistImage>> done) {
    if (artist.empty()) { done(problem(Problem::InvalidReply, "Artist name required")); return; }
    const std::string url = queryUrl(std::string(kAudioDbApiBaseUrl) + state_->keys.audioDb + "/search.php", {{"s", artist}});
    State::ask(state_, kAudioDb, state_->audioDb, url, cancel, [log = state_->log, artist, done = std::move(done)](Result<Json> reply, MonoTime took) {
        if (!reply) { done(reply.error()); return; }
        std::string note;
        auto images = readAudioDb(reply.value(), artist, note);
        if (images) note = countOf(images.value()) + " in " + seconds(took);
        if (!note.empty()) log->line(std::string(kAudioDb.log) + note);
        done(std::move(images));
    });
}

static std::vector<ArtistImage> readDeezer(const HttpResponse& response, const std::string& asked, const std::function<void(const std::string&)>& say) {
    if (response.status != 200) { say("HTTP " + std::to_string(response.status)); return {}; }
    const auto reply = objectIn(response);
    if (!reply) { say("JSON parse error"); return {}; }
    const Json* results = reply.value().find("data");
    if (!results || !results->asArray() || results->asArray()->empty()) { say("No results for " + asked); return {}; }
    const Json* artist = deezerArtist(*results, asked);
    if (!artist) { say("No acceptable match for " + asked); return {}; }
    say("Matched: " + *textIn(*artist, "name"));
    std::vector<ArtistImage> images;
    if (auto image = deezerImage(*artist)) images.push_back(std::move(*image));
    say(countOf(images) + " for " + asked);
    return images;
}

// Deezer has no limit that matters here, so its requests don't queue.
void ArtistSources::imagesFromDeezer(const std::string& artist, const CancelToken& cancel, Done<std::vector<ArtistImage>> done) {
    if (artist.empty()) { done(std::vector<ArtistImage>()); return; }
    HttpRequest request;
    request.url = queryUrl("https://api.deezer.com/search/artist", {{"q", artist}, {"limit", "5"}});
    request.idleTimeout = kShortTimeout;
    const auto say = [log = state_->log](const std::string& what) { log->line(std::string(kDeezerLog) + what); };
    say("Searching: " + request.url);
    state_->http->send(std::move(request), cancel, [say, artist, cancel, done = std::move(done)](Result<HttpResponse> response) {
        if (cancel.cancelled()) { done(std::vector<ArtistImage>()); return; }
        if (!response) {
            Error error = response.error();
            error.message = withoutAddress(error);
            say("Network error: " + error.message);
            done(std::move(error));
            return;
        }
        done(readDeezer(response.value(), artist, say));
    });
}
JL_COMPONENT_END
