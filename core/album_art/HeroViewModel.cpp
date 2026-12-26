#include "album_art/HeroViewModel.h"
#include "album_art/SlideshowGate.h"

JL_COMPONENT_BEGIN(album_art)

Font heroFont(const HeroFont& f) {
    Font font{.size = f.size};
    switch (f.weight) {
        case HeroWeight::Regular: font.weight = 400; break;
        case HeroWeight::Medium: font.weight = 500; break;
        case HeroWeight::Semibold: font.weight = 600; break;
        case HeroWeight::Bold: font.weight = 700; break;
    }
    return font;
}

bool HeroViewModel::setText(HeroText text) {
    if (text == text_) return false;
    text_ = std::move(text);
    return true;
}

void HeroViewModel::setPages(std::vector<std::string> names, std::size_t current) {
    pages_ = std::move(names);
    currentPage_ = current;
    evaluateSlideshow();
}

void HeroViewModel::showArt(bool hasArt, std::optional<double> coverAspect) {
    hasArt_ = hasArt && coverAspect;
    hasTrack_ = true;
    aspect_ = coverAspect.value_or(1);
    if (!coverAspect) setPages({}, 0);
    evaluateSlideshow();
}

bool HeroViewModel::showCover(double aspect) {
    if (!hasArt_) return false;
    aspect_ = aspect;
    evaluateSlideshow();
    return true;
}

void HeroViewModel::showNoTrack() {
    hasArt_ = hasTrack_ = false;
    aspect_ = 1;
    text_ = {.title = kNotPlaying, .artist = {}, .album = {}};
    setPages({}, 0);
}

std::string HeroViewModel::spokenCover() const {
    if (!hasTrack_) return {};
    if (!hasArt_) return kNoArtwork;
    return currentPage_ < pages_.size() ? pages_[currentPage_] : "Cover";
}

const HeroLayout& HeroViewModel::layOut(double width, double height, TextMeasurer& measurer) {
    HeroLayoutInput in;
    in.width = width;
    in.height = height;
    in.imageAspect = aspect_;
    in.hasTitle = !text_.title.empty();
    in.hasArtist = !text_.artist.empty();
    in.hasAlbum = !text_.album.empty();
    in.pageCount = hasArt_ ? static_cast<int>(std::max<std::size_t>(1, pages_.size())) : 1;
    layout_ = heroLayout(in);
    const bool roomForTwo = layout_.sizeClass == HeroClass::Large && !layout_.title.empty() && (layout_.mode == HeroMode::Stacked || layout_.mode == HeroMode::SideBySide);
    if (roomForTwo && measurer.measure(text_.title, heroFont(layout_.titleFont)).width > layout_.textWidth) {
        in.titleLines = 2;
        layout_ = heroLayout(in);
    }
    return layout_;
}

bool HeroViewModel::setPointerOverCover(bool over) {
    if (pointerOverCover_ == over) return false;
    pointerOverCover_ = over;
    evaluateSlideshow();
    return true;
}

// Slideshow

void HeroViewModel::setSlideshowOn(bool on) {
    slideshowOn_ = on;
    evaluateSlideshow();
}

void HeroViewModel::setSlideshowInterval(double seconds) {
    if (interval_ == seconds) return;
    interval_ = seconds;
    restartSlideshow();
}

void HeroViewModel::setFooterIdle(bool idle) {
    footerIdle_ = idle;
    evaluateSlideshow();
}

void HeroViewModel::setMenuOpen(bool open) {
    menuOpen_ = open;
    evaluateSlideshow();
}

void HeroViewModel::setOtherMenuOpen(bool open) {
    otherMenuOpen_ = open;
    evaluateSlideshow();
}

bool HeroViewModel::slideshowMayRun() const {
    const Surroundings around = client_.surroundings();
    return slideshowShouldRun({.enabled = slideshowOn_, .imageCount = hasArt_ ? pages_.size() : 0, .inWindow = around.inWindow, .hidden = around.hidden,
                               .windowVisible = around.windowVisible, .pointerOverCover = pointerOverCover_, .footerIdle = footerIdle_,
                               .menuOpen = menuOpen_ || otherMenuOpen_, .sheetAttached = around.sheetAttached});
}

void HeroViewModel::evaluateSlideshow() {
    const bool run = slideshowMayRun();
    if (run && !timer_) startTimer();
    else if (!run) timer_.reset();
}

void HeroViewModel::startTimer() {
    const double seconds = std::max(kShortestInterval, interval_);
    timer_ = executor_->every(Millis(std::llround(seconds * 1000)), Millis(std::llround(seconds * 100)), [this] {
        // Not every change is announced, so look again
        if (slideshowMayRun()) client_.slideshowTick();
        else timer_.reset();
    });
}

void HeroViewModel::restartSlideshow() {
    timer_.reset();
    evaluateSlideshow();
}

void HeroViewModel::stopSlideshow() {
    timer_.reset();
    slideshowOn_ = false;
}

JL_COMPONENT_END
