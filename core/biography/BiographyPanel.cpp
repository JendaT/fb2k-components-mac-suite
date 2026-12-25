#include "biography/BiographyPanel.h"
#include "biography/BiographyText.h"
JL_COMPONENT_BEGIN(biography)
namespace {
constexpr Millis kSettle{300};                                     // while the user skips through tracks
constexpr Millis kNoSpinner{200};                                  // what is kept comes sooner
}

BiographyPanel::BiographyPanel(PanelView& view, std::shared_ptr<ArtistPages> pages, std::shared_ptr<Executor> executor)
    : view_(view), pages_(std::move(pages)), executor_(std::move(executor)) {}

void BiographyPanel::open() { showMessage(emptyMessage({}), false); }

void BiographyPanel::setTrack(const std::optional<ArtistQuery>& track) {
    settle_.reset();                                               // first: there and back at once ends here
    if (track.has_value() == track_.has_value() && (!track || track->lookupKey() == track_->lookupKey())) return;   // also after an error
    if (!track || track->artists.empty()) {
        interest_.reset();
        track_ = track;
        key_.clear();
        showMessage(track ? std::string(kNoArtistTag) : emptyMessage({}), false);
        return;
    }
    settle_ = executor_->after(kSettle, [this, track] {
        track_ = track;
        lookUp();
    }, WhileTracking::Wait);
}

void BiographyPanel::lookUp() {
    key_.clear();
    shown_ = Shown::Before;
    spinner_ = executor_->after(kNoSpinner, [this] { showLoading(); });
    interest_ = pages_->show(*track_, [this](const ArtistPage& page) { told(page); });
}

void BiographyPanel::told(const ArtistPage& page) {
    key_ = page.who.key();
    if (page.hasContent()) {
        spinner_.reset();
        shown_ = Shown::Page;
        images_ = page.images;
        view_.showPage(page);
    } else if (page.pending()) {
        if (shown_ == Shown::Page) showLoading();                  // what was there is another artist's. A message stays while it is asked again
    } else if (page.trouble == ArtistPage::Trouble::Offline) {
        showMessage(offlineMessage(artist()), true);
    } else {
        showMessage(page.trouble == ArtistPage::Trouble::Busy ? std::string(kBusyMessage) : emptyMessage(artist()), false);
    }
}

void BiographyPanel::showLoading() {
    spinner_.reset();
    shown_ = Shown::Loading;
    images_.clear();
    view_.showLoading(loadingMessage(artist()));
}

void BiographyPanel::showMessage(const std::string& text, bool retry) {
    spinner_.reset();
    shown_ = Shown::Message;
    images_.clear();
    view_.showMessage(text, retry);
}

void BiographyPanel::retry() {
    if (key_.empty()) return;
    pages_->refresh(key_);
    showLoading();
}

void BiographyPanel::pickImage(std::size_t index) {
    if (index >= images_.size()) return;
    const std::vector<ArtistImage> images = images_;               // a modal lightbox outlasts the page, and maybe this
    view_.openLightbox(images, index);
}
JL_COMPONENT_END
