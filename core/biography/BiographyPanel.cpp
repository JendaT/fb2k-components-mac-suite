#include "biography/BiographyPanel.h"
#include "biography/BiographyText.h"
#include "biography/CreditText.h"
#include "biography/Names.h"
#include <algorithm>
JL_COMPONENT_BEGIN(biography)
namespace {
constexpr Millis kSettle{300};                                     // while the user skips through tracks
constexpr Millis kNoSpinner{200};                                  // what is kept comes sooner
}

BiographyPanel::BiographyPanel(PanelView& view, std::shared_ptr<ArtistPages> pages, std::shared_ptr<Executor> executor)
    : view_(view), pages_(std::move(pages)), executor_(std::move(executor)) {}

void BiographyPanel::open() { showMessage(emptyMessage({}), false); }

bool BiographyPanel::shows(const std::optional<ArtistQuery>& track) const {
    return track.has_value() == track_.has_value() && (!track || track->lookupKey() == track_->lookupKey());
}

void BiographyPanel::setTrack(const std::optional<ArtistQuery>& track) {
    settle_.reset();                                               // first: there and back at once ends here
    next_.reset();
    if (shows(track) && (back_.empty() || track == track_)) {      // also after an error
        track_ = track;                                            // its title and its other artists may be new
        return;
    }
    next_ = track;
    if (stays_ || !visible_) return;
    if (!track || track->artists.empty()) { start(track); return; }
    settle_ = executor_->after(kSettle, [this, track] { start(track); }, WhileTracking::Wait);
}

void BiographyPanel::start(std::optional<ArtistQuery> track) {
    next_.reset();
    track_ = query_ = track;
    back_.clear();
    if (artist().empty()) {
        interest_.reset();
        view_.showBack({});
        key_.clear();
        told_.reset();
        who_.reset();
        showMessage(track ? std::string(kNoArtistTag) : emptyMessage({}), false);
        return;
    }
    lookUp();
}

void BiographyPanel::setVisible(bool on) {
    if (on == visible_) return;
    visible_ = on;
    if (!on) {
        settle_.reset();
        spinner_.reset();
        interest_.reset();
    } else if (next_ && !stays_) {
        start(*next_);
    } else if (!artist().empty()) {
        if (told_ && !told_->pending()) { resumes_ = true; ask(); }
        else lookUp();
    }
}

void BiographyPanel::showAgain() {
    if (shown_ == Shown::Page) showPage();
}

void BiographyPanel::lookUp() {
    view_.showBack(back_.empty() ? std::string() : backTitle(back_.back().artists.front().name));
    key_.clear();
    told_.reset();
    shown_ = Shown::Before;
    spinner_ = executor_->after(kNoSpinner, [this] { showLoading(); });
    resumes_ = false;
    ask();
}

void BiographyPanel::ask() {
    interest_ = pages_->show(*query_, [this](const ArtistPage& page) { told(page); });
}

// ---- Going on from there

void BiographyPanel::visit(ArtistQuery query) {
    back_.push_back(*query_);
    query_ = std::move(query);
    lookUp();
}

void BiographyPanel::pickSimilar(std::size_t index) {
    if (!page_ || index >= page_->similar.size() || artist().empty()) return;
    visit({.artists = {{.name = page_->similar[index].name}}});    // Last.fm's IDs are too often old or another artist's
}

void BiographyPanel::goBack() {
    if (back_.empty()) return;
    query_ = std::move(back_.back());
    back_.pop_back();
    lookUp();
}

void BiographyPanel::stay(bool on) {
    stays_ = on;
    if (on) settle_.reset();
    else if (next_) setTrack(std::optional<ArtistQuery>(*next_));
}

void BiographyPanel::told(const ArtistPage& page) {
    if (resumes_ && page.pending()) return;
    resumes_ = false;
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
    resumes_ = false;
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

// ---- The context menus

std::vector<MenuItem> BiographyPanel::menu() {
    menu_ = {.page = told_ ? withTextOf(*told_, textOf_) : ArtistPage(), .back = back_.empty() ? std::string() : back_.back().artists.front().name,
             .hasArtist = !key_.empty(), .stays = stays_, .canChoose = !artist().empty() && pages_->choices().writable()};
    if (track_) for (const ArtistQuery::Credit& c : track_->artists) menu_.artists.push_back(c.name);
    const auto shown = std::ranges::find(menu_.artists, artist());
    menu_.artist = static_cast<std::size_t>(shown - menu_.artists.begin());
    menuPicture_.reset();
    return panelMenu(menu_);
}

std::vector<MenuItem> BiographyPanel::pictureMenu(std::size_t index) {
    if (!page_ || !told_ || index >= page_->images.size()) return menu();
    menu_ = {.page = *page_};
    menuPicture_ = {page_->images[index], page_->who, page_->hasMain && index == 0};
    return imageMenu(menuPicture_->image, *page_, menuPicture_->main);
}

void BiographyPanel::run(int command) {
    const MenuFacts facts = menu_;                                 // the view may ask for another one meanwhile
    const std::optional<MenuPicture> picture = menuPicture_;
    if (command >= kMenuArtist) {
        const std::size_t index = static_cast<std::size_t>(command - kMenuArtist);
        if (index >= facts.artists.size() || !track_) return;
        const auto found = std::ranges::find(track_->artists, facts.artists[index], &ArtistQuery::Credit::name);
        if (found == track_->artists.end() || facts.artists[index] == artist()) return;
        ArtistQuery query = *track_;                               // the album and the release are theirs too
        std::rotate(query.artists.begin(), query.artists.begin() + (found - track_->artists.begin()), query.artists.begin() + (found - track_->artists.begin()) + 1);
        back_.clear();
        query_ = track_;
        if (query == *track_) lookUp();
        else visit(std::move(query));
        return;
    }
    if (command >= kMenuLink) {
        const std::vector<ArtistLink> links = pageLinks(facts.page);
        if (const std::size_t index = static_cast<std::size_t>(command - kMenuLink); index < links.size()) view_.openPage(webUrl(links[index].url));
        return;
    }
    if (command >= kMenuText) { pickText(static_cast<BiographySource>(command - kMenuText)); return; }
    ArtistChoices& choices = pages_->choices();
    switch (command) {
        case kMenuBack: goBack(); break;
        case kMenuRefresh: if (!key_.empty()) pages_->refresh(key_); break;
        case kMenuStay: stay(!stays_); break;
        case kMenuChooseArtist: openChooser(); break;
        case kMenuCopyText: if (!facts.page.texts.empty()) view_.copyText(facts.page.texts.front().text); break;
        case kMenuPreferences: view_.openPreferences(); break;
        case kMenuShowHidden:
            (void)choices.showHidden(facts.page.who);
            pages_->choicesChanged();
            break;
        default: break;
    }
    if (!picture) return;
    const std::string id = pictureId(picture->image);
    switch (command) {
        case kMenuFullScreen:
            if (page_) pickImage(static_cast<std::size_t>(std::ranges::find(page_->images, id, pictureId) - page_->images.begin()));
            break;
        case kMenuMainPicture:
            (void)(picture->main ? choices.takeBackMain(picture->who) : choices.makeMain(picture->who.key(), id));
            pages_->choicesChanged();
            break;
        case kMenuHidePicture:
            (void)choices.hide(picture->who.key(), id, true);
            pages_->choicesChanged();
            break;
        case kMenuCopyPicture: view_.copyPicture(picture->image); break;
        case kMenuPicturePage: view_.openPage(webUrl(picture->image.credit.pageUrl)); break;
        default: break;
    }
}

// ---- Who the artist is

void BiographyPanel::openChooser() {
    if (artist().empty() || !pages_->choices().writable()) return;
    chooser_ = Chooser{.query = *query_, .who = told_ ? told_->who : ArtistIdentity{.name = artist(), .mbid = {}}, .found = {}, .rows = {}, .asking = {}};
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
    const bool hasForAlbum = choices.hasForAlbum(name, album);
    // Taken back is the choice that counts, also if that is the general one.
    if (onlyAlbum && !album.empty() && (hasForAlbum || choice.kind != ArtistChoices::Choice::Kind::NotMade)) {
        (void)choices.choose(name, album, choice);
    } else {
        if (hasForAlbum) (void)choices.choose(name, album, {});   // it would go before the general one
        (void)choices.choose(name, std::nullopt, choice);
    }
    pages_->choicesChanged();
    view_.closeChooser();
}

void BiographyPanel::chooserClosed() { chooser_.reset(); }
JL_COMPONENT_END
