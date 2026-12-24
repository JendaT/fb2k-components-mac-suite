//
//  WidgetLayoutTests.cpp
//  foo_jl_scrobble_mac
//
//  Unit tests for WidgetLayoutMath (album size solver, grid/bubble
//  geometry, aspect-fill crop, scroll clamping, footer text).
//

#include "scrobble/WidgetLayoutMath.h"

#include "common/tests/Check.h"

using namespace jl;
using namespace jl::scrobble;
using namespace jl::scrobble::WidgetLayout;

// albumSizeForWidth: clamped to [64, 150], closest to 130 target
TEST(albumSize) {
    for (double w = 100; w <= 2000; w += 50) {
        double size = albumSizeForWidth(w);
        CHECK(size >= kMinAlbumSize - 1e-9 && size <= kMaxAlbumSize + 1e-9);  // size within [min, max]
    }
    // 674pt: 5 per row -> (674 - 24) / 5 = 130 exactly
    CHECK_NEAR(albumSizeForWidth(674.0), 130.0, 1e-6);  // 5-across hits the 130 target
    // 5 or 6 across about equally far from 130: a target 1pt off would choose the other one
    CHECK_NEAR(albumSizeForWidth(738.5), (738.5 - 30) / 6, 1e-6);
    CHECK_NEAR(albumSizeForWidth(733.0), (733.0 - 24) / 5, 1e-6);
    // Narrow width: everything clamps to min
    CHECK_NEAR(albumSizeForWidth(100.0), kMinAlbumSize, 1e-6);  // narrow clamps to min
}

// Grid geometry: rows, height, centering, per-index rects
TEST(grid) {
    // width 500, album 100: (500+6)/(106) = 4 per row
    GridGeometry g = gridGeometryForWidth(500, 100, 10);
    CHECK_EQ(g.albumsPerRow, 4);  // 4 per row
    CHECK_EQ(g.totalRows, 3);  // 10 albums in 3 rows
    CHECK_NEAR(g.contentHeight, 3 * 100 + 2 * kAlbumSpacing, 1e-6);  // content height
    // grid width = 4*100 + 3*6 = 418; startX = 8 + (500-418)/2 = 49
    CHECK_NEAR(g.startX, 49.0, 1e-6);  // centered start X

    Rect r0 = gridRectForIndex(g, 100, 200, 0);
    CHECK_NEAR(r0.x, 49.0, 1e-6);  // first tile at startX
    CHECK_NEAR(r0.y, 200.0, 1e-6);  // first tile at topY
    Rect r5 = gridRectForIndex(g, 100, 200, 5);
    CHECK_NEAR(r5.x, 49.0 + 1 * 106.0, 1e-6);  // index 5 = row 1 col 1 x
    CHECK_NEAR(r5.y, 200.0 + 106.0, 1e-6);  // index 5 = row 1 y

    // Degenerate width never divides by zero
    GridGeometry tiny = gridGeometryForWidth(10, 100, 3);
    CHECK_EQ(tiny.albumsPerRow, 1);  // at least one per row
    CHECK_EQ(tiny.totalRows, 3);  // one column stacks all
}

// Bubble layout: area size and circle rects stay inside the area
TEST(bubbles) {
    CHECK_NEAR(bubbleAreaSize(400, 300), 300.0, 1e-6);  // square area = min(w, h)
    CHECK_NEAR(bubbleAreaSize(400, 50), 400.0, 1e-6);  // tiny height falls back to width

    for (std::int64_t i = 0; i < kMaxBubbles; i++) {
        Rect r = bubbleRectForIndex(i, 0, 0, 1000);
        // circle inside the layout area
        CHECK(r.x >= 0 && r.y >= 0 && r.right() <= 1000 && r.bottom() <= 1000);
        CHECK(r.w > 0 && std::fabs(r.w - r.h) < 1e-9);  // circle rect is square
    }
    // Rank 1 is the biggest bubble
    // bubble sizes decrease with rank
    CHECK(bubbleRectForIndex(0, 0, 0, 1000).w > bubbleRectForIndex(9, 0, 0, 1000).w);
    // Denormalization respects offsets
    Rect shifted = bubbleRectForIndex(0, 50, 70, 1000);
    Rect base = bubbleRectForIndex(0, 0, 0, 1000);
    CHECK_NEAR(shifted.x - base.x, 50.0, 1e-6);  // x offset applied
    CHECK_NEAR(shifted.y - base.y, 70.0, 1e-6);  // y offset applied
}

// Aspect-fill crop: center crop of the longer dimension
TEST(aspectFill) {
    // Wide image into square: crop sides
    Rect src = aspectFillSourceRect({200, 100}, {100, 100});
    CHECK_NEAR(src.w, 100.0, 1e-6);  // wide: cropped width
    CHECK_NEAR(src.h, 100.0, 1e-6);  // wide: full height
    CHECK_NEAR(src.x, 50.0, 1e-6);  // wide: centered horizontally

    // Tall image into square: crop top/bottom
    src = aspectFillSourceRect({100, 300}, {100, 100});
    CHECK_NEAR(src.h, 100.0, 1e-6);  // tall: cropped height
    CHECK_NEAR(src.y, 100.0, 1e-6);  // tall: centered vertically

    // Matching aspect: full image
    src = aspectFillSourceRect({300, 300}, {100, 100});
    CHECK_NEAR(src.w, 300.0, 1e-6);  // same aspect: full width
    CHECK_NEAR(src.h, 300.0, 1e-6);  // same aspect: full height
}

// Scroll clamping
TEST(scroll) {
    CHECK_NEAR(clampScrollOffset(-10, 500, 200), 0.0, 1e-6);  // clamps below to 0
    CHECK_NEAR(clampScrollOffset(150, 500, 200), 150.0, 1e-6);  // in range untouched
    CHECK_NEAR(clampScrollOffset(9999, 500, 200), 300.0, 1e-6);  // clamps to content-visible
    CHECK_NEAR(clampScrollOffset(50, 100, 200), 0.0, 1e-6);  // content fits: always 0
}

// Footer status text
TEST(footer) {
    // full status
    CHECK_EQ(WidgetFooterStatusText(true, 15, false, false, 7, 2), "15 day streak | 7 scrobbles today | 2 queued");
    // continuation
    CHECK_EQ(WidgetFooterStatusText(true, 15, false, true, 0, 0), "15 day streak (continue today) | 0 scrobbles today");
    // discovery in progress
    CHECK_EQ(WidgetFooterStatusText(true, 42, true, false, 5, 0), "42+ day streak... | 5 scrobbles today");
    CHECK_EQ(WidgetFooterStatusText(false, 15, false, false, 7, 0), "7 scrobbles today");  // streak disabled
    CHECK_EQ(WidgetFooterStatusText(true, 1, false, false, 7, 0), "7 scrobbles today");  // 1-day streak hidden
    CHECK_EQ(WidgetFooterStatusText(true, 2, false, false, 250, 0), "2 day streak | 200+ scrobbles today");  // 200+ cap
}

// Header geometry: charts mode pills centered between chrome
TEST(header_charts) {
    // width 500; text widths: viewMode 40, period 45, type 44
    HeaderGeometry h = headerGeometry(kPadding, 500, true, 40, 45, 44, 0);

    CHECK_NEAR(h.profileImageRect.x, kPadding, 1e-6);  // profile at left padding
    CHECK_NEAR(h.profileImageRect.w, kProfileImageSize, 1e-6);  // profile size

    CHECK_NEAR(h.linkButtonRect.right(), kPadding + 500, 1e-6);  // link at right edge
    // reload left of link
    CHECK_NEAR(h.reloadButtonRect.right(), h.linkButtonRect.x - kHeaderButtonGap, 1e-6);
    // slideshow left of reload
    CHECK_NEAR(h.slideshowButtonRect.right(), h.reloadButtonRect.x - kHeaderButtonGap, 1e-6);
    CHECK_NEAR(h.slideshowButtonRect.w, kHeaderButtonSize, 1e-6);  // slideshow button size
    CHECK_NEAR(h.slideshowButtonRect.y, h.reloadButtonRect.y, 1e-6);  // buttons share a row
    // button rects don't overlap
    CHECK(!intersects(h.slideshowButtonRect, h.reloadButtonRect) &&
          !intersects(h.reloadButtonRect, h.linkButtonRect) &&
          !intersects(h.slideshowButtonRect, h.linkButtonRect));

    CHECK_NEAR(h.viewModePillRect.w, pillWidthForTextWidth(40), 1e-6);  // view mode width
    CHECK_NEAR(h.periodPillRect.w, pillWidthForTextWidth(45), 1e-6);  // period width
    CHECK_NEAR(h.typePillRect.w, pillWidthForTextWidth(44), 1e-6);  // type width
    CHECK_EQ(h.trackCountPillRect.w, 0);  // no track-count pill in charts mode

    // pills laid out left to right
    CHECK_NEAR(h.periodPillRect.x, h.viewModePillRect.right() + kPillGap, 1e-6);
    CHECK_NEAR(h.typePillRect.x, h.periodPillRect.right() + kPillGap, 1e-6);  // type follows period

    // Pills centered in the nav area between profile and buttons
    double navStart = kPadding + kProfileImageSize + kHeaderSpacing;
    double navWidth = 500 - kProfileImageSize - kHeaderSpacing -
                       (kHeaderButtonSize * 3 + kHeaderButtonGap * 2) - kHeaderSpacing;
    double pillsCenter = (h.viewModePillRect.x + h.typePillRect.right()) / 2;
    CHECK_NEAR(pillsCenter, navStart + navWidth / 2, 1e-6);  // pill row centered in nav area
    CHECK(h.typePillRect.right() <= h.slideshowButtonRect.x);  // pills end before the buttons at 500pt

    CHECK_NEAR(h.headerEndY, kPadding + kHeaderRowHeight + kHeaderSpacing, 1e-6);  // header end

    // All pills share the vertical center of the header row
    CHECK_NEAR(h.viewModePillRect.centre().y, kPadding + kHeaderRowHeight / 2, 1e-6);  // pill centered
}

// Header geometry: tracks mode
TEST(header_tracks) {
    HeaderGeometry h = headerGeometry(kPadding, 500, false, 40, 0, 0, 52);
    CHECK_EQ(h.periodPillRect.w, 0);  // no period pill in tracks mode
    CHECK_EQ(h.typePillRect.w, 0);  // no type pill in tracks mode
    CHECK_NEAR(h.trackCountPillRect.w, pillWidthForTextWidth(52), 1e-6);  // count pill width
    // count pill follows view mode pill
    CHECK_NEAR(h.trackCountPillRect.x, h.viewModePillRect.right() + kPillGap, 1e-6);
}

// Header geometry: narrow width keeps pills off the profile image
TEST(header_narrow) {
    double navStart = kPadding + kProfileImageSize + kHeaderSpacing;

    // Charts pills (221pt) are wider than the 90pt nav area at width 200
    HeaderGeometry h = headerGeometry(kPadding, 200, true, 40, 45, 44, 0);
    CHECK_NEAR(h.viewModePillRect.x, navStart, 1e-6);  // charts row clamped to nav start
    CHECK(h.viewModePillRect.x >= h.profileImageRect.right());  // charts row right of the profile image
    CHECK_NEAR(h.typePillRect.x, h.periodPillRect.right() + kPillGap, 1e-6);  // clamped row keeps its spacing
    CHECK_NEAR(h.linkButtonRect.right(), kPadding + 200, 1e-6);  // link still at right edge

    HeaderGeometry t = headerGeometry(kPadding, 200, false, 40, 0, 0, 52);
    CHECK_NEAR(t.viewModePillRect.x, navStart, 1e-6);  // tracks row clamped to nav start

    // Pills that fit stay centered
    HeaderGeometry fits = headerGeometry(kPadding, 200, false, 10, 0, 0, 10);
    double navWidth = 200 - kProfileImageSize - kHeaderSpacing -
                       (kHeaderButtonSize * 3 + kHeaderButtonGap * 2) - kHeaderSpacing;
    double center = (fits.viewModePillRect.x + fits.trackCountPillRect.right()) / 2;
    CHECK_NEAR(center, navStart + navWidth / 2, 1e-6);  // narrow pills that fit stay centered
}

// Content geometry: track rows with scrolling
TEST(content_tracks) {
    // bounds 400x300, header ends at 42 -> footer at 300-20-8=272,
    // content area from 42 to 264 (height 222)
    ContentGeometry c = contentGeometry({400, 300}, 42,
                                        ContentMode::TrackRows, 10, 0);
    CHECK_NEAR(c.footerY, 272.0, 1e-6);  // footer position
    CHECK_NEAR(c.contentAreaRect.y, 42.0, 1e-6);  // content starts after header
    CHECK_NEAR(c.contentAreaRect.h, 222.0, 1e-6);  // content height
    CHECK_NEAR(c.contentTotalHeight, 10 * kTrackRowHeight, 1e-6);  // total content height
    CHECK_EQ(c.itemRects.size(), 10);  // one rect per row
    CHECK_NEAR(c.itemRects[0].y, 42.0, 1e-6);  // first row at content start
    CHECK_NEAR(c.itemRects[1].y, 42.0 + kTrackRowHeight, 1e-6);  // rows stacked

    // Scroll offset shifts rows and is clamped to content bounds
    ContentGeometry scrolled = contentGeometry({400, 300}, 42,
                                               ContentMode::TrackRows, 10, 100);
    CHECK_NEAR(scrolled.scrollOffset, 100.0, 1e-6);  // valid offset kept
    CHECK_NEAR(scrolled.itemRects[0].y, 42.0 - 100.0, 1e-6);  // rows shifted by scroll

    ContentGeometry over = contentGeometry({400, 300}, 42,
                                           ContentMode::TrackRows, 10, 9999);
    CHECK_NEAR(over.scrollOffset, 10 * kTrackRowHeight - 222.0, 1e-6);  // offset clamped to max
}

// Content geometry: grid mode computes size, height, and rects together
TEST(content_grid) {
    ContentGeometry c = contentGeometry({400, 600}, 42,
                                        ContentMode::Grid, 12, 0);
    CHECK(c.albumSize >= kMinAlbumSize && c.albumSize <= kMaxAlbumSize);  // album size solved
    CHECK_EQ(c.itemRects.size(), 12);  // one rect per album
    CHECK(c.contentTotalHeight > 0);  // grid reports scrollable height
    // First rect at the content start, consistent with the solved size
    CHECK_NEAR(c.itemRects[0].y, 42.0, 1e-6);  // first tile at content start
    CHECK_NEAR(c.itemRects[0].w, c.albumSize, 1e-6);  // tile uses solved size

    ContentGeometry empty = contentGeometry({400, 600}, 42,
                                            ContentMode::Grid, 0, 50);
    CHECK(empty.itemRects.empty());  // no rects for empty grid
    CHECK_NEAR(empty.contentTotalHeight, 0.0, 1e-6);  // empty grid has no height
    CHECK_NEAR(empty.scrollOffset, 0.0, 1e-6);  // scroll reset when content vanishes
}

// Content geometry: bubbles never scroll, capped at 10
TEST(content_bubbles) {
    ContentGeometry c = contentGeometry({400, 500}, 42,
                                        ContentMode::Bubbles, 25, 80);
    CHECK_EQ(c.itemRects.size(), (size_t)kMaxBubbles);  // capped at kMaxBubbles
    CHECK_NEAR(c.contentTotalHeight, 0.0, 1e-6);  // bubbles report no scroll height
    CHECK_NEAR(c.scrollOffset, 0.0, 1e-6);  // scroll forced to zero
    // Every bubble inside the content area
    for (const Rect &r : c.itemRects) {
        // bubble within content area vertically
        CHECK(r.y >= c.contentAreaRect.y - 1e-6 && r.bottom() <= c.contentAreaRect.bottom() + 1e-6);
    }
}

// Footer error text
TEST(footer_error) {
    CHECK_EQ(WidgetFooterErrorText("Network unreachable"), "Network unreachable (click refresh)");  // short error

    const std::string hint = "... (click refresh)";
    const std::string result = WidgetFooterErrorText(std::string(80, 'x'));
    CHECK_EQ(result.size(), 57 + hint.size());  // long error truncated to 60 chars
    CHECK_EQ(result, std::string(57, 'x') + hint);  // ellipsis + hint
}

// The limit counts UTF-16 units: two for each of these notes, one for each Cyrillic letter
TEST(footer_error_units) {
    const std::string note = "\xF0\x9F\x8E\xB5", letter = "\xD0\xB9", hint = " (click refresh)";
    const auto times = [](const std::string& s, int n) { std::string all; while (n-- > 0) all += s; return all; };
    CHECK_EQ(WidgetFooterErrorText(times(letter, 60)), times(letter, 60) + hint);
    CHECK_EQ(WidgetFooterErrorText(times(letter, 61)), times(letter, 57) + "..." + hint);
    CHECK_EQ(WidgetFooterErrorText(times(note, 30)), times(note, 30) + hint);
    CHECK_EQ(WidgetFooterErrorText(times(note, 31)), times(note, 28) + "..." + hint);  // 57 falls inside the 29th
}
