//
//  WidgetSlideshow.h
//  foo_jl_scrobble_mac
//
//  Pure logic for the widget slideshow: which screen comes next, the
//  screen mask, and the interval choices. Foundation-only so it is
//  unit-testable; the controller owns the timer and the switching.
//

#pragma once

#import <Foundation/Foundation.h>

namespace WidgetSlideshow {

/// Screens the slideshow cycles through, in order. A chart screen maps to
/// chart type (Albums 0, Artists 1, Tracks 2) as `screen - 1`.
enum Screen : int {
    RecentTracks = 0,
    TopAlbums,
    TopArtists,
    TopTracks,
    Count
};

/// One bit per screen (bit n = screen n)
static const int kAllScreensMask = 0xF;

static const int kSlideshowIntervals[] = {5, 10, 15, 20, 30, 60, 120, 180, 240, 300, 600, 3600};
static const int kSlideshowIntervalCount =
    (int)(sizeof(kSlideshowIntervals) / sizeof(kSlideshowIntervals[0]));
static const int kDefaultInterval = 30;

inline bool isChartScreen(int screen) {
    return screen >= TopAlbums && screen < Count;
}

inline int chartTypeForScreen(int screen) {
    return screen - 1;
}

inline int screenBit(int screen) {
    return 1 << screen;
}

/// Stored mask limited to the known screens; an empty mask means all
inline int sanitizeMask(int64_t mask) {
    int m = (int)(mask & kAllScreensMask);
    return m == 0 ? kAllScreensMask : m;
}

/// Mask with `screen` flipped; unchanged if that would leave no screen
inline int toggledMask(int mask, int screen) {
    if (screen < 0 || screen >= Count) return mask;
    int m = (mask ^ screenBit(screen)) & kAllScreensMask;
    return m == 0 ? mask : m;
}

/// Screen the widget shows for its view mode and chart type
inline int screenFor(bool tracksMode, int chartType) {
    if (tracksMode) return RecentTracks;
    if (chartType < 0 || chartType > 2) chartType = 0;
    return TopAlbums + chartType;
}

/// First screen after `current` (cyclic) that is in `mask`; chart screens
/// are skipped when `chartsAllowed` is false. Returns `current` when no
/// other screen qualifies.
inline int nextScreen(int current, int mask, bool chartsAllowed) {
    if (current < 0 || current >= Count) current = RecentTracks;
    for (int step = 1; step < Count; step++) {
        int candidate = (current + step) % Count;
        if (!(mask & screenBit(candidate))) continue;
        if (!chartsAllowed && isChartScreen(candidate)) continue;
        return candidate;
    }
    return current;
}

/// Stored interval if it is one of the choices, else the default
inline int sanitizeInterval(int64_t seconds) {
    for (int i = 0; i < kSlideshowIntervalCount; i++) {
        if (kSlideshowIntervals[i] == seconds) return kSlideshowIntervals[i];
    }
    return kDefaultInterval;
}

/// Menu label: "5 s" ... "30 s", "1 min" ... "10 min", "1 hour"
inline NSString *intervalLabel(int seconds) {
    if (seconds < 60) {
        return [NSString stringWithFormat:@"%d s", seconds];
    }
    if (seconds < 3600) {
        return [NSString stringWithFormat:@"%d min", seconds / 60];
    }
    int hours = seconds / 3600;
    return hours == 1 ? @"1 hour" : [NSString stringWithFormat:@"%d hours", hours];
}

}  // namespace WidgetSlideshow
