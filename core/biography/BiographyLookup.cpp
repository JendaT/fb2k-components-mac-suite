#include "biography/BiographyLookup.h"
JL_COMPONENT_BEGIN(biography)
namespace {
const Error kCancelled{ErrorKind::Cancelled, 0, "Request cancelled"};
}

struct BiographyLookup::Request {
    std::string artist;                                            // as asked for: what is found is kept under it
    bool renew = false;
    CancelToken cancel;
    Done done;
};

// All of it runs on the lane.
struct BiographyLookup::State : std::enable_shared_from_this<State> {
    using Ref = std::shared_ptr<const Request>;
    using Id = Result<std::optional<std::string>>;

    const std::shared_ptr<ArtistSources> sources;
    const std::shared_ptr<BiographyStore> store;
    const std::shared_ptr<Executor> executor;
    const std::shared_ptr<Log> log;
    const std::shared_ptr<Lane> lane;
    const CancelToken closed;                                      // apart from the requests' own: a cancelled one is still answered

    State(std::shared_ptr<ArtistSources> s, std::shared_ptr<BiographyStore> k, std::shared_ptr<Executor> e, std::shared_ptr<Log> l)
        : sources(std::move(s)), store(std::move(k)), executor(std::move(e)), log(std::move(l)),
          lane(executor->makeLane("com.foobar2000.biography.fetcher", Priority::Utility)) {}

    void say(const std::string& what) const { log->line("[Biography] " + what); }
    void finish(const Ref& r, Result<Biography> result) const {
        executor->postMain([r, closed = closed, result = std::move(result)] { if (!closed.cancelled()) r->done(result); });
    }
    // For the sources' answers. The state isn't locked in their callbacks, where the network's client mustn't end.
    template <class T, class Next> std::function<void(Result<T>)> then(Next next) {
        return [lane = lane, weak = weak_from_this(), next = std::move(next)](Result<T> answer) {
            lane->post([weak, next, answer = std::move(answer)] { if (const auto self = weak.lock()) next(*self, answer); });
        };
    }

    void begin(const Ref& r) {
        if (r->cancel.cancelled()) { finish(r, kCancelled); return; }
        if (!r->renew) {
            auto kept = store->find(r->artist);
            if (kept && !kept->stale) { finish(r, std::move(*kept)); return; }
            if (kept) say("Have stale cache for " + r->artist + ", will fetch fresh");
        }
        say("Fetching artist info for: " + r->artist);
        sources->lastFmBiography(r->artist, r->cancel, then<Biography>([r](State& s, const Result<Biography>& b) { s.fromLastFm(r, b); }));
    }

    void fromLastFm(const Ref& r, const Result<Biography>& found) {
        say("Got completion - error: " + (found ? "none" : found.error().message));
        if (r->cancel.cancelled()) { finish(r, kCancelled); return; }
        if (found) { findId(r, found.value()); return; }
        // Any one will do now, also a fresh one that was to be renewed.
        if (auto kept = store->find(r->artist)) {
            say("API error, returning stale cache for " + r->artist);
            finish(r, std::move(*kept));
        } else {
            finish(r, Error{ErrorKind::Unreachable, 0, found.error().message});
        }
    }

    void findId(const Ref& r, const Biography& b) {
        if (hasId(b)) { findText(r, b); return; }
        if (r->cancel.cancelled()) { keep(r, b); return; }
        sources->lookUpArtistId(b.artistName, r->cancel, then<std::optional<std::string>>([r, b](State& s, const Id& mbid) {
            Biography more = b;
            if (mbid && mbid.value()) {
                s.say("MusicBrainz resolved MBID for " + b.artistName);
                more.mbid = mbid.value();
            }
            s.findText(r, more);
        }));
    }

    void findText(const Ref& r, const Biography& b) {
        if (b.hasBiography() || !hasId(b) || r->cancel.cancelled()) { keep(r, b); return; }
        sources->lookUpWikidataId(*b.mbid, r->cancel, then<std::optional<std::string>>([r, b](State& s, const Id& wikidata) {
            if (!wikidata || !wikidata.value() || r->cancel.cancelled()) { s.keep(r, b); return; }
            s.sources->wikipediaText(*wikidata.value(), r->cancel, s.then<std::string>([r, b](State& t, const Result<std::string>& text) {
                Biography more = b;
                if (text) {
                    t.say("Using Wikipedia biography for " + b.artistName);
                    more.biography = text.value();
                    more.source = BiographySource::Wikipedia;
                    more.language = "en";
                }
                t.keep(r, more);
            }));
        }));
    }

    // Also what a cancelled or failed request left incomplete.
    void keep(const Ref& r, const Biography& b) {
        store->keep(b, r->artist);
        finish(r, b);
    }

    static bool hasId(const Biography& b) { return b.mbid && !b.mbid->empty(); }
};

BiographyLookup::BiographyLookup(std::shared_ptr<ArtistSources> sources, std::shared_ptr<BiographyStore> store, std::shared_ptr<Executor> executor,
                                 std::shared_ptr<Log> log)
    : state_(std::make_shared<State>(std::move(sources), std::move(store), std::move(executor), std::move(log))) {}

BiographyLookup::~BiographyLookup() {
    state_->closed.cancel();
    cancel();
}

void BiographyLookup::start(const std::string& artist, bool renew, Done onMain) {
    auto request = std::make_shared<Request>(Request{artist, renew, {}, std::move(onMain)});
    if (artist.empty()) { state_->finish(request, Error{ErrorKind::NotFound, 0, "Artist name is required"}); return; }
    {
        const std::lock_guard l(mutex_);
        current_.cancel();
        current_ = request->cancel;
    }
    state_->lane->post([weak = std::weak_ptr(state_), request] { if (const auto state = weak.lock()) state->begin(request); });
}

void BiographyLookup::cancel() {
    const std::lock_guard l(mutex_);
    current_.cancel();
}
JL_COMPONENT_END
