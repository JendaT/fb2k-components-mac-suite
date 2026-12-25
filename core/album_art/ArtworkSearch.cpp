#include "album_art/ArtworkSearch.h"
#include "common/Text.h"

#include <algorithm>

JL_COMPONENT_BEGIN(album_art)

ArtworkSearch::ArtworkSearch(ArtworkSources sources, std::shared_ptr<Executor> executor, std::function<bool()> online, std::shared_ptr<Log> log, SearchEvents events)
    : sources_(std::move(sources)), executor_(std::move(executor)), online_(std::move(online)), log_(std::move(log)), events_(std::move(events)) {}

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
        refuse(ArtworkError::NetworkUnavailable, "Network unavailable");
        return;
    }
    ArtworkSources asked;
    for (const auto& source : sources_) if (source->configured()) asked.push_back(source);
    if (asked.empty()) {
        refuse(ArtworkError::ApiError, "No artwork sources configured");
        return;
    }

    searching_ = true;
    ++generation_;
    artwork_.clear();
    links_.clear();
    pending_.clear();
    for (const auto& source : asked) pending_.push_back(source->name());

    // No dots at the end: the view adds its own, which move.
    postIfCurrent([this, text = "Searching " + text::join(pending_, ", ")] {
        events_.started();
        events_.progress(text);
    });
    timeout_ = executor_->after(kSearchTimeout, [weak = weak_from_this(), generation = generation_] {
        const auto self = weak.lock();
        if (self && self->generation_ == generation && self->searching_) self->timeOut();
    });
    for (const auto& source : asked) {
        source->search(track, [weak = weak_from_this(), generation = generation_, name = std::string(source->name())](std::vector<RemoteArtwork> artwork, std::optional<SourceError> error) {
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
    postIfCurrent([this, none = artwork_.empty()] {
        searching_ = false;
        timeout_.reset();
        if (none) events_.failed({ArtworkError::NoResults, "No artwork found"});
        events_.completed();
    });
}

void ArtworkSearch::timeOut() {
    log_->line("Global search timeout after 45s");
    cancel();
    events_.failed({ArtworkError::Timeout, "Search timed out"});
    events_.completed();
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
