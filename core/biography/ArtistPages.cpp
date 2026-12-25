#include "biography/ArtistPages.h"
#include "biography/ArtistGallery.h"
#include "biography/FactValues.h"
#include "biography/LastFmReply.h"
#include "biography/Names.h"
#include "biography/TextChoice.h"
#include "common/Text.h"
#include "common/Url.h"
#include <algorithm>
#include <array>
#include <iterator>
#include <map>
JL_COMPONENT_BEGIN(biography)
namespace {
using Shared = ArtistIdentity::Shared;
constexpr Millis kPatience{3000};                                  // for MusicBrainz, before names count
constexpr std::chrono::minutes kFirstRetry{1};                     // while the page is shown; twice as long each time

// What is asked, each with an answer of its own. MusicBrainz's links lead to Wikidata's entry, and that to Wikipedia and Commons.
enum Part : std::size_t { LastFmPart, AudioDbNamePart, DeezerNamePart, AudioDbPart, DeezerPart, FanartTvPart, LinksPart, WikidataPart, WikipediaPart, CommonsPart, kParts };
const std::vector<Part> kByName = {LastFmPart, AudioDbNamePart, DeezerNamePart};
const std::vector<Part> kById = {AudioDbPart, DeezerPart, FanartTvPart, LinksPart, WikidataPart, WikipediaPart, CommonsPart};

FactKey keyOf(Part p, std::string artist, const Rules& rules) {
    using enum BiographySource;
    switch (p) {
        case LastFmPart: return {std::move(artist), LastFm, FactKind::Text, "en"};
        case AudioDbNamePart: case AudioDbPart: return {std::move(artist), AudioDb, FactKind::Images};   // with its texts
        case DeezerNamePart: case DeezerPart: return {std::move(artist), Deezer, FactKind::Images};
        case FanartTvPart: return {std::move(artist), FanartTv, FactKind::Images};
        case LinksPart: return {std::move(artist), MusicBrainz, FactKind::Links};
        case WikidataPart: return {std::move(artist), Wikipedia, FactKind::Links};
        case WikipediaPart: return {std::move(artist), Wikipedia, FactKind::Text, text::join(rules.languages, ",")};   // others may choose another article
        case CommonsPart: return {std::move(artist), WikimediaCommons, FactKind::Images};
        case kParts: break;
    }
    return {};
}

// What a source has nothing for, or has another artist's.
bool isNone(const Error& e) { return e.code == static_cast<int>(Problem::NotFound) || e.code == static_cast<int>(Problem::OtherArtist); }
}

ArtistPage withTextOf(ArtistPage page, BiographySource source) {
    const auto found = std::ranges::find(page.texts, source, &ArtistText::source);
    if (found == page.texts.end() || found == page.texts.begin()) return page;
    std::rotate(page.texts.begin(), found, found + 1);
    page.savedAt = page.texts.front().savedAt;
    return page;
}

struct ArtistPages::Entry {
    struct Answer {
        // Due: it is asked as soon as what it depends on is known. Done without a fact: there was nothing to ask for.
        enum class Step { Unused, Reading, Due, Asking, Done, Failed } step = Step::Unused;
        FactKey key;                                               // changes with the artist: an answer to another key isn't for this
        std::optional<Fact> fact;                                  // the last one there was, also while it is renewed and after a failure
        bool waits() const { return step == Step::Reading || step == Step::Due || step == Step::Asking; }
        bool has() const { return fact && fact->found; }
    };
    std::string id;
    ArtistQuery query;
    std::map<std::uint64_t, std::shared_ptr<const Told>> told;
    CancelToken cancel;
    ArtistIdentity who;
    enum class Finding { Asking, Done, Failed } finding = Finding::Asking;
    bool patient = true;                                           // for the first three seconds
    ArtistChoices::Choice choice;
    int search = 0;                                                // what an earlier one finds doesn't count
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
    const std::shared_ptr<ArtistChoices> choices;
    const std::shared_ptr<Reachability> network;
    const std::shared_ptr<Executor> executor;
    const std::shared_ptr<Clock> clock;
    const std::shared_ptr<Log> log;
    Rules rules;
    ArtistFinder finder;
    const std::shared_ptr<Lane> reading;                           // the database may keep one waiting
    std::map<std::string, Ref> entries;
    std::map<FactKey, MonoTime> failures;                          // when a source failed
    std::uint64_t lastListener = 0;
    TimerToken networkChange;

    State(std::shared_ptr<ArtistSources> s, std::shared_ptr<ArtistStore> k, std::shared_ptr<ArtistChoices> h, std::shared_ptr<Reachability> n, std::shared_ptr<Executor> e,
          std::shared_ptr<Clock> c, std::shared_ptr<Log> l, Rules r)
        : sources(s), store(k), choices(std::move(h)), network(std::move(n)), executor(e), clock(c), log(l), rules(r), finder(s, k, e, c, l),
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
        const std::string id = query.lookupKey();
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

    static std::string nameOf(const Entry& e) { return e.query.artists.empty() ? std::string() : e.query.artists.front().name; }
    ArtistChoices::Choice choiceFor(const Entry& e) const { return choices->chosen(nameKey(nameOf(e)), nameKey(e.query.album)); }

    void begin(const Ref& e) {
        const std::string name = nameOf(*e);
        e->who = {.name = name, .mbid = {}};
        e->choice = choiceFor(*e);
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
        readByName(e);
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
        const auto answer = later<std::shared_ptr<const Found>>(e, [search = ++e->search](State& s, const Ref& entry, const std::shared_ptr<const Found>& f) {
            if (entry->search == search) s.found(entry, f->who, f->last);
        });
        finder.find(e->query, keepFor, e->cancel, [answer](const Result<ArtistIdentity>& who, bool last) { answer(std::make_shared<const Found>(Found{who, last})); }, e->choice);
    }

    void found(const Ref& e, const Result<ArtistIdentity>& who, bool last) {
        if (who) {
            // What is known of the name stays while it is looked at again.
            const Shared before = e->who.shared;
            e->who = who.value();
            if (e->who.shared == Shared::Unknown && !last) e->who.shared = before;
            if (e->who.mbid && e->who.certainty >= Certainty::OnlyOne)
                for (const std::string& name : {nameOf(*e), e->who.name}) (void)choices->adopt(nameKey(name), *e->who.mbid);
            readByName(e);
            if (e->who.mbid) read(e, kById, e->who.key());
            else for (const Part p : kById) e->answers[p] = {};
        }
        if (last) e->finding = who ? Finding::Done : Finding::Failed;
        tell(e);
    }

    // ---- What the sources say

    bool isWanted(Part p) const {
        const bool audioDbImages = rules.pictures && rules.picturesFromAudioDb, commons = rules.pictures && rules.picturesFromCommons;
        switch (p) {
            case LastFmPart: return rules.textFromLastFm;
            case AudioDbNamePart: return audioDbImages;            // a text by the name alone isn't used
            case AudioDbPart: return audioDbImages || rules.textFromAudioDb;
            case DeezerNamePart: case DeezerPart: return rules.pictures && rules.picturesFromDeezer;
            case FanartTvPart: return rules.pictures && rules.picturesFromFanartTv;
            case LinksPart: return true;
            case WikidataPart: return rules.textFromWikipedia || commons;
            case WikipediaPart: return rules.textFromWikipedia;
            case CommonsPart: return commons;
            case kParts: break;
        }
        return false;
    }

    static ArtistLinks linksOf(const Entry& e) { return e.answers[LinksPart].has() ? readLinks(e.answers[LinksPart].fact->value) : ArtistLinks(); }
    static WikidataEntry wikidataOf(const Entry& e) { return e.answers[WikidataPart].has() ? readWikidataEntry(e.answers[WikidataPart].fact->value) : WikidataEntry(); }

    // The page that MusicBrainz links may have another name. That of a near miss is another artist's.
    static std::string lastFmName(const Entry& e) {
        const std::string linked = e.who.mbid && !e.who.isNearMiss() ? linksOf(e).lastFm : std::string();
        return linked.empty() || nameKey(linked) == nameKey(e.who.name) ? e.who.name : linked;
    }

    void readByName(const Ref& e) {
        read(e, {LastFmPart}, artistKey(lastFmName(*e)));
        read(e, {AudioDbNamePart, DeezerNamePart}, artistKey(e->who.name));
    }

    // Takes what is kept under this key and asks for the rest. Does nothing if that is under way.
    void read(const Ref& e, const std::vector<Part>& parts, const std::string& key) {
        bool any = false;
        for (const Part p : parts) {
            Entry::Answer& a = e->answers[p];
            if (!isWanted(p) || (a.step != Step::Unused && a.key.artist == key)) continue;
            a = {.step = Step::Reading, .key = keyOf(p, key, rules), .fact = {}};
            any = true;
        }
        if (!any) return;
        using Facts = std::vector<std::pair<FactKey, Fact>>;
        reading->post([store = store, key, answer = later<Facts>(e, [parts, key](State& s, const Ref& entry, const Facts& facts) {
            for (const Part p : parts) {
                Entry::Answer& a = entry->answers[p];
                if (a.step != Step::Reading || a.key.artist != key) continue;
                for (const auto& [its, fact] : facts) if (its == a.key) a.fact = fact;
                a.step = s.stepAfterReading(a);
            }
            s.tell(entry);
        })] { answer(store->facts(key)); });
    }

    Step stepAfterReading(const Entry::Answer& a) const {
        if (a.fact && clock->wall() - a.fact->checkedAt <= rules.keepFor) return Step::Done;
        const auto failure = failures.find(a.key);
        return failure != failures.end() && clock->continuous() - failure->second < kAskAgainAfter ? Step::Failed : Step::Due;
    }

    // Asks for what is due, as far as it is known what to ask for.
    void proceed(const Ref& e) {
        if (const Entry::Answer& a = e->answers[LastFmPart]; a.step != Step::Unused && a.key.artist != artistKey(lastFmName(*e))) read(e, {LastFmPart}, artistKey(lastFmName(*e)));
        for (std::size_t i = 0; i < kParts; ++i) {                 // each depends only on those before it, but for TheAudioDB's
            const Part p = i == AudioDbNamePart ? AudioDbPart : i == AudioDbPart ? AudioDbNamePart : static_cast<Part>(i);
            Entry::Answer& a = e->answers[p];
            if (a.step != Step::Due) continue;
            a.step = next(*e, p);
            if (a.step == Step::Asking) ask(e, p);
        }
    }

    // What becomes of a part that is due: Due if it has to wait, Asking, Done if there is nothing to ask for.
    Step next(Entry& e, Part p) const {
        const bool isShared = e.who.shared == Shared::Yes;
        const auto after = [&](Part before) {
            const Entry::Answer& a = e.answers[before];
            if (a.waits()) return Step::Due;
            return a.step == Step::Done || (a.has() && !e.answers[p].fact) ? Step::Asking : Step::Failed;   // an old answer will do if there is none here
        };
        const auto nothing = [&] { e.answers[p].fact.reset(); return Step::Done; };
        switch (p) {
            case AudioDbNamePart:                                  // only if there is no ID, or nothing under it
                if (isShared) return Step::Unused;
                if (e.who.mbid) {
                    const Entry::Answer& byId = e.answers[AudioDbPart];
                    if (byId.waits()) return Step::Due;
                    if (byId.step == Step::Failed) return Step::Failed;
                    if (byId.has()) return Step::Unused;
                    return e.who.shared == Shared::Unknown && e.finding == Finding::Asking ? Step::Due : Step::Asking;
                }
                return e.finding == Finding::Asking && e.patient ? Step::Due : Step::Asking;
            case DeezerNamePart: return isShared ? Step::Unused : Step::Asking;
            case DeezerPart: {
                if (isShared || e.who.isNearMiss()) return nothing();   // the ID that is linked may be another artist's
                const Step step = after(LinksPart);
                if (step != Step::Asking) return step;
                const std::vector<std::string> ids = linksOf(e).deezer;
                const Entry::Answer& byName = e.answers[DeezerNamePart];
                if (ids.empty()) return nothing();
                if (byName.waits()) return Step::Due;
                if (byName.step == Step::Done && byName.has() && std::ranges::find(ids, readDeezerArtist(byName.fact->value).id) != ids.end()) {
                    e.answers[p].fact = byName.fact;
                    store->keep(e.answers[p].key, *byName.fact);
                    return Step::Done;
                }
                return Step::Asking;
            }
            case WikidataPart: { const Step step = after(LinksPart); return step == Step::Asking && linksOf(e).wikidata.empty() ? nothing() : step; }
            case WikipediaPart: { const Step step = after(WikidataPart); return step == Step::Asking && articles(e).empty() ? nothing() : step; }
            case CommonsPart: {
                const Step step = after(WikidataPart);
                const WikidataEntry entry = wikidataOf(e);
                return step == Step::Asking && entry.image.empty() && entry.category.empty() ? nothing() : step;
            }
            default: return Step::Asking;
        }
    }

    // The languages of Wikipedia's articles that can be read.
    std::vector<std::string> articles(const Entry& e) const {
        std::vector<std::string> there;
        for (const auto& [language, title] : wikidataOf(e).articles) there.push_back(language);
        return readable(there, rules.languages);
    }

    void ask(const Ref& e, Part p) {
        const std::string id = e->who.mbid.value_or("");
        using Images = std::vector<ArtistImage>;
        const auto audioDb = [](const AudioDbArtist& artist) { return artist.images.empty() && artist.texts.empty() ? Json() : write(artist); };
        const auto deezer = [](const DeezerArtist& artist) { return artist.images.empty() ? Json() : write(artist); };
        switch (p) {
            case LastFmPart:
                sources->lastFmBiography(lastFmName(*e), e->cancel, answerTo<Biography>(e, p, [](const Biography& b) {
                    const LastFmFact fact = lastFmFact(b);
                    return fact.text.empty() && fact.tags.empty() && fact.similar.empty() ? Json() : write(fact);
                }));
                break;
            case AudioDbNamePart: sources->audioDb({.name = e->who.name}, e->cancel, answerTo<AudioDbArtist>(e, p, audioDb)); break;
            case AudioDbPart: sources->audioDb(e->who, e->cancel, answerTo<AudioDbArtist>(e, p, audioDb)); break;
            case DeezerNamePart: sources->deezer({}, e->who.name, e->cancel, answerTo<DeezerArtist>(e, p, deezer)); break;
            case DeezerPart: sources->deezer(linksOf(*e).deezer, e->who.name, e->cancel, answerTo<DeezerArtist>(e, p, deezer)); break;
            case FanartTvPart: sources->imagesFromFanartTv(id, e->cancel, answerTo<Images>(e, p, imagesValue)); break;
            case LinksPart: sources->links(id, e->cancel, answerTo<ArtistLinks>(e, p, [](const ArtistLinks& links) { return write(links); })); break;
            case WikidataPart: sources->wikidata(linksOf(*e).wikidata, e->cancel, answerTo<WikidataEntry>(e, p, [](const WikidataEntry& entry) { return write(entry); })); break;
            case WikipediaPart: askWikipedia(e, e->answers[p].key, articles(*e), {}); break;
            case CommonsPart: sources->commonsImages(wikidataOf(*e), e->cancel, answerTo<Images>(e, p, imagesValue)); break;
            case kParts: break;
        }
    }

    // One language after the other until an introduction is long, else the first one there was.
    void askWikipedia(const Ref& e, const FactKey& key, std::vector<std::string> languages, const std::optional<ArtistText>& best) {
        const WikidataEntry entry = wikidataOf(*e);
        const auto article = languages.empty() ? entry.articles.end() : entry.articles.find(languages.front());
        if (article == entry.articles.end()) { answered(e, WikipediaPart, key, best ? write(*best) : Json()); return; }
        languages.erase(languages.begin());
        sources->wikipediaIntro(article->first, article->second, entry.id, e->cancel, later<Result<ArtistText>>(e, [key, languages, best](State& s, const Ref& entry, const Result<ArtistText>& answer) {
            if (!answer && !isNone(answer.error())) {
                if (answer.error().kind == ErrorKind::Cancelled) return;
                // The short one shows until all have answered, but it isn't kept.
                if (Entry::Answer& a = entry->answers[WikipediaPart]; best && a.key == key && !a.has())
                    a.fact = Fact{.found = true, .value = write(*best), .checkedAt = s.clock->wall()};
                s.failed(entry, WikipediaPart, key);
                return;
            }
            const bool isBest = answer && (!best || isLong(answer.value().text));
            if (entry->answers[WikipediaPart].key != key) return;
            s.askWikipedia(entry, key, isBest && isLong(answer.value().text) ? std::vector<std::string>() : languages, isBest ? std::optional(answer.value()) : best);
        }));
    }

    static Json imagesValue(const std::vector<ArtistImage>& images) { return images.empty() ? Json() : write(images); }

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
        a.step = Step::Done;
        tell(e);
    }

    void failed(const Ref& e, Part p, const FactKey& key) {
        failures[key] = clock->continuous();
        if (e->answers[p].key != key) return;
        e->answers[p].step = Step::Failed;
        tell(e);
    }

    void setRules(const Rules& now) {
        if (now == rules) return;
        rules = now;
        for (const auto& [id, e] : entries) {
            if (isNobody(e->who.name)) continue;
            for (std::size_t p = 0; p < kParts; ++p) {
                Entry::Answer& a = e->answers[p];
                if (a.step == Step::Unused) continue;
                if (!isWanted(static_cast<Part>(p)) || a.key != keyOf(static_cast<Part>(p), a.key.artist, rules)) a = {};
                else if (a.step == Step::Done && a.fact) a.step = stepAfterReading(a);
            }
            readByName(e);
            if (e->who.mbid) read(e, kById, e->who.key());
            later<int>(e, [](State& s, const Ref& entry, int) { s.tell(entry); })(0);
        }
    }

    void choicesChanged() {
        for (const auto& [id, e] : entries) {
            if (isNobody(nameOf(*e))) continue;
            if (choiceFor(*e) != e->choice) {                      // maybe another artist: nothing of the one before may stay
                e->answers = {};
                e->finding = Finding::Asking;
                e->patient = true;
                e->retry.reset();
                e->retries = 0;
                begin(e);
            }
            later<int>(e, [](State& s, const Ref& entry, int) { s.tell(entry); })(0);
        }
    }

    using People = std::vector<Namesake>;
    void namesakes(const std::string& name, const CancelToken& cancel, std::function<void(const Result<People>&)> told) {
        sources->namesakes(name, cancel, [executor = executor, weak = weak_from_this(), name, cancel, told = std::move(told)](Result<People> answer) {
            executor->postMain([weak, name, cancel, told, answer = std::move(answer)] {
                const auto self = weak.lock();
                if (!self || cancel.cancelled()) return;
                const auto parts = creditParts(name);
                const bool isNobodys = answer ? answer.value().empty() : isNone(answer.error());
                if (isNobodys && parts.size() > 1 && !isNobody(parts.front())) self->namesakes(parts.front(), cancel, told);
                else told(isNobodys ? Result<People>(People()) : answer);
            });
        });
    }

    // ---- Once more

    void refresh(const std::string& artistKey) {
        for (const auto& [id, e] : entries) {
            if (e->who.key() != artistKey || isNobody(e->who.name)) continue;
            for (Entry::Answer& a : e->answers) if (a.step == Step::Done || a.step == Step::Failed) a.step = Step::Due;
            finder.forgetFailures();
            if (e->finding != Finding::Asking) find(e, std::chrono::hours(0));
            e->retries = 0;
            later<int>(e, [](State& s, const Ref& entry, int) { s.tell(entry); })(0);
        }
    }

    void askFailedAgain(const Ref& e) {
        for (Entry::Answer& a : e->answers) if (a.step == Step::Failed) a.step = Step::Due;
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
        proceed(e);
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
            if (mixesArtists(fact.text) && isAskedFor(e, fact).value_or(false)) return Names::LastResort;
        }
        return isKnown ? Names::Free : Names::Marked;
    }

    // Whether Last.fm's page is the one that was asked for: it corrects names. Nothing: that can't be said yet.
    static std::optional<bool> isAskedFor(const Entry& e, const LastFmFact& fact) {
        if (matchNames(fact.name, lastFmName(e)) >= NameMatch::Folded) return true;
        if (!e.who.mbid || e.who.isNearMiss()) return e.finding == Finding::Asking ? std::nullopt : std::optional(false);
        const std::vector<std::string> names = linksOf(e).names;
        if (std::ranges::any_of(names, [&](const std::string& n) { return matchNames(fact.name, n) >= NameMatch::Folded; })) return true;
        return e.answers[LinksPart].waits() ? std::nullopt : std::optional(false);
    }

    // Its terms ask for a link wherever its data shows.
    static std::string lastFmUrl(const LastFmFact& fact, const Entry& e) {
        return fact.pageUrl.empty() ? "https://www.last.fm/music/" + url::encode(fact.name.empty() ? lastFmName(e) : fact.name, url::Allowed::FormValue) : fact.pageUrl;
    }

    std::optional<ArtistText> textFromAudioDb(const Entry& e) const {
        if (!rules.textFromAudioDb || !e.answers[AudioDbPart].has()) return std::nullopt;
        const std::vector<ArtistText> texts = readAudioDbArtist(e.answers[AudioDbPart].fact->value).texts;
        std::vector<std::string> there;
        for (const ArtistText& t : texts) there.push_back(t.language);
        const std::vector<std::string> languages = readable(there, rules.languages);
        if (languages.empty()) return std::nullopt;
        return *std::ranges::find(texts, languages.front(), &ArtistText::language);
    }

    std::vector<ArtistLink> links(const Entry& e) const {
        std::vector<ArtistLink> out;
        if (!e.who.mbid) return out;
        const WikidataEntry entry = wikidataOf(e);
        if (!entry.articles.empty()) {
            const std::vector<std::string> languages = articles(e);
            const auto& [language, title] = languages.empty() ? *entry.articles.begin() : *entry.articles.find(languages.front());
            out.push_back({languages.empty() ? "Wikipedia (" + language + ")" : "Wikipedia", articleUrl(language, title)});
        }
        out.push_back({"MusicBrainz", "https://musicbrainz.org/artist/" + *e.who.mbid});
        std::ranges::copy(linksOf(e).pages, std::back_inserter(out));
        return out;
    }

    ArtistPage compose(const Entry& e) const {
        ArtistPage page{.who = e.who, .canCorrect = choices->writable()};
        const Names byName = names(e);
        const auto isOld = [&](const Entry::Answer& a) { return a.fact && a.step == Step::Failed && clock->wall() - a.fact->checkedAt > rules.keepFor; };
        const bool isNearMiss = e.who.isNearMiss();                // then what came by the ID is no surer than a name
        // What is asked for only once it is known who it is.
        const bool noIdYet = e.finding == Finding::Asking && !e.who.mbid;
        page.links = links(e);

        // Texts
        const Entry::Answer& wikipedia = e.answers[WikipediaPart];
        const Entry::Answer& lastFm = e.answers[LastFmPart];
        const Entry::Answer& audioDb = e.answers[AudioDbPart];
        if (wikipedia.has()) {
            page.texts.push_back(readText(wikipedia.fact->value, BiographySource::Wikipedia));
            page.texts.back().nameOnly = isNearMiss;
        }
        if (auto text = textFromAudioDb(e)) {
            page.texts.push_back(std::move(*text));
            page.texts.back().nameOnly = isNearMiss;
        }
        LastFmFact fromLastFm;
        bool holdsLastFm = lastFm.has() && byName == Names::Wait;
        if (lastFm.has() && !holdsLastFm) {
            fromLastFm = readLastFmFact(lastFm.fact->value);
            const std::optional<bool> isRight = isAskedFor(e, fromLastFm);
            holdsLastFm = !isRight;
            if (!isRight.value_or(false)) fromLastFm = {};
            if (isRight.value_or(false)) page.lastFmUrl = lastFmUrl(fromLastFm, e);
            if (!fromLastFm.text.empty())
                page.texts.push_back({.source = BiographySource::LastFm, .language = lastFm.key.language, .text = fromLastFm.text, .credit = {.pageUrl = page.lastFmUrl},
                                      .severalArtists = byName == Names::LastResort, .nameOnly = byName == Names::Marked});
        }
        page.texts = ordered(std::move(page.texts), {.first = rules.textFirst, .languages = rules.languages, .certain = e.who.certainty >= Certainty::OnlyOne});
        page.textPending = wikipedia.waits() || lastFm.waits() || holdsLastFm || (rules.textFromAudioDb && audioDb.waits())
                           || (noIdYet && (rules.textFromWikipedia || rules.textFromAudioDb));
        for (ArtistText& text : page.texts) {
            const Entry::Answer& its = text.source == BiographySource::LastFm ? lastFm : text.source == BiographySource::AudioDb ? audioDb : wikipedia;
            if (isOld(its)) text.savedAt = its.fact->checkedAt;
        }
        if (page.texts.empty() && !page.textPending) addOld(page, e, byName);
        if (!page.texts.empty()) page.savedAt = page.texts.front().savedAt;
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
            std::vector<ArtistImage> images = readImages(a.fact->value, a.key.source);
            if (!rules.logos) std::erase_if(images, [](const ArtistImage& i) { return !isPhoto(i.type); });
            addImages(page.images, images);
        };
        // Deezer's by ID are no surer: a link may lead to a namesake's. But they tell which of several of that name it is.
        const Part deezer = e.who.mbid && !isNearMiss && !linksOf(e).deezer.empty() ? DeezerPart : DeezerNamePart;
        const auto& audioDbByName = e.answers[AudioDbNamePart];
        const bool isAnotherOne = audioDbByName.has() && e.who.mbid && readAudioDbArtist(audioDbByName.fact->value).mbid.value_or(*e.who.mbid) != *e.who.mbid;
        add(FanartTvPart);
        if (rules.picturesFromAudioDb && rules.pictures) add(AudioDbPart);
        add(CommonsPart);
        page.imagesNameOnly = isNearMiss && !page.images.empty();
        if (!holds && (byName == Names::Free || (byName == Names::Marked && page.images.empty()))) {
            if (!audioDb.has() && !isAnotherOne) add(AudioDbNamePart);
            add(deezer);
            page.imagesNameOnly = page.imagesNameOnly || (byName == Names::Marked && !page.images.empty());
        }
        sortByPreference(page.images);
        auto [images, hasHidden, hasMain] = choices->applied(e.who, std::move(page.images));
        page.images = std::move(images);
        page.hasHidden = hasHidden;
        page.hasMain = hasMain;
        page.imagesNameOnly = page.imagesNameOnly && !page.images.empty();
        page.imagesPending = noIdYet && rules.pictures && (rules.picturesFromFanartTv || rules.picturesFromAudioDb || rules.picturesFromCommons);
        for (const Part p : {FanartTvPart, AudioDbPart, CommonsPart}) page.imagesPending = page.imagesPending || (rules.pictures && e.answers[p].waits());
        for (const Part p : {AudioDbNamePart, deezer})
            page.imagesPending = page.imagesPending || (byName != Names::LastResort && e.answers[p].waits()) || (holds && e.answers[p].has());
        if (page.texts.empty() && !page.savedAt && !page.images.empty())
            for (const Part p : {FanartTvPart, AudioDbPart, CommonsPart, AudioDbNamePart, deezer})
                if (page.images.front().source == e.answers[p].key.source && isOld(e.answers[p])) page.savedAt = e.answers[p].fact->checkedAt;

        bool failed = e.finding == Finding::Failed;
        for (std::size_t p = 0; p < kParts; ++p) {
            const bool isUnused = byName == Names::LastResort && (p == AudioDbNamePart || p == DeezerNamePart || p == DeezerPart);
            failed = failed || (e.answers[p].step == Step::Failed && !isUnused);
        }
        page.textFailed = lastFm.step == Step::Failed || wikipedia.step == Step::Failed || (rules.textFromAudioDb && audioDb.step == Step::Failed)
                          || (e.finding == Finding::Failed && !e.who.mbid && (rules.textFromWikipedia || rules.textFromAudioDb));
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
        Credit credit;
        if (isWikipedia) {
            const auto articles = wikidataOf(e).articles;
            const auto article = articles.find("en");
            credit = wikipediaCredit(article == articles.end() ? std::string() : articleUrl(article->first, article->second));
        } else {
            page.lastFmUrl = credit.pageUrl = lastFmUrl(fact, e);
        }
        page.texts.push_back({.source = isWikipedia ? BiographySource::Wikipedia : BiographySource::LastFm, .language = e.old->language.value_or("en"), .text = fact.text,
                              .credit = std::move(credit),
                              .severalArtists = !isWikipedia && (byName == Names::LastResort || mixesArtists(fact.text)),
                              .nameOnly = byName == Names::Marked || (isWikipedia && e.who.isNearMiss()), .savedAt = e.old->fetchedAt});
    }
};

ArtistPages::ArtistPages(std::shared_ptr<ArtistSources> sources, std::shared_ptr<ArtistStore> store, std::shared_ptr<ArtistChoices> choices,
                         std::shared_ptr<Reachability> network, std::shared_ptr<Executor> executor, std::shared_ptr<Clock> clock, std::shared_ptr<Log> log, Rules rules)
    : state_(std::make_shared<State>(std::move(sources), std::move(store), std::move(choices), std::move(network), std::move(executor), std::move(clock), std::move(log), rules)) {
    state_->store->endLastFm(state_->clock->wall() - kLastFmKept);
    state_->networkChange = state_->network->onChange([weak = std::weak_ptr(state_)] { if (const auto state = weak.lock()) state->networkChanged(); });
}

ArtistPages::~ArtistPages() {
    state_->networkChange.reset();
    for (const auto& [id, e] : state_->entries) e->cancel.cancel();
}

TimerToken ArtistPages::show(const ArtistQuery& query, Told told) { return state_->show(query, std::move(told)); }
void ArtistPages::setRules(const Rules& rules) { state_->setRules(rules); }
ArtistChoices& ArtistPages::choices() const { return *state_->choices; }
void ArtistPages::choicesChanged() { state_->choicesChanged(); }

TimerToken ArtistPages::namesakes(const std::string& name, std::function<void(const Result<std::vector<Namesake>>&)> told) {
    CancelToken cancel;
    state_->namesakes(name, cancel, std::move(told));
    return TimerToken([cancel] { cancel.cancel(); });
}

void ArtistPages::refresh(const std::string& artistKey) { state_->refresh(artistKey); }
JL_COMPONENT_END
