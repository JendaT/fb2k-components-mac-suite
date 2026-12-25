#include "biography/BiographyPanel.h"
#include "biography/BiographyText.h"
#include "biography/Names.h"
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
        told_.reset();
        who_.reset();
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
    told_.reset();
    shown_ = Shown::Before;
    spinner_ = executor_->after(kNoSpinner, [this] { showLoading(); });
    interest_ = pages_->show(*track_, [this](const ArtistPage& page) { told(page); });
}

void BiographyPanel::told(const ArtistPage& page) {
    key_ = page.who.key();
    told_ = page;
    // Each lookup starts with the name alone.
    const bool same = who_ && (who_->mbid && page.who.mbid ? who_->key() == key_ : nameKey(who_->name) == nameKey(page.who.name));
    if (!same) textOf_ = BiographySource::Unknown;
    if (!same || page.who.mbid) who_ = page.who;
    if (page.hasContent()) {
        page_ = page;
        showPage();
    } else if (page.pending()) {
        if (shown_ == Shown::Page) showLoading();                  // what was there is another artist's. A message stays while it is asked again
    } else if (page.trouble == ArtistPage::Trouble::Offline) {
        showMessage(offlineMessage(artist()), true);
    } else {
        showMessage(page.trouble == ArtistPage::Trouble::Busy ? std::string(kBusyMessage) : emptyMessage(artist()), false);
    }
}

void BiographyPanel::showPage() {
    spinner_.reset();
    shown_ = Shown::Page;
    view_.showPage(withTextOf(*page_, textOf_));
}

void BiographyPanel::showLoading() {
    spinner_.reset();
    shown_ = Shown::Loading;
    page_.reset();
    view_.showLoading(loadingMessage(artist()));
}

void BiographyPanel::showMessage(const std::string& text, bool retry) {
    spinner_.reset();
    shown_ = Shown::Message;
    page_.reset();
    view_.showMessage(text, retry);
}

void BiographyPanel::retry() {
    if (key_.empty()) return;
    pages_->refresh(key_);
    showLoading();
}

void BiographyPanel::pickImage(std::size_t index) {
    if (!page_ || index >= page_->images.size()) return;
    const std::vector<ArtistImage> images = page_->images;         // a modal lightbox outlasts the page, and maybe this
    view_.openLightbox(images, index);
}

void BiographyPanel::pickText(BiographySource source) {
    if (!page_) return;
    textOf_ = source;
    showPage();
}

// ---- Who the artist is

void BiographyPanel::openChooser() {
    if (artist().empty() || !pages_->choices().writable()) return;
    chooser_ = Chooser{.query = *track_, .who = told_ ? told_->who : ArtistIdentity{.name = artist(), .mbid = {}}, .found = {}, .rows = {}, .asking = {}};
    if (chooser_->who.namesakes.size() > 1) chooser_->found = chooser_->who.namesakes;
    else askNamesakes();
    showChooser();
}

void BiographyPanel::askNamesakes() {
    chooser_->found.reset();
    chooser_->asking = pages_->namesakes(chooser_->query.artists.front().name, [this](const Result<std::vector<Namesake>>& found) {
        chooser_->found = found;
        showChooser();
    });
}

void BiographyPanel::showChooser() {
    const ChooserPage page = chooserPage(chooser_->query, chooser_->who, pages_->choices(), chooser_->found);
    chooser_->rows = page.rows;
    view_.showChooser(page);
}

void BiographyPanel::retryChooser() {
    if (!chooser_) return;
    askNamesakes();
    showChooser();
}

void BiographyPanel::choose(std::size_t row, bool onlyAlbum) {
    if (!chooser_ || row >= chooser_->rows.size()) return;
    const ArtistChoices::Choice choice = chooser_->rows[row].choice;
    const std::string name = nameKey(chooser_->query.artists.front().name), album = nameKey(chooser_->query.album);
    chooser_.reset();
    ArtistChoices& choices = pages_->choices();
    if (onlyAlbum && !album.empty()) {
        (void)choices.choose(name, album, choice);
    } else {
        if (choices.hasForAlbum(name, album)) (void)choices.choose(name, album, {});   // it would go before the general one
        (void)choices.choose(name, std::nullopt, choice);
    }
    pages_->choicesChanged();
    view_.closeChooser();
}

void BiographyPanel::chooserClosed() { chooser_.reset(); }
JL_COMPONENT_END
