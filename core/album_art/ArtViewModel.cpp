#include "album_art/ArtViewModel.h"

JL_COMPONENT_BEGIN(album_art)

void ArtViewModel::setCanStep(int direction, bool can) {
    (direction < 0 ? canStepBack_ : canStepOn_) = can && !hero_;
    client_.redrawAll();
}

void ArtViewModel::setDriveMissing(bool on) {
    driveMissing_ = on;
    client_.redrawAll();
}

void ArtViewModel::setHero(bool on) {
    hero_ = on;
    if (on) canStepBack_ = canStepOn_ = overBack_ = overOn_ = arrowsShown_ = false;
    client_.redrawAll();
}

// Pointer

void ArtViewModel::pointerEntered() {
    inside_ = true;
    if (hero_) return;
    arrowsShown_ = true;
    client_.redrawAll();
}

void ArtViewModel::pointerLeft() {
    inside_ = overBack_ = overOn_ = false;
    if (hero_) return;
    arrowsShown_ = false;
    client_.redrawAll();
}

void ArtViewModel::pointerMoved(Point at) {
    const bool above = at.y < artPlace().h;                         // not over the footer
    const bool overBack = canStepBack_ && above && at.x < kArrowZone, overOn = canStepOn_ && above && at.x > client_.size().w - kArrowZone;
    if (std::exchange(overBack_, overBack) != overBack) client_.redraw(arrowPlace(-1));
    if (std::exchange(overOn_, overOn) != overOn) client_.redraw(arrowPlace(1));
}

void ArtViewModel::press(Point at) {
    if (!inside_ || at.y >= artPlace().h) return;
    if (canStepBack_ && at.x < kArrowZone) client_.step(-1);
    else if (canStepOn_ && at.x > client_.size().w - kArrowZone) client_.step(1);
}

bool ArtViewModel::key(const KeyInput& key) {
    if (key.key != Key::Escape || footer_.state() == FooterState::Idle) return false;
    client_.closeFooter();
    return true;
}

// Places

Rect ArtViewModel::artPlace() const {
    const Size size = client_.size();
    return {0, 0, size.w, std::max(0.0, size.h - footer_.height(size.w, *measurer_))};
}

Rect ArtViewModel::footerRect() const {
    const Size size = client_.size();
    const double height = footer_.height(size.w, *measurer_);
    return height > 0 ? Rect{0, std::max(0.0, size.h - height), size.w, height} : Rect{};
}

std::string ArtViewModel::spokenPicture(bool there) const {
    if (driveMissing_) return kDriveNotAvailable;
    if (there) return typeName_.value_or("Cover");
    return typeName_ && !typeName_->empty() ? *typeName_ + ", " + kNoArtwork : kNoArtwork;
}

Rect ArtViewModel::arrowPlace(int direction) const {
    const Rect art = artPlace();
    return {direction < 0 ? 0 : art.w - kArrowZone, 0, kArrowZone, art.h};
}

Rect ArtViewModel::pictureRect(Size picture) const {
    Rect place = artPlace();
    if (square_) {
        const double side = std::min(place.w, place.h);
        place = {(place.w - side) / 2, (place.h - side) / 2, side, side};
    }
    return aspectFit(picture, place);
}

std::vector<ArtViewModel::Arrow> ArtViewModel::arrows() const {
    constexpr double kAll = 0.7, kReach = 16;                      // kReach: the chevron's height
    std::vector<Arrow> out;
    if (!inside_ || !arrowsShown_) return out;
    for (const int d : {-1, 1}) {
        if (!canStep(d)) continue;
        const bool lit = d < 0 ? overBack_ : overOn_;
        const Rect z = arrowPlace(d);
        const Point c{z.x + z.w / 2, z.h / 2};
        const double tip = c.x + d * kReach / 3, end = c.x - d * kReach / 3;
        out.push_back({.direction = d, .zone = z, .shade = kAll * (lit ? 0.6 : 0.4), .chevronOpacity = kAll * (lit ? 1.0 : 0.8),
                       .chevron = {{end, c.y - kReach / 2}, {tip, c.y}, {end, c.y + kReach / 2}}});
    }
    return out;
}

JL_COMPONENT_END
