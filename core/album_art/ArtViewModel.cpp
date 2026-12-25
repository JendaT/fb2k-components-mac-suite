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

void ArtViewModel::footerHeightChanged() {
    client_.redrawAll();
    client_.artPlaceChanged();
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
    const bool overBack = canStepBack_ && at.x < kArrowZone, overOn = canStepOn_ && at.x > client_.size().w - kArrowZone;
    if (std::exchange(overBack_, overBack) != overBack) client_.redraw(zone(-1));
    if (std::exchange(overOn_, overOn) != overOn) client_.redraw(zone(1));
    footer_.pointerMoved(at, client_.size(), *measurer_);
}

void ArtViewModel::press(Point at) {
    const Size size = client_.size();
    if (footer_.cancelAt(at, size, *measurer_)) return client_.cancelSearch();
    if (const auto thumbnail = footer_.thumbnailAt(at, size)) return client_.pickThumbnail(*thumbnail);
    if (!inside_) return;
    // Beside the footer too, where the arrows aren't drawn
    if (canStepBack_ && at.x < kArrowZone) client_.step(-1);
    else if (canStepOn_ && at.x > size.w - kArrowZone) client_.step(1);
}

// Places

Rect ArtViewModel::artPlace() const {
    const Size size = client_.size();
    return {0, 0, size.w, std::max(0.0, size.h - footer_.height())};
}

Rect ArtViewModel::zone(int direction) const {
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
        const Rect z = zone(d);
        const Point c{z.x + z.w / 2, z.h / 2};
        const double tip = c.x + d * kReach / 3, end = c.x - d * kReach / 3;
        out.push_back({.direction = d, .zone = z, .shade = kAll * (lit ? 0.6 : 0.4), .chevronOpacity = kAll * (lit ? 1.0 : 0.8),
                       .chevron = {{end, c.y - kReach / 2}, {tip, c.y}, {end, c.y + kReach / 2}}});
    }
    return out;
}

JL_COMPONENT_END
