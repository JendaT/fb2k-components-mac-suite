#include "album_art/HeroImageSet.h"
#include "album_art/ArtworkType.h"

JL_COMPONENT_BEGIN(album_art)

void HeroImageSet::clearShown() {
    ++artSet_;
    hasArt_ = false;
    types_.clear();
    bytes_ = nullptr;
    decoded_.clear();
    decoding_.clear();
    shown_ = wanted_ = -1;
    wantedBySlideshow_ = false;
}

void HeroImageSet::clear() {
    clearShown();
    fetch_.reset();
}

void HeroImageSet::beginFetch() { fetch_.emplace(); }

void HeroImageSet::noArt() {
    if (!fetch_) return;
    fetch_->started = true;
    clearShown();
}

void HeroImageSet::start(const std::vector<int>& available, int type, SharedBytes bytes, AnyPicture picture) {
    if (!fetch_) return;
    clearShown();                                                    // what is being decoded now read the previous pictures' bytes
    fetch_->started = true;
    types_ = fetch_->available.value_or(available);
    std::erase_if(types_, [&](int t) { return fetch_->missing.contains(t); });
    if (!has(type)) types_.insert(std::ranges::lower_bound(types_, type), type);
    bytes_ = fetch_->bytes;
    (*bytes_)[type] = std::move(bytes);
    decoded_[type] = std::move(picture);
    shown_ = type;
    hasArt_ = true;
}

void HeroImageSet::received(const std::vector<int>& available, int type, SharedBytes bytes) {
    if (!fetch_) return;
    fetch_->available = available;
    const bool here = bytes != nullptr;
    if (here) (*fetch_->bytes)[type] = std::move(bytes);
    else fetch_->missing.insert(type);
    if (!fetch_->started || !hasArt_) return;
    if (!here) drop(type);
    else if (type == wanted_ || type == nextType()) requestDecode(type);
}

bool HeroImageSet::has(int type) const { return std::ranges::find(types_, type) != types_.end(); }

std::size_t HeroImageSet::indexOf(int type) const {
    const auto at = std::ranges::find(types_, type);
    return at == types_.end() ? 0 : static_cast<std::size_t>(at - types_.begin());
}

std::vector<std::string> HeroImageSet::pageNames() const {
    std::vector<std::string> names;
    for (int type : types_) names.emplace_back(artworkTypeName(static_cast<ArtworkType>(type)));
    return names;
}

int HeroImageSet::nextType() const {
    if (types_.size() < 2 || shown_ < 0) return -1;
    return types_[heroStep(currentPage(), types_.size(), 1)];
}

void HeroImageSet::drop(int type) {
    if (!has(type) || type == shown_) return;
    std::erase(types_, type);
    bytes_->erase(type);
    decoded_.erase(type);
    if (wanted_ == type) wanted_ = -1;
    client_.typesChanged();
    client_.showPages();
    decodeAhead();
}

void HeroImageSet::decodeAhead() {
    if (const int next = nextType(); next >= 0) requestDecode(next);
}

void HeroImageSet::requestDecode(int type) {
    if (!hasArt_ || decoded_.contains(type) || decoding_.contains(type)) return;
    const auto bytes = bytes_->find(type);
    if (bytes == bytes_->end()) return;                            // their arrival asks again
    decoding_.insert(type);
    client_.decode(type, bytes->second);
}

void HeroImageSet::decoded(int type, AnyPicture picture) {
    decoding_.erase(type);
    if (!hasArt_ || !has(type)) return;
    if (!picture) return drop(type);
    decoded_[type] = picture;
    if (type != wanted_) return prune();
    if (wantedBySlideshow_ && !client_.slideshowMayStep()) {
        wanted_ = -1;
        return prune();
    }
    show(type, picture, wantedBySlideshow_);
}

void HeroImageSet::prune() {
    if (types_.empty()) return;
    std::set<int> keep;
    for (std::size_t index : heroKeepDecoded(currentPage(), types_.size())) keep.insert(types_[index]);
    if (wanted_ >= 0) keep.insert(wanted_);
    std::erase_if(decoded_, [&](const auto& entry) { return !keep.contains(entry.first); });
}

void HeroImageSet::goTo(int type, bool bySlideshow) {
    if (!hasArt_ || !has(type)) return;
    if (type == shown_) {
        wanted_ = -1;
        return;
    }
    if (const auto ready = decoded_.find(type); ready != decoded_.end()) {
        const AnyPicture picture = ready->second;
        return show(type, picture, bySlideshow);
    }
    wanted_ = type;
    wantedBySlideshow_ = bySlideshow;
    requestDecode(type);
}

void HeroImageSet::show(int type, const AnyPicture& picture, bool bySlideshow) {
    shown_ = type;
    wanted_ = -1;
    wantedBySlideshow_ = false;
    client_.showPages();
    client_.showCover(picture, bySlideshow ? HeroTransition::Slideshow : HeroTransition::Step);
    prune();
    decodeAhead();
}

void HeroImageSet::step(int by) {
    if (!hasArt_ || types_.size() < 2) return;
    const int from = wanted_ >= 0 && !wantedBySlideshow_ ? wanted_ : shown_;
    const int type = types_[heroStep(indexOf(from), types_.size(), by)];
    client_.restartSlideshow();
    goTo(type, false);
}

void HeroImageSet::showPage(std::size_t page) {
    if (!hasArt_ || page >= types_.size()) return;
    const int type = types_[page];
    client_.restartSlideshow();
    goTo(type, false);
}

void HeroImageSet::showType(int type) {
    client_.restartSlideshow();
    goTo(type, false);
}

void HeroImageSet::slideshowTick() {
    if (!hasArt_ || types_.size() < 2 || wanted_ >= 0) return;
    goTo(nextType(), true);
}

JL_COMPONENT_END
