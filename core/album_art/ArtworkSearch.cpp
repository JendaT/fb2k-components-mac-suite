#include "album_art/ArtworkSearch.h"
#include "common/Text.h"

#include <algorithm>

JL_COMPONENT_BEGIN(album_art)

namespace {

// "A, B and C"
std::string joined(const std::vector<std::string>& names) {
    std::string out;
    for (std::size_t i = 0; i < names.size(); ++i) out += (i == 0 ? "" : i + 1 == names.size() ? " and " : ", ") + names[i];
    return out;
}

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
        refuse(ArtworkError::ApiError, "No artwork sources configured");
        return;
    }

    searching_ = true;
    ++generation_;
    artwork_.clear();
    links_.clear();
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
    for (const auto& source : sources_) {
        source->search(track, kSourceBudget, [weak = weak_from_this(), generation = generation_, name = std::string(source->name())](std::vector<RemoteArtwork> artwork, std::optional<SourceError> error) {
            const auto self = weak.lock();
            if (self && self->generation_ == generation) self->take(name, artwork, error);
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

void ArtworkSearch::take(const std::string& source, const std::vector<RemoteArtwork>& artwork, const std::optional<SourceError>& error) {
    if (error) log_->line(source + " search failed: " + error->message);
    // With the other codes the source has answered that it has nothing.
    if (error && error->code != ArtworkError::NoResults && error->code != ArtworkError::InvalidMetadata)
        failures_.push_back({error->service.empty() ? source : error->service, error->code});
    std::erase(pending_, source);
    for (const RemoteArtwork& a : artwork) {
        if (a.fullUrl && !a.fullUrl->empty() && links_.insert(*a.fullUrl).second) artwork_.push_back(a);
    }

    // The count is worded as the thumbnails' caption, so the text stays when the thumbnails replace it.
    std::string text = pending_.empty() ? std::to_string(artwork_.size()) + " images found" : "Searching " + text::join(pending_, ", ");
    postIfCurrent([this, artwork = sorted(), text = std::move(text)] {
        if (!artwork.empty()) events_.found(artwork);
        events_.progress(text);
    });
    if (!pending_.empty()) return;
    postIfCurrent([this] { end(); });
}

void ArtworkSearch::timeOut() {
    log_->line("Global search timeout after 45s");
    for (const std::string& source : pending_) failures_.push_back({source, ArtworkError::Timeout});
    ++generation_;
    for (const auto& source : sources_) source->cancel();
    // Again, as the last ones may only have been on their way to the main thread.
    if (!artwork_.empty()) {
        events_.found(sorted());
        events_.progress(std::to_string(artwork_.size()) + " images found");
    }
    end();
}

void ArtworkSearch::end() {
    searching_ = false;
    timeout_.reset();
    if (const auto error = verdict()) events_.failed(*error);
}

std::optional<SourceError> ArtworkSearch::verdict() const {
    if (failures_.empty()) return artwork_.empty() ? std::optional(SourceError{ArtworkError::NoResults, "No cover found."}) : std::nullopt;
    if (failures_.size() == sources_.size() && std::ranges::all_of(failures_, [](const Failure& f) { return f.code == ArtworkError::NetworkUnavailable; }))
        return SourceError{ArtworkError::NetworkUnavailable, "Offline."};
    std::vector<std::string> busy, late, silent;
    for (const Failure& f : failures_) (f.code == ArtworkError::RateLimited ? busy : f.code == ArtworkError::Timeout ? late : silent).push_back(f.service);
    std::string text;
    const auto say = [&text](const std::vector<std::string>& names, const std::string& what) {
        if (!names.empty()) text += (text.empty() ? "" : " ") + joined(names) + what;
    };
    say(busy, busy.size() == 1 ? " is busy." : " are busy.");
    say(late, " didn't answer in time.");
    say(silent, " didn't answer.");
    if (!busy.empty()) text += " Try again in a minute.";
    else if (artwork_.empty() && failures_.size() < sources_.size()) text += " Nothing in the other sources.";
    return SourceError{failures_.front().code, text};
}

// By type, then the larger, then the earlier source, then the first to come.
std::vector<RemoteArtwork> ArtworkSearch::sorted() const {
    const auto priority = [this](const RemoteArtwork& a) {
        return std::ranges::find_if(sources_, [&](const auto& s) { return a.sourceId == s->id(); }) - sources_.begin();
    };
    std::vector<RemoteArtwork> out = artwork_;
    std::ranges::stable_sort(out, [&](const RemoteArtwork& a, const RemoteArtwork& b) {
        if (a.type != b.type) return a.type < b.type;
        const double sizeA = a.resolution.w * a.resolution.h, sizeB = b.resolution.w * b.resolution.h;
        if (sizeA != sizeB) return sizeA > sizeB;
        return priority(a) < priority(b);
    });
    return out;
}

JL_COMPONENT_END
