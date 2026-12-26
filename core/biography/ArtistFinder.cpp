#include "biography/ArtistFinder.h"
#include "biography/MusicBrainzReply.h"
#include "biography/Names.h"
#include "common/Text.h"
#include <algorithm>
#include <map>
JL_COMPONENT_BEGIN(biography)
namespace {
using Shared = ArtistIdentity::Shared;
constexpr int kMostParts = 3;                                      // of a credit within a credit

bool isSaid(const std::optional<std::string>& id) { return id && isMusicBrainzId(*id); }
bool sameName(const Namesake& n, const std::string& name) { return matchNames(n.name, name) >= NameMatch::Folded; }

// Only what MusicBrainz can answer another time. An ID it doesn't know is an answer.
bool isAnswer(const Error& e) { return e.kind == ErrorKind::NotFound; }
}

struct ArtistFinder::Request {
    std::string name, key, album, albumKey;
    std::optional<std::string> mbid, releaseId;
    std::chrono::hours keepFor{};
    CancelToken cancel;
    Found found;
    ArtistChoices::Choice::Kind choice = ArtistChoices::Choice::Kind::NotMade;
};

// All of it runs on the lane.
struct ArtistFinder::State : std::enable_shared_from_this<State> {
    using Ref = std::shared_ptr<const Request>;
    using People = std::vector<Namesake>;
    struct Failure { MonoTime at{}; Error why; };

    const std::shared_ptr<ArtistSources> sources;
    const std::shared_ptr<ArtistStore> store;
    const std::shared_ptr<Clock> clock;
    const std::shared_ptr<Log> log;
    const std::shared_ptr<Lane> lane;
    std::map<std::string, Failure> failures;                       // by the name's key

    State(std::shared_ptr<ArtistSources> s, std::shared_ptr<ArtistStore> k, Executor& e, std::shared_ptr<Clock> c, std::shared_ptr<Log> l)
        : sources(std::move(s)), store(std::move(k)), clock(std::move(c)), log(std::move(l)), lane(e.makeLane("com.foobar2000.biography.finder", Priority::Utility)) {}

    void say(const Ref& r, const std::string& what) const { log->line("[Biography] " + r->name + ": " + what); }

    // For MusicBrainz's answers. The state isn't locked in their callbacks, where the network's client mustn't end.
    template <class Next> std::function<void(Result<People>)> then(const Ref& r, Next next) {
        return [lane = lane, weak = weak_from_this(), r, next = std::move(next)](Result<People> answer) {
            lane->post([weak, r, next, answer = std::move(answer)] {
                const auto self = weak.lock();
                if (!self) return;
                if (!answer && !isAnswer(answer.error()) && answer.error().kind != ErrorKind::Cancelled) self->failures[r->key] = {self->clock->continuous(), answer.error()};
                next(*self, answer);
            });
        };
    }

    // ---- 1 to 3

    void begin(const Ref& r) {
        if (r->cancel.cancelled()) return;
        if (isNobody(r->name)) { r->found(Error{ErrorKind::NotFound, 0, "Nobody's name"}, true); return; }
        if (r->choice == ArtistChoices::Choice::Kind::NameOnly) {
            r->found(ArtistIdentity{.name = r->name, .mbid = {}, .shared = Shared::No}, true);
            return;
        }
        if (r->mbid) {
            askShared(r, {.name = r->name, .mbid = r->mbid, .certainty = r->choice == ArtistChoices::Choice::Kind::Artist ? Certainty::Chosen : Certainty::Tag});
            return;
        }
        const auto kept = keptOf(r);
        if (kept) {
            const bool sure = kept->certainty >= Certainty::OnlyOne;
            if (r->keepFor.count() > 0 && (sure || isFresh(r, *kept))) { askShared(r, *kept); return; }
            r->found(*kept, false);
        }
        if (failedLately(r, kept.has_value())) return;
        if (!r->releaseId) { askName(r, r->name, 1); return; }
        sources->artistsOnRelease(*r->releaseId, r->cancel, then(r, [r](State& s, const Result<People>& all) {
            if (!all && !isAnswer(all.error())) { r->found(all.error(), true); return; }
            if (all)
                for (const Namesake& n : all.value())
                    if (sameName(n, r->name)) { s.byRelease(r, n); return; }
            s.askName(r, r->name, 1);
        }));
    }

    // Tells the error of the last ten minutes. If nothing was told yet, and it was only the album that couldn't be asked for,
    // there is a guess.
    bool failedLately(const Ref& r, bool isTold) {
        const auto failure = failures.find(r->key);
        if (failure == failures.end()) return false;
        if (r->keepFor.count() > 0 && clock->continuous() - failure->second.at < kAskAgainAfter) {
            const auto guess = isTold ? std::nullopt : store->identity(r->key, {});
            r->found(guess && guess->mbid ? Result<ArtistIdentity>(*guess) : failure->second.why, true);
            return true;
        }
        failures.erase(failure);
        return false;
    }

    bool isFresh(const Ref& r, const ArtistIdentity& who) const { return clock->wall() - who.foundAt <= r->keepFor; }

    // What was found for another album is no answer, but that nobody else has the name is one for all.
    std::optional<ArtistIdentity> keptOf(const Ref& r) const {
        auto kept = store->identity(r->key, r->albumKey);
        if (kept || r->albumKey.empty()) return kept;
        kept = store->identity(r->key, {});
        return kept && kept->shared == Shared::No ? kept : std::nullopt;
    }

    void byRelease(const Ref& r, const Namesake& n) {
        say(r, "by the release, " + n.mbid);
        ArtistIdentity who{.name = r->name, .mbid = n.mbid, .certainty = Certainty::Release, .foundAt = clock->wall()};
        keepForAlbum(r, who);
        askShared(r, std::move(who));
    }

    void keepForAlbum(const Ref& r, const ArtistIdentity& who) const { if (!r->albumKey.empty()) store->keepIdentity(r->key, r->albumKey, who); }

    // Who it is is known. Whether others have the name decides only what the sources that are asked by name may show.
    void askShared(const Ref& r, ArtistIdentity who) {
        if (who.shared != Shared::Unknown) { r->found(who, true); return; }
        r->found(who, false);
        const auto general = store->identity(r->key, {});
        if (r->keepFor.count() > 0 && general && general->shared != Shared::Unknown && isFresh(r, *general)) { tellShared(r, who, general->namesakes, general->mbid); return; }
        if (failedLately(r, true)) return;
        sources->namesakes(r->name, r->cancel, then(r, [r, who = std::move(who)](State& s, const Result<People>& all) {
            if (!all && !isAnswer(all.error())) { r->found(all.error(), true); return; }
            const ArtistIdentity one = s.keepGeneral(r->key, r->name, all ? all.value() : People());
            s.tellShared(r, who, one.namesakes, one.mbid);
        }));
    }

    // only: the one artist that is known if there aren't several.
    void tellShared(const Ref& r, ArtistIdentity who, const People& namesakes, const std::optional<std::string>& only) {
        who.shared = namesakes.size() > 1 || (only && who.mbid && *only != *who.mbid) ? Shared::Yes : Shared::No;
        who.namesakes = namesakes;
        if (who.certainty == Certainty::Release) keepForAlbum(r, who);
        r->found(who, true);
    }

    // ---- 4 and 5

    // name: the whole credit, or its first part.
    void askName(const Ref& r, const std::string& name, int depth) {
        sources->namesakes(name, r->cancel, then(r, [r, name, depth](State& s, const Result<People>& all) {
            if (!all && !isAnswer(all.error())) { r->found(all.error(), true); return; }
            if (all && !all.value().empty()) { s.choose(r, name, all.value()); return; }
            const auto parts = creditParts(name);
            if (parts.size() > 1 && depth < kMostParts && !isNobody(parts.front())) { s.askName(r, parts.front(), depth + 1); return; }
            s.say(r, "MusicBrainz knows nobody of that name");
            r->found(s.keepGeneral(r->key, r->name, {}), true);
        }));
    }

    void choose(const Ref& r, const std::string& name, const People& all) {
        const ArtistIdentity general = keepGeneral(r->key, name, all);
        if (all.size() == 1 || r->album.empty()) {
            say(r, all.size() == 1 ? "one artist, " + *general.mbid : "one of " + std::to_string(all.size()) + ", " + *general.mbid);
            r->found(general, true);
            return;
        }
        sources->artistsByAlbum(name, r->album, r->cancel, then(r, [r, general](State& s, const Result<People>& found) {
            if (!found) { r->found(found.error().kind == ErrorKind::Cancelled ? Result<ArtistIdentity>(found.error()) : general, true); return; }
            const Namesake* only = nullptr;
            bool several = false;
            for (const Namesake& n : general.namesakes) {
                if (std::ranges::none_of(found.value(), [&](const Namesake& f) { return f.mbid == n.mbid; })) continue;
                several = several || only;
                only = &n;
            }
            ArtistIdentity who = general;
            if (only && !several) {
                who.mbid = only->mbid;
                who.certainty = Certainty::Release;
                if (only->nearly) who.name = only->name;           // the album says that it is this one
            }
            s.say(r, (who.certainty == Certainty::Release ? "by the album, " : "the album doesn't tell, ") + *who.mbid);
            s.store->keepIdentity(r->key, r->albumKey, who);
            r->found(who, true);
        }));
    }

    // Who has the name, whatever the album.
    ArtistIdentity keepGeneral(const std::string& key, const std::string& name, People all) {
        std::ranges::stable_sort(all, std::greater(), [&](const Namesake& n) { return matchNames(n.name, name); });
        ArtistIdentity who{.name = name, .mbid = {}, .certainty = Certainty::NameOnly, .shared = all.size() > 1 ? Shared::Yes : Shared::No, .foundAt = clock->wall()};
        if (!all.empty()) {
            const Namesake& best = all.front();
            who.mbid = best.mbid;
            who.certainty = all.size() > 1 || best.nearly ? Certainty::Guess : Certainty::OnlyOne;
            if (!best.nearly && matchNames(best.name, name) != NameMatch::None) who.name = best.name;   // else as asked for, which may be an alias
        }
        if (all.size() > 1) who.namesakes = std::move(all);
        store->keepIdentity(key, {}, who);
        return who;
    }
};

ArtistFinder::ArtistFinder(std::shared_ptr<ArtistSources> sources, std::shared_ptr<ArtistStore> store, std::shared_ptr<Executor> executor,
                           std::shared_ptr<Clock> clock, std::shared_ptr<Log> log)
    : state_(std::make_shared<State>(std::move(sources), std::move(store), *executor, std::move(clock), std::move(log))) {}

void ArtistFinder::find(const ArtistQuery& query, std::chrono::hours keepFor, const CancelToken& cancel, Found found, const ArtistChoices::Choice& choice) {
    auto r = std::make_shared<Request>();
    if (!query.artists.empty()) {
        const ArtistQuery::Credit& first = query.artists.front();
        r->name = std::string(text::trim(first.name));
        if (isSaid(first.mbid)) r->mbid = text::lower(*first.mbid);
    }
    if (choice.kind != ArtistChoices::Choice::Kind::NotMade) {
        // One of a longer credit has a name of its own. Else a name that isn't like the one in the tags is one that this is an alias of.
        if (matchNames(choice.artist.name, r->name) != NameMatch::None || creditParts(r->name).size() > 1) r->name = choice.artist.name;
        r->mbid = choice.kind == ArtistChoices::Choice::Kind::Artist ? std::optional(choice.artist.mbid) : std::nullopt;
        r->choice = choice.kind;
    }
    r->key = nameKey(r->name);
    r->album = std::string(text::trim(query.album));
    r->albumKey = nameKey(r->album);
    if (isSaid(query.releaseId)) r->releaseId = text::lower(*query.releaseId);
    r->keepFor = keepFor;
    r->cancel = cancel;
    r->found = std::move(found);
    state_->lane->post([weak = std::weak_ptr(state_), r] { if (const auto state = weak.lock()) state->begin(r); });
}

void ArtistFinder::forgetFailures() {
    state_->lane->post([weak = std::weak_ptr(state_)] { if (const auto state = weak.lock()) state->failures.clear(); });
}
JL_COMPONENT_END
