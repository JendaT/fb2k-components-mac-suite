//
//  ViewFollow.h
//  foo_wave_seekbar_mac
//
//  The part of the track the seekbar shows: zoomed about the pointer, panned,
//  and kept on the playback cursor in the two follow modes. In FollowCursor
//  the cursor stays at the spot where it came into view, or where the user
//  put it with a click, a jump or a move of the view.
//
//  Positions and spots are fractions, of the track and across the waveform.
//  Times are in seconds of one clock, the caller's.
//

#pragma once

#include "wave_seekbar/SeekbarSettings.h"
#include "wave_seekbar/ZoomRange.h"

#include <cmath>
#include <cstddef>

JL_COMPONENT_BEGIN(wave_seekbar)

class ViewFollow {
public:
    // A wheel notch is one line; precise scrolling comes in points
    static constexpr double kZoomOctavesPerLine = 0.25;     // ~1.19x per notch
    static constexpr double kZoomOctavesPerPoint = 0.01;    // 2x per 100 pt
    static constexpr double kPanPointsPerLine = 10.0;
    static constexpr double kSettledSeconds = 0.25;         // without a zoom, before more than the view is built
    static constexpr double kJumpShowsSeconds = 2.0;        // a jump not shown by then never will be

    static double wheelFactor(double away, bool precise) {
        return std::exp2(away * (precise ? kZoomOctavesPerPoint : kZoomOctavesPerLine));
    }

    const ZoomRange &range() const { return _zoom; }

    // As stored now. Without zoom the whole track shows.
    void configure(bool zoomEnabled, int followMode);
    int mode() const { return _mode; }
    // Zoomed in with a follow mode on
    bool following() const { return _enabled && _zoom.zoomed() && _mode != settings::FollowNone; }
    bool centred() const { return following() && _mode == settings::FollowCentre; }
    // Another track, or the way back from a zoom
    void reset() { _zoom.reset(); }

    // Moves the view with the cursor, by whole pixels of a waveform `pixels`
    // wide. `shownOutput`: MixerController::shownOutput() now.
    void follow(double position, double pixels, double now, double shownOutput);

    // The cursor is kept at `spot` once a jump or click of ours shows,
    // wherever it lands. Until then the view follows what is heard as before:
    // through the loop DSP the jump is heard 0.1-0.2 s after the click, and
    // moving the spot at once slid the old position under the mouse and back
    // (and could push the landing out of view, which stops following).
    void holdSpot(double spot, double now);
    // The cursor stays at its spot through a jump
    void holdFollowSpot(double now) { if (_spotSet) holdSpot(_spot, now); }
    // The DSP took the jump the spot is held for: it is heard from this output time on
    void jumpTaken(double from) { if (!std::isnan(_jumpSpot)) _jumpFrom = from; }
    // A seek shows at once
    void seekShown() { if (!std::isnan(_jumpSpot)) takeJumpSpot(); }
    // A click that shows at once
    void setSpot(double spot);

    // The user's own moves; the cursor is kept where it is after them, if it
    // is in view. `maxZoom`: maxZoomFor() the track.
    void zoomBy(double factor, double across, double position, double maxZoom, double pixels, double now,
                double shownOutput);
    // Nothing (false) in a centred view, which the cursor holds in place
    bool panBy(double across, double position);
    // The zoom has not changed for a while
    bool settled(double now) const { return now - _lastZoomChange > kSettledSeconds; }

private:
    void takeJumpSpot();
    void takeFollowSpot(double position);

    ZoomRange _zoom;
    bool _enabled = false;
    int _mode = settings::FollowNone;
    double _spot = 0.5;
    bool _spotSet = false;
    // The spot to keep the cursor at once the jump shows (NAN: none), the DSP
    // output time it shows from (NAN: not taken yet), when it was asked for;
    // the spot just taken is kept even with the cursor out of view
    double _jumpSpot = NAN;
    double _jumpFrom = NAN;
    double _jumpAt = 0.0;
    bool _spotJustSet = false;
    double _lastZoomChange = 0.0;
};

JL_COMPONENT_END
