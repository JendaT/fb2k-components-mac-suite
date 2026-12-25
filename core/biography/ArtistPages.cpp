#include "biography/ArtistPages.h"
#include "biography/ArtistGallery.h"
#include "biography/FactValues.h"
#include "biography/LastFmReply.h"
#include "biography/Names.h"
#include "common/Text.h"
#include <algorithm>
#include <array>
#include <map>
JL_COMPONENT_BEGIN(biography)
namespace {
using Shared = ArtistIdentity::Shared;
constexpr Millis kPatience{3000};                                  // for MusicBrainz, before names count
constexpr std::chrono::minutes kFirstRetry{1};                     // while the page is shown; twice as long each time
constexpr std::size_t kLongIntroduction = 300;                     // of Wikipedia, in UTF-16 units: a shorter one comes after Last.fm's text

// Links is only a step on the way to Wikipedia's text.
enum Part : std::size_t { LastFmPart, AudioDbPart, DeezerPart, FanartTvPart, LinksPart, WikipediaPart, kParts };
constexpr Part kByName[] = {LastFmPart, AudioDbPart, DeezerPart}, kById[] = {FanartTvPart, LinksPart, WikipediaPart};
constexpr Part kPictures[] = {FanartTvPart, AudioDbPart, DeezerPart};

FactKey keyOf(Part p, std::string artist) {
    using enum BiographySource;
    switch (p) {
        case LastFmPart: return {std::move(artist), LastFm, FactKind::Text, "en"};
        case AudioDbPart: return {std::move(artist), AudioDb, FactKind::Images};
        case DeezerPart: return {std::move(artist), Deezer, FactKind::Images};
        case FanartTvPart: return {std::move(artist), FanartTv, FactKind::Images};
        case LinksPart: return {std::move(artist), MusicBrainz, FactKind::Links};
        case WikipediaPart: return {std::move(artist), Wikipedia, FactKind::Text, "en"};
        case kParts: break;
    }
    return {};
}

// What a source has nothing for, or has another artist's.
bool isNone(const Error& e) { return e.code == static_cast<int>(Problem::NotFound) || e.code == static_cast<int>(Problem::OtherArtist); }

int rank(const ArtistText& t, const ArtistIdentity& who, Rules::TextFirst first) {
    if (t.severalArtists) return 5;
    if (t.source == BiographySource::LastFm) return first == Rules::TextFirst::LastFm ? 0 : 2;
    const bool isLong = text::prefixUtf16(t.text, kLongIntroduction).size() < t.text.size();
    if (who.certainty < Certainty::OnlyOne || !isLong) return 4;
    return first == Rules::TextFirst::Wikipedia ? 1 : 3;
}

std::string idOf(const ArtistQuery& q) {
    const ArtistQuery::Credit first = q.artists.empty() ? ArtistQuery::Credit{} : q.artists.front();
    return first.name + "\n" + first.mbid.value_or("") + "\n" + q.album + "\n" + q.releaseId.value_or("");
}
}

struct ArtistPages::Entry {
    struct Answer {
        enum class Step { Unused, Reading, Asking, Done, Failed } step = Step::Unused;
        FactKey key;                                               // changes with the artist: an answer to another key isn't for this
        std::optional<Fact> fact;                                  // the last one there was, also while it is renewed and after a failure
        bool waits() const { return step == Step::Reading || step == Step::Asking; }
        bool has() const { return fact && fact->found; }
    };
    std::string id;
    ArtistQuery query;
    std::map<std::uint64_t, std::shared_ptr<const Told>> told;
    CancelToken cancel;
    ArtistIdentity who;
    enum class Finding { Asking, Done, Failed } finding = Finding::Asking;
    bool patient = true;                                           // for the first three seconds
    std::array<Answer, kParts> answers;
    std::optional<Biography> old;                                  // version 1.1.0's
    TimerToken patience, retry;
    int retries = 0;
    std::optional<ArtistPage> page;                                // the last one told
};

struct ArtistPages::State : std::enable_shared_from_this<State> {
    using Ref = std::shared_ptr<Entry>;
    using Step = Entry::Answer::Step;
    using Finding = Entry::Finding;

    const std::shared_ptr<ArtistSources> sources;
    const std::shared_ptr<ArtistStore> store;
    const std::shared_ptr<Reachability> network;
    const std::shared_ptr<Executor> executor;
    const std::shared_ptr<Clock> clock;
    const std::shared_ptr<Log> log;
    const Rules rules;
    ArtistFinder finder;
    const std::shared_ptr<Lane> reading;                           // the database may keep one waiting
    std::map<std::string, Ref> entries;
    std::map<FactKey, MonoTime> failures;                          // when a source failed
    std::uint64_t lastListener = 0;
    TimerToken networkChange;

    State(std::shared_ptr<ArtistSources> s, std::shared_ptr<ArtistStore> k, std::shared_ptr<Reachability> n, std::shared_ptr<Executor> e, std::shared_ptr<Clock> c,
          std::shared_ptr<Log> l, Rules r)
        : sources(s), store(k), network(std::move(n)), executor(e), clock(c), log(l), rules(r), finder(s, k, e, c, l),
          reading(e->makeLane("com.foobar2000.biography.pages", Priority::UserInitiated)) {}

    // f(state, entry, value) on the main thread, if both are still there.
    template <class T, class F> std::function<void(T)> later(const Ref& entry, F f) {
        return [executor = executor, weak = weak_from_this(), weakEntry = std::weak_ptr(entry), f = std::move(f)](T value) {
            executor->postMain([weak, weakEntry, f, value = std::move(value)] {
                const auto self = weak.lock();
                const auto e = weakEntry.lock();
                if (self && e && !e->cancel.cancelled()) f(*self, e, value);
            });
        };
    }

    // ---- Who asks

    TimerToken show(const ArtistQuery& query, Told told) {
        const std::string id = idOf(query);
        Ref& entry = entries[id];
        const std::uint64_t listener = ++lastListener;
        if (!entry) {
            entry = std::make_shared<Entry>();
            entry->id = id;
            entry->query = query;
            begin(entry);
        } else {
            later<int>(entry, [listener](State&, const Ref& e, int) {
                const auto to = e->told.find(listener);
                if (to == e->told.end() || !e->page) return;
                const auto call = to->second;
                const ArtistPage page = *e->page;
                (*call)(page);
            })(0);
        }
        entry->told.emplace(listener, std::make_shared<const Told>(std::move(told)));
        return TimerToken([weak = weak_from_this(), weakEntry = std::weak_ptr(entry), listener] {
            const auto self = weak.lock();
            const auto e = weakEntry.lock();
            if (!e) return;
            e->told.erase(listener);
            if (!e->told.empty()) return;
            e->cancel.cancel();
            e->patience.reset();
            e->retry.reset();
            if (self) self->entries.erase(e->id);
        });
    }

    void begin(const Ref& e) {
        const std::string name = e->query.artists.empty() ? std::string() : e->query.artists.front().name;
        e->who.name = name;
        if (isNobody(name)) {
            e->finding = Finding::Done;
            later<int>(e, [](State& s, const Ref& entry, int) { s.tell(entry); })(0);
            return;
        }
        e->patience = executor->after(kPatience, [weak = weak_from_this(), weakEntry = std::weak_ptr(e)] {
            const auto self = weak.lock();
            const auto entry = weakEntry.lock();
            if (!self || !entry) return;
            entry->patient = false;
            self->tell(entry);
        });
        read(e, kByName, artistKey(name));
        reading->post([store = store, name, answer = later<std::optional<Biography>>(e, [](State& s, const Ref& entry, const std::optional<Biography>& old) {
            entry->old = old;
            s.tell(entry);
        })] { answer(store->oldBiography(name)); });
        find(e, rules.keepFor);
    }

    // ---- Who it is

    void find(const Ref& e, std::chrono::hours keepFor) {
        e->finding = Finding::Asking;
        struct Found { Result<ArtistIdentity> who; bool last; };
        const auto answer = later<std::shared_ptr<const Found>>(e, [](State& s, const Ref& entry, const std::shared_ptr<const Found>& f) { s.found(entry, f->who, f->last); });
        finder.find(e->query, keepFor, e->cancel, [answer](const Result<ArtistIdentity>& who, bool last) { answer(std::make_shared<const Found>(Found{who, last})); });
    }

    void found(const Ref& e, const Result<ArtistIdentity>& who, bool last) {
        if (who) {
            // What is known of the name stays while it is looked at again.
            const Shared before = e->who.shared;
            e->who = who.value();
            if (e->who.shared == Shared::Unknown && !last) e->who.shared = before;
            read(e, kByName, artistKey(e->who.name));
            if (e->who.mbid) read(e, kById, e->who.key());
            else for (const Part p : kById) e->answers[p] = {};
        }
        if (last) e->finding = who ? Finding::Done : Finding::Failed;
        tell(e);
    }

    // ---- What the sources say

    bool isWanted(Part p) const {
        switch (p) {
            case LastFmPart: return rules.textFromLastFm;
            case LinksPart: case WikipediaPart: return rules.textFromWikipedia;
            case FanartTvPart: return rules.pictures && rules.picturesFromFanartTv;
            case AudioDbPart: return rules.pictures && rules.picturesFromAudioDb;
            case DeezerPart: return rules.pictures && rules.picturesFromDeezer;
            case kParts: break;
        }
        return false;
    }

    // Takes what is kept under this key and asks for the rest. Does nothing if that is under way.
    void read(const Ref& e, std::span<const Part> parts, const std::string& key) {
        bool any = false;
        for (const Part p : parts) {
            Entry::Answer& a = e->answers[p];
            if (!isWanted(p) || (a.step != Step::Unused && a.key.artist == key)) continue;
            a = {.step = Step::Reading, .key = keyOf(p, key), .fact = {}};
            any = true;
        }
        if (!any) return;
        using Facts = std::vector<std::pair<FactKey, Fact>>;
        reading->post([store = store, key, answer = later<Facts>(e, [parts, key](State& s, const Ref& entry, const Facts& facts) {
            for (const Part p : parts) {
                Entry::Answer& a = entry->answers[p];
                if (a.step != Step::Reading || a.key.artist != key) continue;
                for (const auto& [its, fact] : facts) if (its == a.key) a.fact = fact;
            }
            for (const Part p : parts) if (entry->answers[p].step == Step::Reading && entry->answers[p].key.artist == key) s.askIfOld(entry, p);
            s.tell(entry);
        })] { answer(store->facts(key)); });
    }

    void askIfOld(const Ref& e, Part p) {
        Entry::Answer& a = e->answers[p];
        if (a.fact && clock->wall() - a.fact->checkedAt <= rules.keepFor) { settle(e, p, Step::Done); return; }
        if (p == LinksPart) {                                      // only for Wikipedia, which asks for them
            a.step = Step::Unused;
            return;
        }
        const auto failure = failures.find(a.key);
        if (failure != failures.end() && clock->continuous() - failure->second < kAskAgainAfter) { settle(e, p, Step::Failed); return; }
        ask(e, p);
    }

    void ask(const Ref& e, Part p) {
        Entry::Answer& a = e->answers[p];
        a.step = Step::Asking;
        const std::string& name = e->who.name;
        const std::string id = e->who.mbid.value_or("");
        using Images = std::vector<ArtistImage>;
        switch (p) {
            case LastFmPart:
                sources->lastFmBiography(name, e->cancel, answerTo<Biography>(e, p, [](const Biography& b) {
                    const LastFmFact fact = lastFmFact(b);
                    return fact.text.empty() && fact.tags.empty() && fact.similar.empty() ? Json() : write(fact);
                }));
                break;
            case AudioDbPart:
                sources->imagesFromAudioDb(name, e->cancel, answerTo<NamedImages>(e, p, [](const NamedImages& i) {
                    return i.images.empty() ? Json() : write(ImagesFact{i.images, i.mbid});
                }));
                break;
            case DeezerPart: sources->imagesFromDeezer(name, e->cancel, answerTo<Images>(e, p, imagesValue)); break;
            case FanartTvPart: sources->imagesFromFanartTv(id, e->cancel, answerTo<Images>(e, p, imagesValue)); break;
            case LinksPart:
                sources->lookUpWikidataId(id, e->cancel, answerTo<std::optional<std::string>>(e, p, [](const std::optional<std::string>& wikidata) {
                    if (!wikidata) return Json();
                    Json out = Json::object();
                    out.set("wikidata", Json::string(*wikidata));
                    return out;
                }));
                break;
            case WikipediaPart: {
                Entry::Answer& links = e->answers[LinksPart];
                if (links.step == Step::Done) askWikipedia(e);
                else if (!links.waits()) ask(e, LinksPart);        // which goes on here
                break;
            }
            case kParts: break;
        }
    }

    void askWikipedia(const Ref& e) {
        const Entry::Answer& links = e->answers[LinksPart];
        if (!links.has()) { answered(e, WikipediaPart, e->answers[WikipediaPart].key, Json()); return; }
        sources->wikipediaText(links.fact->value.stringOr("wikidata"), e->cancel, answerTo<std::string>(e, WikipediaPart, [](const std::string& text) {
            return write(TextFact{.text = text, .credit = {.licence = "CC BY-SA 4.0", .shortened = true}});
        }));
    }

    static Json imagesValue(const std::vector<ArtistImage>& images) { return images.empty() ? Json() : write(ImagesFact{images, {}}); }

    // valueOf gives what is kept of an answer, null if the source has nothing.
    template <class T, class F> std::function<void(Result<T>)> answerTo(const Ref& e, Part p, F valueOf) {
        return later<Result<T>>(e, [p, key = e->answers[p].key, valueOf = std::move(valueOf)](State& s, const Ref& entry, const Result<T>& answer) {
            if (answer) s.answered(entry, p, key, valueOf(answer.value()));
            else if (isNone(answer.error())) s.answered(entry, p, key, Json());
            else if (answer.error().kind != ErrorKind::Cancelled) s.failed(entry, p, key);
        });
    }

    void answered(const Ref& e, Part p, const FactKey& key, Json value) {
        Fact fact{.found = !value.isNull(), .value = std::move(value), .checkedAt = clock->wall()};
        failures.erase(key);
        store->keep(key, fact);
        Entry::Answer& a = e->answers[p];
        if (a.key != key) return;                                  // the artist turned out to be another one
        a.fact = std::move(fact);
        settle(e, p, Step::Done);
        tell(e);
    }

    void failed(const Ref& e, Part p, const FactKey& key) {
        failures[key] = clock->continuous();
        if (e->answers[p].key != key) return;
        settle(e, p, Step::Failed);
        tell(e);
    }

    void settle(const Ref& e, Part p, Step step) {
        e->answers[p].step = step;
        if (p != LinksPart || e->answers[WikipediaPart].step != Step::Asking) return;
        if (step == Step::Done) { askWikipedia(e); return; }
        failures[e->answers[WikipediaPart].key] = clock->continuous();
        settle(e, WikipediaPart, Step::Failed);
    }

    // ---- Once more

    void refresh(const std::string& artistKey) {
        for (const auto& [id, e] : entries) {
            if (e->who.key() != artistKey || isNobody(e->who.name)) continue;
            for (std::size_t p = 0; p < kParts; ++p) {
                Entry::Answer& a = e->answers[p];
                if (p == LinksPart) { if (!a.waits()) a.step = Step::Unused; continue; }   // asked for again by Wikipedia's
                if (a.step == Step::Done || a.step == Step::Failed) ask(e, static_cast<Part>(p));
            }
            finder.forgetFailures();
            if (e->finding != Finding::Asking) find(e, std::chrono::hours(0));
            e->retries = 0;
            later<int>(e, [](State& s, const Ref& entry, int) { s.tell(entry); })(0);
        }
    }

    void askFailedAgain(const Ref& e) {
        for (std::size_t p = 0; p < kParts; ++p)
            if (p != LinksPart && e->answers[p].step == Step::Failed) ask(e, static_cast<Part>(p));
        if (e->finding == Finding::Failed) {
            finder.forgetFailures();
            find(e, rules.keepFor);
        }
        tell(e);
    }

    void networkChanged() {
        if (!network->online()) return;
        failures.clear();
        finder.forgetFailures();
        const auto all = entries;                                  // a panel that is told may go
        for (const auto& [id, e] : all) if (!e->cancel.cancelled()) { e->retries = 0; askFailedAgain(e); }
    }

    // ---- The page

    void tell(const Ref& e) {
        ArtistPage page = compose(*e);
        planRetry(e);
        if (e->page == page) return;
        e->page = page;
        const auto all = e->told;
        for (const auto& [listener, told] : all) if (e->told.contains(listener)) (*told)(page);
    }

    void planRetry(const Ref& e) {
        const bool waits = e->finding == Finding::Asking || std::ranges::any_of(e->answers, [](const Entry::Answer& a) { return a.waits(); });
        const bool failed = e->finding == Finding::Failed || std::ranges::any_of(e->answers, [](const Entry::Answer& a) { return a.step == Step::Failed; });
        if (waits || !failed) { e->retry.reset(); return; }
        if (e->retry || !network->online()) return;                // networkChanged() does it then
        const auto wait = std::min<std::chrono::minutes>(kFirstRetry * (1 << std::min(e->retries++, 4)), kAskAgainAfter);
        e->retry = executor->after(wait, [weak = weak_from_this(), weakEntry = std::weak_ptr(e)] {
            const auto self = weak.lock();
            const auto entry = weakEntry.lock();
            if (!self || !entry) return;
            entry->retry.reset();
            self->askFailedAgain(entry);
        });
    }

    // What the sources that are asked by name may show.
    enum class Names { Wait, Free, LastResort, Marked };
    Names names(const Entry& e) const {
        if (e.who.shared == Shared::Yes) return Names::LastResort;
        const bool isKnown = e.who.shared == Shared::No;
        if (!isKnown && e.finding == Finding::Asking && e.patient) return Names::Wait;
        if (const Entry::Answer& a = e.answers[LastFmPart]; a.has()) {
            const LastFmFact fact = readLastFmFact(a.fact->value);
            if (mixesArtists(fact.text) && (isKnown || matchNames(fact.name, e.who.name) >= NameMatch::Folded)) return Names::LastResort;
        }
        return isKnown ? Names::Free : Names::Marked;
    }

    ArtistPage compose(const Entry& e) const {
        ArtistPage page{.who = e.who};
        const Names byName = names(e);
        const auto isOld = [&](const Entry::Answer& a) { return a.fact && a.step == Step::Failed && clock->wall() - a.fact->checkedAt > rules.keepFor; };
        const bool isNearMiss = e.who.isNearMiss();                // then what came by the ID is no surer than a name
        // What is asked for only once it is known who it is.
        const bool noIdYet = e.finding == Finding::Asking && !e.who.mbid;

        // Texts
        const Entry::Answer& wikipedia = e.answers[WikipediaPart];
        const Entry::Answer& lastFm = e.answers[LastFmPart];
        if (wikipedia.has()) {
            TextFact fact = readTextFact(wikipedia.fact->value);
            page.texts.push_back({.source = BiographySource::Wikipedia, .language = wikipedia.key.language, .text = std::move(fact.text),
                                  .credit = std::move(fact.credit), .nameOnly = isNearMiss});
        }
        LastFmFact fromLastFm;
        if (lastFm.has() && byName != Names::Wait) {
            fromLastFm = readLastFmFact(lastFm.fact->value);
            if (byName == Names::Marked && matchNames(fromLastFm.name, e.who.name) < NameMatch::Folded) fromLastFm = {};
            if (!fromLastFm.text.empty())
                page.texts.push_back({.source = BiographySource::LastFm, .language = lastFm.key.language, .text = fromLastFm.text,
                                      .severalArtists = byName == Names::LastResort, .nameOnly = byName == Names::Marked});
        }
        std::ranges::stable_sort(page.texts, {}, [&](const ArtistText& t) { return rank(t, e.who, rules.textFirst); });
        page.textPending = wikipedia.waits() || lastFm.waits() || (noIdYet && rules.textFromWikipedia) || (lastFm.has() && byName == Names::Wait);
        if (!page.texts.empty()) {
            const Entry::Answer& shown = page.texts.front().source == BiographySource::LastFm ? lastFm : wikipedia;
            if (isOld(shown)) page.savedAt = shown.fact->checkedAt;
        } else if (!page.textPending) {
            addOld(page, e, byName);
        }
        const bool isLastFmShown = !page.texts.empty() && page.texts.front().source == BiographySource::LastFm;
        if (byName != Names::LastResort || isLastFmShown) {
            if (rules.tags) page.tags = fromLastFm.tags;
            if (rules.similar) page.similar = fromLastFm.similar;
        }

        // Pictures. Those by name wait for Last.fm for a moment too: it may say that several artists share the name.
        const bool holds = byName == Names::Wait || (byName != Names::LastResort && e.patient && lastFm.waits() && !lastFm.fact);
        const auto add = [&](Part p) {
            const Entry::Answer& a = e.answers[p];
            if (!a.has()) return;
            const ImagesFact fact = readImagesFact(a.fact->value, a.key.source);
            if (fact.mbid && e.who.mbid && *fact.mbid != *e.who.mbid) return;   // another artist's
            addImages(page.images, fact.images);
        };
        add(FanartTvPart);
        page.imagesNameOnly = isNearMiss && !page.images.empty();
        if (!holds && (byName == Names::Free || (byName == Names::Marked && page.images.empty()))) {
            add(AudioDbPart);
            add(DeezerPart);
            page.imagesNameOnly = page.imagesNameOnly || (byName == Names::Marked && !page.images.empty());
        }
        sortByPreference(page.images);
        page.imagesPending = e.answers[FanartTvPart].waits() || (noIdYet && isWanted(FanartTvPart));
        for (const Part p : {AudioDbPart, DeezerPart})
            page.imagesPending = page.imagesPending || (byName != Names::LastResort && e.answers[p].waits()) || (holds && e.answers[p].has());
        if (page.texts.empty() && !page.savedAt)
            for (const Part p : kPictures)
                if (!page.images.empty() && page.images.front().source == e.answers[p].key.source && isOld(e.answers[p])) page.savedAt = e.answers[p].fact->checkedAt;

        bool failed = e.finding == Finding::Failed;
        for (std::size_t p = 0; p < kParts; ++p)
            failed = failed || (e.answers[p].step == Step::Failed && !(byName == Names::LastResort && (p == AudioDbPart || p == DeezerPart)));
        page.textFailed = lastFm.step == Step::Failed || wikipedia.step == Step::Failed || (e.finding == Finding::Failed && !e.who.mbid && rules.textFromWikipedia);
        if (failed) page.trouble = network->online() ? ArtistPage::Trouble::Busy : ArtistPage::Trouble::Offline;
        return page;
    }

    // Version 1.1.0's text, once nothing else can be had. What Last.fm said is under the same rule as ever; Wikipedia's came by an ID.
    void addOld(ArtistPage& page, const Entry& e, Names byName) const {
        if (!e.old || !e.old->hasBiography()) return;
        const bool isWikipedia = e.old->source == BiographySource::Wikipedia;
        if (!(isWikipedia ? rules.textFromWikipedia : rules.textFromLastFm)) return;
        if (isWikipedia && e.who.mbid && e.old->mbid && text::lower(*e.old->mbid) != *e.who.mbid) return;
        const LastFmFact fact = lastFmFact(*e.old);
        if (!isWikipedia && byName == Names::Marked && matchNames(fact.name, e.who.name) < NameMatch::Folded) return;
        page.texts.push_back({.source = isWikipedia ? BiographySource::Wikipedia : BiographySource::LastFm, .language = e.old->language.value_or("en"), .text = fact.text,
                              .severalArtists = !isWikipedia && (byName == Names::LastResort || mixesArtists(fact.text)),
                              .nameOnly = byName == Names::Marked || (isWikipedia && e.who.isNearMiss())});
        page.savedAt = e.old->fetchedAt;
    }
};

ArtistPages::ArtistPages(std::shared_ptr<ArtistSources> sources, std::shared_ptr<ArtistStore> store, std::shared_ptr<Reachability> network, std::shared_ptr<Executor> executor,
                         std::shared_ptr<Clock> clock, std::shared_ptr<Log> log, Rules rules)
    : state_(std::make_shared<State>(std::move(sources), std::move(store), std::move(network), std::move(executor), std::move(clock), std::move(log), rules)) {
    state_->store->endLastFm(state_->clock->wall() - kLastFmKept);
    state_->networkChange = state_->network->onChange([weak = std::weak_ptr(state_)] { if (const auto state = weak.lock()) state->networkChanged(); });
}

ArtistPages::~ArtistPages() {
    state_->networkChange.reset();
    for (const auto& [id, e] : state_->entries) e->cancel.cancel();
}

TimerToken ArtistPages::show(const ArtistQuery& query, Told told) { return state_->show(query, std::move(told)); }
void ArtistPages::refresh(const std::string& artistKey) { state_->refresh(artistKey); }
JL_COMPONENT_END
