#include "album_art/ArtworkSearch.h"
#include "common/Text.h"

#include <algorithm>
#include <map>
#include <tuple>

JL_COMPONENT_BEGIN(album_art)

namespace {

// "A, B and C"
std::string joined(const std::vector<std::string>& names) {
    std::string out;
    for (std::size_t i = 0; i < names.size(); ++i) out += (i == 0 ? "" : i + 1 == names.size() ? " and " : ", ") + names[i];
    return out;
}

bool onlyOtherAlbums(const std::vector<RemoteArtwork>& artwork) {
    return !artwork.empty() && std::ranges::all_of(artwork, [](const RemoteArtwork& a) { return a.match.level == MatchLevel::Wrong; });
}
std::string countOf(const std::vector<RemoteArtwork>& artwork) { return imagesFound(static_cast<std::size_t>(shownAtFirst(artwork))); }

}  // namespace

ArtworkSearch::ArtworkSearch(MakeSources makeSources, std::shared_ptr<Executor> executor, std::function<bool()> online, std::shared_ptr<Log> log, SearchEvents events)
    : makeSources_(std::move(makeSources)), executor_(std::move(executor)), online_(std::move(online)), log_(std::move(log)), events_(std::move(events)) {}

void ArtworkSearch::post(Task t) {
    executor_->postMain([weak = weak_from_this(), t = std::move(t)] { if (const auto self = weak.lock()) t(); });
}

void ArtworkSearch::postIfCurrent(Task t) {
    post([this, generation = generation_, t = std::move(t)] { if (generation == generation_) t(); });
}

void ArtworkSearch::refuse(ArtworkError code, const char* message) {
    post([this, error = SourceError{code, message}] { events_.failed(error); });
}

void ArtworkSearch::search(const TrackInfo& track) {
    cancel();
    if (!track.searchable()) {
        refuse(ArtworkError::InvalidMetadata, "Missing artist or album");
        return;
    }
    if (!online_()) {
        refuse(ArtworkError::NetworkUnavailable, "Offline.");
        return;
    }
    sources_ = makeSources_();
    std::erase_if(sources_, [](const auto& source) { return !source->configured(); });
    if (sources_.empty()) {
        refuse(ArtworkError::ApiError, "No source to ask. See Preferences > Display > Album Art.");
        return;
    }

    searching_ = true;
    ++generation_;
    answers_.clear();
    album_ = factsOf(track);
    albumKnown_ = false;
    told_.reset();
    proofs_ = 0;
    failures_.clear();
    pending_.clear();
    for (const auto& source : sources_) pending_.push_back(source->name());

    // No dots at the end: the view adds its own, which move.
    postIfCurrent([this, text = "Searching " + text::join(pending_, ", ")] {
        events_.started();
        events_.progress(text);
    });
    timeout_ = executor_->after(kSearchTimeout, [weak = weak_from_this(), generation = generation_] {
        const auto self = weak.lock();
        if (self && self->generation_ == generation && self->searching_) self->timeOut();
    });
    for (std::size_t i = 0; i < sources_.size(); ++i) {
        sources_[i]->search(track, kSourceBudget, [weak = weak_from_this(), generation = generation_, i](std::vector<RemoteArtwork> artwork, std::optional<SourceError> error) {
            const auto self = weak.lock();
            if (self && self->generation_ == generation) self->take(i, std::move(artwork), error);
        });
    }
}

void ArtworkSearch::cancel() {
    if (!searching_) return;
    searching_ = false;
    ++generation_;
    timeout_.reset();
    for (const auto& source : sources_) source->cancel();
}

void ArtworkSearch::take(std::size_t source, std::vector<RemoteArtwork> artwork, const std::optional<SourceError>& error) {
    const std::string name = sources_[source]->name();
    if (error) log_->line(name + " search failed: " + error->message);
    // With the other codes the source has answered that it has nothing.
    if (error && error->code != ArtworkError::NoResults && error->code != ArtworkError::InvalidMetadata)
        failures_.push_back({error->service.empty() ? name : error->service, error->code});
    std::erase(pending_, name);
    matchArtwork(album_, artwork);
    answers_.push_back({source, std::move(artwork)});

    // The count is worded as the thumbnails' caption, so the text stays when the thumbnails replace it.
    std::vector<RemoteArtwork> all = sorted();
    const bool others = onlyOtherAlbums(all);
    std::string text = !pending_.empty() ? "Searching " + text::join(pending_, ", ") : others ? "Comparing the albums" : countOf(all);
    postIfCurrent([this, artwork = others ? std::vector<RemoteArtwork>() : std::move(all), text = std::move(text)] {
        if (!artwork.empty()) events_.found(artwork);
        events_.progress(text);
    });
    if (albumKnown_) prove(answers_.size() - 1);
    postSettle();
}

void ArtworkSearch::setAlbum(std::optional<AlbumFacts> album) {
    if (!searching_ || albumKnown_) return;
    albumKnown_ = true;
    if (album) {
        album_ = std::move(*album);
        for (std::size_t i = 0; i < answers_.size(); ++i) {
            std::vector<RemoteArtwork> artwork = answers_[i].artwork;
            matchArtwork(album_, artwork);
            replace(i, std::move(artwork));
        }
        for (std::size_t i = 0; i < answers_.size(); ++i) prove(i);
    }
    postSettle();
}

// Its source has answered, so it is free for the track lists.
void ArtworkSearch::prove(std::size_t answer) {
    if (album_.tracks.empty() || answers_[answer].artwork.empty()) return;
    ++proofs_;
    ArtworkSource& source = *sources_[answers_[answer].source];
    proveAlbum(source, album_, answers_[answer].artwork, [weak = weak_from_this(), generation = generation_, answer, name = std::string(source.name())](std::vector<RemoteArtwork> artwork, std::optional<SourceError> error) {
        const auto self = weak.lock();
        if (!self || self->generation_ != generation) return;
        if (error) self->log_->line(name + " track list failed: " + error->message);
        --self->proofs_;
        self->replace(answer, std::move(artwork));
        self->postSettle();
    });
}

void ArtworkSearch::replace(std::size_t answer, std::vector<RemoteArtwork> artwork) {
    const bool changed = !std::ranges::equal(answers_[answer].artwork, artwork, {}, &RemoteArtwork::match, &RemoteArtwork::match);
    answers_[answer].artwork = std::move(artwork);
    if (changed) postIfCurrent([this] { if (const auto all = sorted(); !onlyOtherAlbums(all)) events_.found(all); });
}

// Behind the events of what has changed: an earlier one leaves it to the last.
void ArtworkSearch::postSettle() {
    postIfCurrent([this, n = ++settles_] { if (n == settles_) settle(); });
}

// Whether it is over, or at least nothing more is found.
void ArtworkSearch::settle() {
    if (!searching_ || !pending_.empty()) return;
    const std::vector<RemoteArtwork> all = sorted();
    const bool others = onlyOtherAlbums(all), compared = all.empty() || (albumKnown_ && proofs_ == 0);
    if (compared ? told_ != others : !told_ && !others) tell();
    if (!compared) return;
    searching_ = false;
    timeout_.reset();
}

void ArtworkSearch::tell() {
    const std::vector<RemoteArtwork> all = sorted();
    told_ = onlyOtherAlbums(all);
    if (*told_) {
        events_.found(all);
        events_.progress(countOf(all));
    }
    if (const auto error = verdict()) events_.failed(*error);
}

void ArtworkSearch::timeOut() {
    if (!pending_.empty()) log_->line("Global search timeout after 45s");
    for (const std::string& source : pending_) failures_.push_back({source, ArtworkError::Timeout});
    ++generation_;
    for (const auto& source : sources_) source->cancel();
    searching_ = false;
    if (told_) return;
    // Again, as the last ones may only have been on their way to the main thread.
    if (const auto all = sorted(); !all.empty() && !onlyOtherAlbums(all)) {
        events_.found(all);
        events_.progress(countOf(all));
    }
    tell();
}

std::optional<SourceError> ArtworkSearch::verdict() const {
    const std::vector<RemoteArtwork> all = sorted();
    const bool others = onlyOtherAlbums(all);
    if (failures_.empty()) {
        if (all.empty()) return SourceError{ArtworkError::NoResults, "No cover found."};
        return others ? std::optional(SourceError{ArtworkError::NoResults, "Only other albums found."}) : std::nullopt;
    }
    if (failures_.size() == sources_.size() && std::ranges::all_of(failures_, [](const Failure& f) { return f.code == ArtworkError::NetworkUnavailable; }))
        return SourceError{ArtworkError::NetworkUnavailable, "Offline."};
    std::vector<std::string> busy, late, signedOut, silent;
    for (const Failure& f : failures_) (f.code == ArtworkError::RateLimited ? busy : f.code == ArtworkError::Timeout ? late : f.code == ArtworkError::SignedOut ? signedOut : silent).push_back(f.service);
    std::string text;
    const auto say = [&text](const std::vector<std::string>& names, const std::string& what) {
        if (!names.empty()) text += (text.empty() ? "" : " ") + joined(names) + what;
    };
    say(busy, busy.size() == 1 ? " is busy." : " are busy.");
    say(late, " didn't answer in time.");
    say(signedOut, " needs you to sign in again.");
    say(silent, " didn't answer.");
    if (!busy.empty()) text += " Try again in a minute.";
    else if (all.empty() && failures_.size() < sources_.size()) text += " Nothing in the other sources.";
    if (others) text += " Only other albums found.";
    return SourceError{failures_.front().code, text};
}

// Those of other albums last. By type, then by how well the album fits, then the larger, then the earlier source, then the first to
// come. Of one picture for several albums the album that fits best counts.
std::vector<RemoteArtwork> ArtworkSearch::sorted() const {
    std::vector<RemoteArtwork> out;
    std::map<std::string, std::size_t> places;                     // by link
    for (const Answer& answer : answers_) {
        for (const RemoteArtwork& a : answer.artwork) {
            if (!a.fullUrl || a.fullUrl->empty()) continue;
            const auto [known, isNew] = places.try_emplace(*a.fullUrl, out.size());
            if (isNew) {
                out.push_back(a);
            } else if (RemoteArtwork& first = out[known->second]; a.match.level < first.match.level) {
                first.claim = a.claim;
                first.match = a.match;
            }
        }
    }
    const auto priority = [this](const RemoteArtwork& a) {
        return std::ranges::find_if(sources_, [&](const auto& s) { return a.sourceId == s->id(); }) - sources_.begin();
    };
    std::ranges::stable_sort(out, {}, [&](const RemoteArtwork& a) {
        return std::tuple(a.match.level == MatchLevel::Wrong, a.type, a.match.level, -a.resolution.w * a.resolution.h, priority(a));
    });
    return out;
}

JL_COMPONENT_END
