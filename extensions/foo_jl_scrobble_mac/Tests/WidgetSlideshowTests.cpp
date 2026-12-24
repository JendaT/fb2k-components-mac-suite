//
//  WidgetSlideshowTests.cpp
//  foo_jl_scrobble_mac
//
//  Unit tests for WidgetSlideshow (next screen, screen mask, intervals).
//

#include "../src/Core/WidgetSlideshow.h"

#include "common/tests/Check.h"

using namespace jl::scrobble::WidgetSlideshow;

// Slideshow: next screen
TEST(slideshow_next) {
    int all = kAllScreensMask;

    CHECK_EQ(nextScreen(RecentTracks, all, true), TopAlbums);  // tracks -> albums
    CHECK_EQ(nextScreen(TopAlbums, all, true), TopArtists);  // albums -> artists
    CHECK_EQ(nextScreen(TopArtists, all, true), TopTracks);  // artists -> top tracks
    CHECK_EQ(nextScreen(TopTracks, all, true), RecentTracks);  // wraps to recent tracks

    // Single screen: nothing else qualifies
    CHECK_EQ(nextScreen(TopArtists, screenBit(TopArtists), true), TopArtists);  // single screen stays

    // Gaps are skipped
    int gaps = screenBit(RecentTracks) | screenBit(TopTracks);
    CHECK_EQ(nextScreen(RecentTracks, gaps, true), TopTracks);  // skips unchecked screens
    CHECK_EQ(nextScreen(TopTracks, gaps, true), RecentTracks);  // gap wrap

    // Current screen not in the mask
    CHECK_EQ(nextScreen(TopAlbums, gaps, true), TopTracks);  // current not in mask
    CHECK_EQ(nextScreen(TopArtists, screenBit(TopAlbums), true), TopAlbums);  // moves to the only checked screen

    // Charts disallowed (Show Stats off)
    CHECK_EQ(nextScreen(TopAlbums, all, false), RecentTracks);  // charts skipped
    CHECK_EQ(nextScreen(RecentTracks, all, false), RecentTracks);  // only recent tracks left: stays
    // no screen qualifies: stays
    CHECK(nextScreen(RecentTracks, screenBit(TopAlbums) | screenBit(TopTracks), false) == RecentTracks);
    // no screen qualifies on a chart screen: stays
    CHECK_EQ(nextScreen(TopArtists, screenBit(TopAlbums), false), TopArtists);
}

// Slideshow: screen mapping and mask
TEST(slideshow_mask) {
    CHECK_EQ(screenFor(true, 2), RecentTracks);  // tracks mode ignores chart type
    CHECK_EQ(screenFor(false, 0), TopAlbums);  // albums
    CHECK_EQ(screenFor(false, 1), TopArtists);  // artists
    CHECK_EQ(screenFor(false, 2), TopTracks);  // top tracks
    CHECK_EQ(screenFor(false, 7), TopAlbums);  // out-of-range type falls back to albums
    CHECK_EQ(chartTypeForScreen(TopArtists), 1);  // screen -> chart type
    CHECK(isChartScreen(TopAlbums) && !isChartScreen(RecentTracks));  // chart screen test

    CHECK_EQ(toggledMask(kAllScreensMask, TopArtists), 0xB);  // uncheck one
    CHECK_EQ(toggledMask(0xB, TopArtists), kAllScreensMask);  // check it again
    // last checked screen stays checked
    CHECK_EQ(toggledMask(screenBit(TopTracks), TopTracks), screenBit(TopTracks));
    // check a second screen
    CHECK(toggledMask(screenBit(TopTracks), RecentTracks) == (screenBit(TopTracks) | screenBit(RecentTracks)));
    CHECK_EQ(toggledMask(0x3, 9), 0x3);  // unknown screen ignored

    CHECK_EQ(sanitizeMask(0), kAllScreensMask);  // empty mask means all
    CHECK_EQ(sanitizeMask(0x5), 0x5);  // valid mask kept
    CHECK_EQ(sanitizeMask(0x30), kAllScreensMask);  // unknown bits only means all
    CHECK_EQ(sanitizeMask(0x32), 0x2);  // unknown bits dropped
    CHECK_EQ(sanitizeMask(-1), kAllScreensMask);  // negative keeps known bits
}

// Slideshow: intervals
TEST(slideshow_interval) {
    CHECK_EQ(kSlideshowIntervalCount, 12);  // twelve choices
    CHECK_EQ(sanitizeInterval(30), 30);  // default kept
    CHECK_EQ(sanitizeInterval(5), 5);  // shortest kept
    CHECK_EQ(sanitizeInterval(3600), 3600);  // hour kept
    CHECK_EQ(sanitizeInterval(0), kDefaultInterval);  // zero -> default
    CHECK_EQ(sanitizeInterval(7), kDefaultInterval);  // unlisted -> default
    CHECK_EQ(sanitizeInterval(-60), kDefaultInterval);  // negative -> default
    CHECK_EQ(kDefaultInterval, 30);  // default is 30 s

    CHECK_EQ(intervalLabel(5), "5 s");  // 5 s
    CHECK_EQ(intervalLabel(30), "30 s");  // 30 s
    CHECK_EQ(intervalLabel(60), "1 min");  // 1 min
    CHECK_EQ(intervalLabel(240), "4 min");  // 4 min
    CHECK_EQ(intervalLabel(600), "10 min");  // 10 min
    CHECK_EQ(intervalLabel(3600), "1 hour");  // 1 hour
    for (int i = 0; i < kSlideshowIntervalCount; i++) {
        CHECK(intervalLabel(kSlideshowIntervals[i]).size() > 0);  // every choice has a label
    }
}
