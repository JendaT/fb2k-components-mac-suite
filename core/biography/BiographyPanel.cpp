#include "biography/BiographyPanel.h"
#include "biography/BiographyText.h"
JL_COMPONENT_BEGIN(biography)
namespace { constexpr Millis kSettle{300}; }                       // while the user skips through tracks

BiographyPanel::BiographyPanel(PanelView& view, std::shared_ptr<BiographyLookup> lookup, std::shared_ptr<ArtistSources> sources,
                               std::shared_ptr<GalleryCache> cache, std::shared_ptr<Executor> executor, std::shared_ptr<Clock> clock, std::shared_ptr<Log> log)
    : view_(view), lookup_(std::move(lookup)), executor_(executor), log_(log),
      gallery_(*this, std::move(sources), std::move(cache), std::move(executor), std::move(clock), std::move(log)) {}

BiographyPanel::~BiographyPanel() { lookup_->cancel(); }

void BiographyPanel::open() { show(PanelState::Empty); }

void BiographyPanel::show(PanelState state) {
    if (state_ == state) return;
    state_ = state;
    view_.showState(state);
}

void BiographyPanel::setArtist(const std::string& artist) {
    if (artist.empty()) { clear(); return; }
    settle_.reset();                                               // first: there and back at once ends here
    if (artist == artist_) return;                                 // also after an error
    settle_ = executor_->after(kSettle, [this, artist] {
        artist_ = artist;
        lookUp(false);
    }, WhileTracking::Wait);
}

void BiographyPanel::clear() {
    settle_.reset();
    lookup_->cancel();
    request_.renew();
    artist_.clear();
    view_.setEmptyMessage(emptyMessage({}));
    show(PanelState::Empty);                                       // the pictures' lookup goes on
}

void BiographyPanel::retry() {
    if (!artist_.empty()) lookUp(true);
}

void BiographyPanel::lookUp(bool renew) {
    lookup_->cancel();
    request_.renew();
    show(PanelState::Loading);
    view_.setLoadingMessage(loadingMessage(artist_));
    lookup_->start(artist_, renew, request_.guard([this](const Result<Biography>& answer) { found(answer); }));
}

void BiographyPanel::found(const Result<Biography>& answer) {
    if (!answer) {
        switch (answer.error().kind) {
            case ErrorKind::Cancelled: return;                     // by another panel: this one goes on loading
            case ErrorKind::NotFound: view_.setError("Artist not found", emptyMessage(artist_)); break;
            default: view_.setError("Unable to load biography", "Check your internet connection and try again."); break;
        }
        show(PanelState::Error);
        return;
    }
    const Biography& biography = answer.value();
    if (!biography.hasBiography()) {
        view_.setEmptyMessage(emptyMessage(artist_));
        show(PanelState::Empty);
        return;
    }
    view_.setBiography(biography);
    show(biography.stale ? PanelState::Offline : PanelState::Content);
    findGallery(biography);
}

void BiographyPanel::findGallery(const Biography& b) {
    // As Last.fm writes the name, not as the tag does.
    say("Fetching gallery for: " + b.artistName + " (mbid: " + b.mbid.value_or("nil") + ", fallback: " + (b.imageUrl ? "yes" : "no") + ")");
    view_.setGalleryLoading(true);
    gallery_.start(b.artistName, b.mbid, b.imageUrl);
}

void BiographyPanel::pickImage(std::size_t index) {
    const auto& gallery = gallery_.gallery();
    if (!gallery || index >= gallery->images.size()) return;
    const std::vector<ArtistImage> images = gallery->images;       // a modal lightbox outlasts the gallery, and maybe this
    view_.openLightbox(images, index);
}

void BiographyPanel::galleryStarted() { view_.setGalleryLoading(true); }
void BiographyPanel::galleryFinished() { view_.setGalleryLoading(false); }
void BiographyPanel::galleryChanged(const std::vector<ArtistImage>& images) {
    say("Received " + std::to_string(images.size()) + " images from coordinator");
    view_.setGalleryLoading(false);
    view_.setGallery(images);
}
void BiographyPanel::galleryFailed(const Error& why) {
    say("Coordinator failed with error: " + why.message);
    view_.setGalleryLoading(false);
    view_.setGallery({});
}
JL_COMPONENT_END
