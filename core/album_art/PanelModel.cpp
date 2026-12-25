#include "album_art/PanelModel.h"
#include "album_art/HeroImageSizes.h"

JL_COMPONENT_BEGIN(album_art)

std::shared_ptr<PanelModel> PanelModel::create(PanelParts parts, PanelOptions options) {
    std::shared_ptr<PanelModel> model(new PanelModel(std::move(parts), std::move(options)));
    model->settingsToken_ = model->parts_.settingsChanged.add([self = model.get()] { self->readSettings(); });
    return model;
}

PanelModel::PanelModel(PanelParts parts, PanelOptions options)
    : parts_(std::move(parts)), options_(std::move(options)), decodes_(parts_.executor->makeLane("albumart.decode", Priority::Utility)), type_(options_.type), images_(*this) {
    view_ = resolveView(options_.view, options_.typeGiven, storedChoice());
    slideshow_ = storedSlideshow(*parts_.settings);
}

PanelModel::~PanelModel() { stopFetch(); }

void PanelModel::viewMade() {
    made_ = true;
    parts_.view->setTypeName(artworkTypeName(type_));
    if (view_ != ViewChoice::Hero) return;
    hero_ = true;
    parts_.view->installHero(slideshow_);
}

void PanelModel::showFirstTrack() {
    if (const PanelTrack track = hostTrack()) showTrack(track);
}

// Settings and views

void PanelModel::readSettings() {
    slideshow_ = storedSlideshow(*parts_.settings);
    if (hero_) parts_.view->setSlideshow(slideshow_);
    if (!sessionView_ && !viewParamDecides(options_.view, options_.typeGiven)) requestView(resolveView(std::nullopt, false, storedChoice()));
}

// A turn later: the choice usually comes from a menu that the Hero view is still in, and the switch removes that view.
void PanelModel::requestView(ViewChoice view) {
    parts_.executor->postMain([weak = weak_from_this(), view] {
        if (const auto self = weak.lock(); self && !self->closing()) self->switchTo(view);
    });
}

void PanelModel::chooseView(ViewChoice view) {
    if (viewParamDecides(options_.view, options_.typeGiven)) {
        sessionView_ = true;
        requestView(view);
        return;
    }
    storeView(*parts_.settings, options_.slot, view);
    parts_.settingsChanged.notify();
}

void PanelModel::switchTo(ViewChoice view) {
    if (view == view_) return;
    view_ = view;
    if (!made_) return;
    stopFetch();
    nextGeneration();
    if (view == ViewChoice::Hero) {
        hero_ = true;
        parts_.view->installHero(slideshow_);
    } else {
        hero_ = false;
        parts_.view->removeHero();
        images_.clear();
        pending_ = false;
    }
    const PanelTrack track = hostTrack();
    if (!track) noTrack();
    else if (hero_) heroShow(track, true, false);
    else showTrack(track);
}

// Tracks

void PanelModel::trackSourceChanged() {
    if (const PanelTrack track = hostTrack()) showTrack(track);
    else noTrack();
}

void PanelModel::showTrack(const PanelTrack& track) {
    if (closing()) return;
    if (hero_) return heroShow(track, false, false);
    if (track_ != track) {
        track_ = track;
        parts_.view->clearSearch();
    }
    fetchClassic();
}

void PanelModel::noTrack() {
    stopFetch();
    nextGeneration();
    track_ = nullptr;
    parts_.view->clearSearch();
    availableTypes_.clear();
    if (hero_) {
        pending_ = false;
        images_.clear();
        parts_.view->showNoTrack(HeroTransition::Track);
        return;
    }
    parts_.view->showImage(nullptr);
    parts_.view->setArrows(false);
    parts_.view->redraw();
}

void PanelModel::releaseTracks() {
    track_ = nullptr;
    nextGeneration();
    if (hero_) parts_.view->stopSlideshow();
    images_.clear();
    pending_ = false;
}

bool PanelModel::showsTrackArt() const { return hero_ && track_ && images_.startKnown() && heroGeneration_ == generation_; }

void PanelModel::playingTrackInfoChanged() {
    if (showsTrackArt()) updateText();
}

void PanelModel::updateText() {
    if (hero_ && track_) parts_.view->setHeroText(parts_.host->text(track_));
}

void PanelModel::refresh() {
    if (closing()) return;
    if (!track_) {
        if (!hero_) parts_.view->showImage(nullptr);
        return;
    }
    if (hero_) heroShow(track_, true, true);
    else fetchClassic();                                           // the types too: it may overtake a fetch that would have brought them
}

// Fetches

void PanelModel::nextGeneration() { latest_->store(++generation_); }

void PanelModel::stopFetch() {
    if (auto running = std::exchange(running_, {}).lock()) parts_.host->stop(std::move(running));
}

std::shared_ptr<PanelFetch> PanelModel::beginFetch() {
    if (closing()) return nullptr;
    std::shared_ptr<PanelFetch> fetch = parts_.host->fetch(track_);
    if (!fetch) return nullptr;
    stopFetch();
    running_ = fetch;
    nextGeneration();
    return fetch;
}

void PanelModel::fetchClassic() {
    const std::shared_ptr<PanelFetch> fetch = beginFetch();
    if (!fetch) return;
    parts_.host->run([fetch, type = type_, generation = generation_, weak = weak_from_this(), pictures = parts_.pictures, executor = parts_.executor, &gate = parts_.gate] {
        if (fetch->over()) return;
        std::vector<int> available = fetch->types();
        if (fetch->over()) return;
        SharedBytes bytes = fetch->picture(type);
        AnyPicture picture = bytes ? pictures->whole(std::move(bytes)) : nullptr;
        if (fetch->over()) return;
        // Never the fetch: its track and its place go with this task
        executor->postMain([weak, generation, &gate, available = std::move(available), picture = std::move(picture)] {
            const auto self = weak.lock();
            if (!self || gate.isShuttingDown() || self->generation_ != generation) return;
            self->availableTypes_ = available;
            self->parts_.view->setArrows(available.size() > 1);
            self->parts_.view->showImage(picture);
            self->parts_.view->setTypeName(artworkTypeName(self->type_));
        });
    });
}

// Hidden, the fetch waits, and what is on screen stays until the new picture is there. After "Not Playing" the track's text
// shows at once over the placeholder; from another track, text and cover change together.
void PanelModel::heroShow(const PanelTrack& track, bool forced, bool keepType) {
    if (closing()) return;
    const bool changed = track_ != track;
    if (!changed && !forced) return;
    if (changed) {
        track_ = track;
        parts_.view->clearSearch();
    }
    if (!parts_.view->heroShowsTrack()) {
        updateText();
        parts_.view->showHeroArt(nullptr, nullptr, HeroTransition::None);
    }
    const bool keep = keepType && !changed;
    if (parts_.view->heroShowable()) return fetchHero(keep);
    stopFetch();
    nextGeneration();
    if (changed) pendingKeepType_ = false;
    else if (!pending_) pendingKeepType_ = keep;
    pending_ = true;
}

void PanelModel::visibilityChanged() {
    if (pending_ && hero_ && parts_.view->heroShowable() && track_) fetchHero(pendingKeepType_);
}

void PanelModel::fetchHero(bool keepType) {
    const std::shared_ptr<PanelFetch> fetch = beginFetch();
    if (!fetch) return;
    pending_ = false;
    heroGeneration_ = generation_;
    images_.beginFetch();

    // Palette and backdrops always come from the track's start image; a refetch that keeps the shown one shows that first.
    const int keep = keepType ? images_.shownType() : -1;
    parts_.host->run([fetch, keep, start = options_.type, generation = generation_, weak = weak_from_this(), latest = latest_, decodes = decodes_,
                      pictures = parts_.pictures, executor = parts_.executor, &gate = parts_.gate] {
        const auto old = [latest, generation, &gate] { return gate.isShuttingDown() || latest->load() != generation; };
        if (fetch->over() || old()) return;
        // Neither this nor what it posts has the fetch: its track and its place go with this task
        const auto toMain = [weak, old, executor](std::function<void(PanelModel&)> then) {
            executor->postMain([weak, old, then = std::move(then)] {
                if (const auto self = weak.lock(); self && !old()) then(*self);
            });
        };
        fetch->hero(start, keep, [=](const std::vector<int>& available, int type, SharedBytes bytes, bool first, SharedBytes paletteBytes) {
            if (old()) return;
            if (!first) return toMain([=](PanelModel& self) { self.images_.received(available, type, bytes); });
            decodes->post([=] {
                if (old()) return;
                AnyPicture cover = bytes ? pictures->decode(bytes, kHeroDisplayPixels) : nullptr, art;
                if (cover) {
                    AnyPicture sample = paletteBytes ? pictures->decode(paletteBytes, kHeroThumbPixels) : nullptr;
                    if (!sample) sample = pictures->decode(bytes, kHeroThumbPixels);
                    art = pictures->art(sample ? sample : cover);
                }
                toMain([=](PanelModel& self) { self.heroStarted(available, type, bytes, cover, art); });
            });
        });
    });
}

void PanelModel::heroStarted(const std::vector<int>& available, int type, const SharedBytes& bytes, const AnyPicture& cover, const AnyPicture& art) {
    if (!hero_) return;
    if (!cover) {
        images_.noArt();
        availableTypes_.clear();
        updateText();
        parts_.view->showHeroArt(nullptr, nullptr, HeroTransition::Track);
        return;
    }
    images_.start(available, type, bytes, cover);
    typesChanged();
    updateText();
    showPages();
    parts_.view->showHeroArt(art, cover, HeroTransition::Track);
    parts_.view->restartSlideshow();
    images_.decodeAhead();
}

void PanelModel::showPages() { parts_.view->setHeroPages(images_.pageNames(), images_.currentPage()); }

// The bytes are those of the pictures shown now, which may still be the previous track's while a new fetch is out: the result
// lands only there.
void PanelModel::decode(int type, SharedBytes bytes) {
    const HeroDecodeTicket asked{generation_, images_.artSet()};
    decodes_->post([=, weak = weak_from_this(), latest = latest_, pictures = parts_.pictures, executor = parts_.executor, &gate = parts_.gate] {
        if (gate.isShuttingDown() || latest->load() != asked.generation) return;
        const AnyPicture picture = pictures->decode(bytes, kHeroDisplayPixels);
        executor->postMain([=, &gate] {
            const auto self = weak.lock();
            if (self && !gate.isShuttingDown() && heroDecodeLands(asked, self->generation_, self->images_.artSet())) self->images_.decoded(type, picture);
        });
    });
}

// Classic's types, and the menu

void PanelModel::stepType(int by) {
    if (const auto type = typeBeside(availableTypes_, static_cast<int>(type_), by)) changeType(*type);
}

void PanelModel::changeType(int type) {
    type_ = static_cast<ArtworkType>(type);
    parts_.view->setTypeName(artworkTypeName(type_));
    parts_.view->setArrows(availableTypes_.size() > 1);
    refresh();
}

std::vector<MenuItem> PanelModel::menu(bool online, bool saveRemembered) const {
    return artMenu({.hero = hero_, .heroTypes = images_.types(), .heroShown = images_.shownType(), .classicType = type_, .slideshow = slideshow_,
                    .hasTrack = track_ != nullptr, .online = online, .saveRemembered = saveRemembered});
}

void PanelModel::choose(int menuId) {
    using What = ArtMenuChoice::What;
    const ArtMenuChoice choice = artMenuChoice(menuId);
    switch (choice.what) {
        case What::None: return;
        case What::View: return chooseView(static_cast<ViewChoice>(choice.value));
        case What::HeroType: return images_.showType(choice.value);
        case What::ClassicType: return changeType(choice.value);
        case What::Slideshow:
            storeSlideshowOn(*parts_.settings, !slideshow_.on);
            return parts_.settingsChanged.notify();
        case What::Interval:
            storeSlideshowSeconds(*parts_.settings, choice.value);
            return parts_.settingsChanged.notify();
        case What::FetchMissing: return parts_.view->fetchMissing();
        case What::ResetSaveOptions: return parts_.view->resetSaveOptions();
        case What::Refresh:
            if (track_) refresh();
            return;
    }
}

JL_COMPONENT_END
