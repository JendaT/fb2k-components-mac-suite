#include "album_art/CoverFinder.h"
#include "common/Numbers.h"

#include <algorithm>

JL_COMPONENT_BEGIN(album_art)

static constexpr double kMostOblong = 0.05;                        // that the sides may differ

std::optional<std::string> coverFlaw(const Picture& picture, int smallest) {
    if (picture.thumbnail) return "Only a small preview could be loaded";
    const auto [shorter, longer] = std::minmax(picture.pixels.w, picture.pixels.h);
    const std::string size = num::fixed(picture.pixels.w, 0) + " x " + num::fixed(picture.pixels.h, 0);
    if (shorter < smallest) return "Too small: " + size;
    if (longer - shorter > longer * kMostOblong) return "Not square: " + size;
    return std::nullopt;
}

// As the tags of its tracks would tell it.
static TrackInfo trackOf(const AlbumFacts& album) {
    TrackInfo track;
    track.albumArtist = album.artist.empty() && album.various ? "Various Artists" : album.artist;
    track.artist = track.albumArtist;
    track.album = album.album;
    track.releaseId = album.releaseId;
    track.releaseGroupId = album.releaseGroupId;
    track.year = album.year;
    track.albumTracks = static_cast<int>(album.tracks.size());
    return track;
}

template <class F> auto CoverFinder::current(F f) {
    return [weak = weak_from_this(), step = step_, f = std::move(f)](auto... answer) {
        const auto self = weak.lock();
        if (self && self->step_ == step) f(std::move(answer)...);
    };
}

void CoverFinder::find(const AlbumFacts& album, int smallest, Done done) {
    cancel();
    album_ = album;
    smallest_ = smallest;
    done_ = std::move(done);
    result_ = {};
    sources_ = makeSources_();
    std::erase_if(sources_, [](const auto& source) { return !source->configured(); });
    result_.everySourceAnswered = !sources_.empty();
    asked_ = 0;
    askNext();
}

void CoverFinder::cancel() {
    if (!done_) return;
    ++step_;
    done_ = nullptr;
    limit_.reset();
    loading_.cancel();
    if (asked_ > 0) sources_[asked_ - 1]->cancel();
}

void CoverFinder::askNext() {
    ++step_;
    if (asked_ == sources_.size()) {
        finish();
        return;
    }
    ArtworkSource& source = *sources_[asked_++];
    until_ = clock_->awake() + kSourceTime;
    rejected_.reset();
    sourceHadOne_ = false;
    source.search(trackOf(album_), kSourceTime, current([this, &source](std::vector<RemoteArtwork> artwork, std::optional<SourceError> error) {
        if (error) failed(*error);
        std::erase_if(artwork, [](const RemoteArtwork& a) { return a.type != RemoteType::Front; });
        proveAlbum(source, album_, std::move(artwork), current([this](std::vector<RemoteArtwork> matched, std::optional<SourceError> failure) {
            if (failure) failed(*failure);
            judge(std::move(matched));
        }));
    }));
}

// With NoResults and InvalidMetadata the source has answered that it has nothing.
void CoverFinder::failed(const SourceError& error) {
    log_->line(std::string(sources_[asked_ - 1]->name()) + " failed: " + error.message);
    if (error.code != ArtworkError::NoResults && error.code != ArtworkError::InvalidMetadata) result_.everySourceAnswered = false;
}

void CoverFinder::judge(std::vector<RemoteArtwork> artwork) {
    ++step_;
    std::ranges::stable_sort(artwork, {}, [](const RemoteArtwork& a) { return a.match.level; });
    if (!artwork.empty()) {
        const RemoteArtwork& first = artwork.front();
        if (!result_.best || first.match.level < result_.best->level) result_.best = first.match;
        if (first.match.level > MatchLevel::Proved) rejected_ = RejectedCover{first, first.match.reason};
    }
    std::erase_if(artwork, [](const RemoteArtwork& a) { return a.match.level > MatchLevel::Proved; });
    candidates_ = std::move(artwork);
    tryNext();
}

void CoverFinder::tryNext() {
    ++step_;
    limit_.reset();
    if (candidates_.empty()) {
        if (rejected_) result_.rejected.push_back(std::move(*rejected_));
        askNext();
        return;
    }
    const RemoteArtwork artwork = std::move(candidates_.front());
    candidates_.erase(candidates_.begin());
    limit_ = executor_->after(std::max(std::chrono::floor<Millis>(until_ - clock_->awake()), Millis(0)), current([this, artwork] {
        loading_.cancel();
        candidates_.clear();                                       // no time for these either
        tried(artwork, Error{ErrorKind::Timeout, 0, {}}, false);
    }));
    loading_ = CancelToken();
    loader_->load(artwork, loading_, current([this, artwork](const Result<Picture>& loaded) {
        if (!loaded || coverFlaw(loaded.value(), smallest_)) {
            tried(artwork, loaded, true);
            return;
        }
        // The loader has only read its size.
        executor_->post(Priority::Utility, [executor = executor_, codec = codec_, loaded, answer = current([this, artwork, loaded](bool decoded) { tried(artwork, loaded, decoded); })] {
            const bool decoded = static_cast<bool>(codec->decode(*loaded.value().bytes, 0));
            executor->postMain([answer, decoded] { answer(decoded); });
        });
    }));
}

void CoverFinder::tried(const RemoteArtwork& artwork, const Result<Picture>& picture, bool decoded) {
    std::optional<std::string> flaw = !picture ? "The picture couldn't be loaded" : coverFlaw(picture.value(), smallest_);
    if (!flaw && !decoded) flaw = "The picture is broken";
    if (!flaw) {
        const auto side = [](const Picture& p) { return std::min(p.pixels.w, p.pixels.h); };
        // One of the very release that the tags name stays, whatever others have.
        if (!result_.cover || (artwork.match.level <= result_.cover->artwork.match.level && side(picture.value()) > side(result_.cover->picture)))
            result_.cover = FoundCover{artwork, picture.value()};
        rejected_.reset();
        sourceHadOne_ = true;
        if (side(result_.cover->picture) < kLarge) {
            tryNext();
            return;
        }
        limit_.reset();
        finish();
        return;
    }
    if (!picture || picture.value().thumbnail) result_.everySourceAnswered = false;
    if (!rejected_ && !sourceHadOne_) rejected_ = RejectedCover{artwork, std::move(*flaw)};
    tryNext();
}

// A hop later: the next find may come from inside done, and a source that called here is still at it.
void CoverFinder::finish() {
    ++step_;
    executor_->postMain(current([this] { std::exchange(done_, nullptr)(std::exchange(result_, {})); }));
}

JL_COMPONENT_END
