#include "wave_seekbar/ViewFollow.h"

#include <algorithm>

JL_COMPONENT_BEGIN(wave_seekbar)

void ViewFollow::configure(bool zoomEnabled, int followMode) {
    _enabled = zoomEnabled;
    if (!_enabled) _zoom.reset();
    _mode = followMode;
    if (_mode != settings::FollowCentre) _zoom.clampToTrack();
}

void ViewFollow::follow(double position, double pixels, double now, double shownOutput) {
    if (!following()) return;
    const double grid = pixels >= 1.0 ? _zoom.span() / pixels : 0.0;
    position = std::clamp(position, 0.0, 1.0);
    if (_mode == settings::FollowCentre) {
        _zoom.centreOn(position, grid);
        return;
    }
    // A jump or click of ours: its spot once the jump shows (a splice when it
    // is heard; a seek says so with seekShown), wherever the cursor lands
    if (!std::isnan(_jumpSpot)) {
        if (now - _jumpAt > kJumpShowsSeconds) {
            _jumpSpot = NAN;    // turned down and dropped, or a seek from elsewhere
        } else if (std::isfinite(_jumpFrom) && std::isfinite(shownOutput) && shownOutput >= _jumpFrom) {
            takeJumpSpot();
        }
    }
    // Held where it is while in view; where it comes into view next time
    const double across = _zoom.acrossOf(position);
    if ((across < 0.0 || across > 1.0) && !_spotJustSet) {
        _spotSet = false;
        return;
    }
    _spotJustSet = false;
    if (!_spotSet) setSpot(across);
    _zoom.followAt(position, _spot, grid);
}

void ViewFollow::holdSpot(double spot, double now) {
    if (!following() || _mode == settings::FollowCentre || !std::isfinite(spot)) return;
    _jumpSpot = std::clamp(spot, 0.0, 1.0);
    _jumpFrom = NAN;
    _jumpAt = now;
}

void ViewFollow::setSpot(double spot) {
    _spot = spot;
    _spotSet = true;
}

void ViewFollow::takeJumpSpot() {
    setSpot(_jumpSpot);
    _spotJustSet = true;
    _jumpSpot = NAN;
    _jumpFrom = NAN;
}

void ViewFollow::takeFollowSpot(double position) {
    _jumpSpot = NAN;    // the user's move wins over a jump's spot on its way
    const double across = _zoom.acrossOf(std::clamp(position, 0.0, 1.0));
    _spotSet = across >= 0.0 && across <= 1.0;
    if (_spotSet) _spot = across;
}

void ViewFollow::zoomBy(double factor, double across, double position, double maxZoom, double pixels, double now,
                        double shownOutput) {
    // Centred, it zooms about the cursor and stays centred
    const double about = centred() ? _zoom.acrossOf(std::clamp(position, 0.0, 1.0)) : across;
    _zoom.zoomBy(factor, about, maxZoom);
    _lastZoomChange = now;
    follow(position, pixels, now, shownOutput);
    takeFollowSpot(position);
}

bool ViewFollow::panBy(double across, double position) {
    if (centred()) return false;
    _zoom.panBy(across);
    takeFollowSpot(position);
    return true;
}

JL_COMPONENT_END
