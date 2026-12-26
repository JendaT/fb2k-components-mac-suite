//
//  LookupEngine.cpp
//

#include "tidal/LookupEngine.h"

#include "common/Numbers.h"
#include "tidal/TidalLog.h"
#include "tidal/TrackMatcher.h"
#include "tidal/URLUtils.h"
#include <array>

JL_COMPONENT_BEGIN(tidal)

// Coalesces a burst of answers into one write.
static constexpr Millis kSaveDelay{10'000};
static constexpr std::int64_t kSearchLimit = 10;

// MARK: - One track

namespace {

struct Descriptor {
    std::string trackId;               // of tidal:// entries
    std::string isrc;                  // normalised; empty when there is none or it is malformed
    std::string artist;                // the first, for the query
    std::vector<std::string> artists;  // folded names, for matching
    std::string title;
    double length = 0;
    std::optional<std::string> cacheKey;  // nothing: nothing to match on
};

Descriptor describe(const LookupItem &item) {
    Descriptor d;
    if (isPlayableTrackUrl(item.path)) {
        if (const auto url = parseUrl(item.path)) d.trackId = url->id;
    }
    if (item.hasInfo) {
        d.isrc = normalizedIsrc(item.isrc).value_or("");
        std::vector<std::string> values;
        for (const std::string &value : item.artists) {
            if (!value.empty()) values.push_back(value);
        }
        if (!values.empty()) d.artist = values.front();
        d.artists = artistNames(values);
        d.title = item.title;
        d.length = item.length;
    }
    d.cacheKey = cacheKey(d.trackId, d.isrc, d.artists, d.title, d.length);
    return d;
}

TrackFacts factsOf(const Track &track, LookupMatch match) {
    return {.status = LookupStatus::Found,
            .match = match,
            .bpm = static_cast<float>(track.bpm),
            .key = keyName(track.key.value_or(""), track.keyScale.value_or("")),
            .trackId = track.id};
}

using Resolved = std::function<void(const TrackFacts &facts)>;

constexpr auto kUnavailable = LookupStatus::Unavailable, kNotFound = LookupStatus::NotFound;

void resolveBySearch(const ApiClient &api, const Descriptor &d, Resolved done) {
    if (d.artist.empty() || d.title.empty() || d.length <= 0) return done({.status = kNotFound});
    api.searchTracks(searchQuery(d.artist, d.title), kSearchLimit, 0,
                     [api, d, done = std::move(done)](const ListOf<Track> *tracks, const std::optional<Failure> &failure) {
                         if (failure) return done({.status = kUnavailable});
                         std::vector<const Track *> candidates;
                         for (const auto &track : *tracks) candidates.push_back(track.get());
                         const auto best = bestMatch(candidates, d.artists, d.title, d.length);
                         if (!best) return done({.status = kNotFound});
                         const Track &match = *candidates[*best];
                         if (match.bpm > 0 || !match.key.value_or("").empty()) return done(factsOf(match, LookupMatch::Search));
                         // A search item may leave fields out; the track itself is the authority before "no tempo" is
                         // cached for good.
                         api.trackMetadata(match.id, [done](const Json *json, const std::optional<Failure> &failed) {
                             const auto full = failed ? std::nullopt : readTrack(*json);
                             done(full ? factsOf(*full, LookupMatch::Search) : TrackFacts{.status = kUnavailable});
                         });
                     });
}

void resolve(const ApiClient &api, const Descriptor &d, Resolved done) {
    if (!d.trackId.empty()) {
        api.trackMetadata(d.trackId, [done = std::move(done)](const Json *json, const std::optional<Failure> &failure) {
            if (failure) return done({.status = failure->code == ErrorCode::TrackNotFound ? kNotFound : kUnavailable});
            const auto track = readTrack(*json);
            done(track ? factsOf(*track, LookupMatch::TrackId) : TrackFacts{.status = kUnavailable});
        });
        return;
    }
    if (d.isrc.empty()) return resolveBySearch(api, d, std::move(done));
    api.tracksByIsrc(d.isrc, [api, d, done = std::move(done)](const ListOf<Track> *tracks, const std::optional<Failure> &failure) {
        if (failure) return done({.status = kUnavailable});
        if (!tracks->empty()) return done(factsOf(*tracks->front(), LookupMatch::Isrc));
        resolveBySearch(api, d, done);  // tagged, but not under that ISRC
    });
}

std::string textOf(const TrackFacts &facts) {
    constexpr std::array statuses{"unavailable", "found", "not found"};
    constexpr std::array matches{"-", "track id", "ISRC", "search"};
    return std::string(statuses[static_cast<std::size_t>(facts.status)]) + " via " + matches[static_cast<std::size_t>(facts.match)] +
           ", bpm " + num::fixed(static_cast<double>(facts.bpm), 1) + ", key '" + facts.key + "'";
}

}

// MARK: - The queue

struct LookupEngine::Waiting {
    LookupRequest request;
    std::size_t remaining = 0;
    bool isFinished = false;
};

LookupEngine::LookupEngine(LookupEngineDeps deps) : deps_(std::move(deps)), cache_(deps_.file, deps_.clock) {}

std::optional<TrackFacts> LookupEngine::cached(const LookupItem &item) {
    const auto key = describe(item).cacheKey;
    return key ? cache_.find(*key) : std::nullopt;
}

void LookupEngine::lookup(LookupRequest request) {
    if (isShutDown_) return;
    const auto waiting = std::make_shared<Waiting>(Waiting{.request = std::move(request)});
    waiting->remaining = waiting->request.count;

    std::vector<std::pair<std::size_t, TrackFacts>> known;
    for (std::size_t i = 0; i < waiting->request.count; ++i) {
        if (auto facts = cached(waiting->request.item(i))) known.emplace_back(i, std::move(*facts));
        else jobs_.push_back({waiting, i});
    }
    deps_.executor->postMain([this, waiting, known = std::move(known)] {
        for (const auto &[index, facts] : known) answer({waiting, index}, facts);
        if (waiting->remaining == 0) finish(*waiting);  // nothing was asked for
        pump();
    });
}

void LookupEngine::shutdown() {
    isShutDown_ = true;
    jobs_.clear();
    if (const auto write = cache_.takeChanges()) write();
}

void LookupEngine::finish(Waiting &request) {
    if (!std::exchange(request.isFinished, true)) request.request.finish();
}

/// Pending answers then find the request finished.
void LookupEngine::cancel(const std::shared_ptr<Waiting> &request) {
    std::erase_if(jobs_, [&](const Job &job) { return job.request == request; });
    finish(*request);
}

void LookupEngine::answer(const Job &job, const TrackFacts &facts) {
    Waiting &waiting = *job.request;
    if (waiting.isFinished || isShutDown_) return;
    if (waiting.request.isCancelled()) return cancel(job.request);
    waiting.request.answer(job.index, facts);
    if (--waiting.remaining == 0) finish(waiting);
}

void LookupEngine::pump() {
    while (!isBusy_ && !isShutDown_ && !jobs_.empty()) {
        const Job job = std::move(jobs_.front());
        jobs_.pop_front();
        if (job.request->isFinished) continue;
        if (job.request->request.isCancelled()) {
            cancel(job.request);
            continue;
        }

        const LookupItem item = job.request->request.item(job.index);
        const Descriptor d = describe(item);
        if (!d.cacheKey) {
            // Tags not read yet is worth asking again; tags without anything to
            // match on is not.
            answer(job, {.status = item.hasInfo ? kNotFound : kUnavailable});
            continue;
        }
        if (const auto known = cache_.find(*d.cacheKey)) {  // answered while this one waited
            answer(job, *known);
            continue;
        }
        if (!deps_.isAuthenticated()) {
            answer(job, {});
            continue;
        }

        isBusy_ = true;
        resolve(deps_.api, d, [this, job, key = *d.cacheKey](const TrackFacts &facts) {
            deps_.executor->postMain([this, job, key, facts] {
                isBusy_ = false;
                if (isShutDown_) return;
                logDebug("Lookup " + key + ": " + textOf(facts));
                if (facts.status != kUnavailable) store(key, facts);
                answer(job, facts);
                pump();
            });
        });
    }
}

void LookupEngine::store(const std::string &key, const TrackFacts &facts) {
    cache_.store(key, facts);
    if (std::exchange(isSaveScheduled_, true)) return;
    saving_ = deps_.executor->after(kSaveDelay, [this] {
        isSaveScheduled_ = false;
        if (isShutDown_) return;
        if (auto write = cache_.takeChanges()) deps_.executor->post(Priority::Utility, std::move(write));
    });
}

JL_COMPONENT_END
