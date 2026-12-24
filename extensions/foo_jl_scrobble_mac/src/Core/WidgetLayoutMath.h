//
//  WidgetLayoutMath.h
//  foo_jl_scrobble_mac
//
//  Pure geometry and text assembly for the scrobble widget, extracted
//  from ScrobbleWidgetView's draw methods so the layout math is
//  unit-testable. No drawing. The view feeds sizes in and draws
//  from the results.
//

#pragma once

#include <algorithm>
#include <cmath>

#include "common/Geometry.h"
#include "common/Numbers.h"
#include "common/Text.h"

JL_COMPONENT_BEGIN(scrobble)
namespace WidgetLayout {

// Shared layout constants (single definition; the view uses these)
constexpr double kMinAlbumSize = 64.0;
constexpr double kMaxAlbumSize = 150.0;
constexpr double kTargetAlbumSize = 130.0;
constexpr double kAlbumSpacing = 6.0;
constexpr double kPadding = 8.0;
constexpr std::int64_t kMaxBubbles = 10;
constexpr double kFooterHeight = 20.0;
constexpr double kTrackRowHeight = 44.0;

// Header row constants
constexpr double kProfileImageSize = 28.0;
constexpr double kHeaderSpacing = 6.0;
constexpr double kHeaderRowHeight = 28.0;
constexpr double kHeaderButtonSize = 22.0;
constexpr double kHeaderButtonGap = 2.0;
constexpr double kPillChevronWidth = 8.0;
constexpr double kPillPadH = 8.0;
constexpr double kPillGap = 4.0;
constexpr double kPillHeight = 20.0;

/// Optimal album tile size: try 3-8 tiles per row, clamp each candidate
/// to [min, max], pick the candidate closest to the 130px target.
inline double albumSizeForWidth(double availableWidth) {
    double bestSize = kMinAlbumSize;

    for (std::int64_t albumsPerRow = 3; albumsPerRow <= 8; albumsPerRow++) {
        double totalSpacing = kAlbumSpacing * (albumsPerRow - 1);
        double size = (availableWidth - totalSpacing) / albumsPerRow;

        size = std::max(kMinAlbumSize, std::min(kMaxAlbumSize, size));

        if (std::fabs(size - kTargetAlbumSize) < std::fabs(bestSize - kTargetAlbumSize)) {
            bestSize = size;
        }
    }

    return bestSize;
}

/// Grid geometry for `count` tiles of `albumSize` in `width` points
struct GridGeometry {
    std::int64_t albumsPerRow;
    std::int64_t totalRows;
    double contentHeight;     // full grid height (for scroll bounds)
    double startX;            // left edge of the centered grid (incl. padding)
};

inline GridGeometry gridGeometryForWidth(double width, double albumSize, std::int64_t count) {
    GridGeometry g;
    g.albumsPerRow = num::toInt64((width + kAlbumSpacing) / (albumSize + kAlbumSpacing));
    if (g.albumsPerRow < 1) g.albumsPerRow = 1;

    g.totalRows = (count + g.albumsPerRow - 1) / g.albumsPerRow;
    g.contentHeight = g.totalRows * albumSize + (g.totalRows - 1) * kAlbumSpacing;

    double totalGridWidth = g.albumsPerRow * albumSize + (g.albumsPerRow - 1) * kAlbumSpacing;
    g.startX = kPadding + (width - totalGridWidth) / 2;
    return g;
}

/// Rect of tile `index` in the grid, rows growing downward from `topY`
inline Rect gridRectForIndex(const GridGeometry &g, double albumSize,
                             double topY, std::int64_t index) {
    std::int64_t row = index / g.albumsPerRow;
    std::int64_t col = index % g.albumsPerRow;
    return Rect{g.startX + col * (albumSize + kAlbumSpacing),
                topY + row * (albumSize + kAlbumSpacing),
                albumSize, albumSize};
}

/// Side of the square bubble-layout area within the given space
inline double bubbleAreaSize(double width, double availableHeight) {
    double areaSize = std::min(width, availableHeight);
    if (areaSize < 100) areaSize = width;  // Fallback
    return areaSize;
}

/// Circle rect for bubble `index` (0..kMaxBubbles-1), denormalized from
/// the hand-tuned packing table into a square area at (offsetX, offsetY)
inline Rect bubbleRectForIndex(std::int64_t index, double offsetX, double offsetY,
                               double areaSize) {
    // Normalized circle positions (centerX, centerY, radius) in 0..1 space
    struct CircleLayout { float centerX; float centerY; float radius; };
    static const CircleLayout circles[kMaxBubbles] = {
        {0.7576f, 0.2424f, 0.2147f},  // circle 1
        {0.5791f, 0.7355f, 0.1801f},  // circle 2
        {0.2750f, 0.6504f, 0.1316f},  // circle 3
        {0.1524f, 0.4207f, 0.1247f},  // circle 4
        {0.2803f, 0.2312f, 0.0997f},  // circle 5
        {0.4602f, 0.1589f, 0.0900f},  // circle 6
        {0.4695f, 0.3374f, 0.0845f},  // circle 7
        {0.5686f, 0.4725f, 0.0790f},  // circle 8
        {0.4117f, 0.4902f, 0.0748f},  // circle 9
        {0.3324f, 0.3817f, 0.0554f},  // circle 10
    };

    const CircleLayout &layout = circles[index];
    double cx = offsetX + layout.centerX * areaSize;
    double cy = offsetY + layout.centerY * areaSize;
    double r = layout.radius * areaSize;
    return Rect{cx - r, cy - r, r * 2, r * 2};
}

/// Source rect cropping `imageSize` to fill `targetSize`'s aspect ratio
/// (center crop: wider images lose sides, taller images lose top/bottom)
inline Rect aspectFillSourceRect(Size imageSize, Size targetSize) {
    double imageAspect = imageSize.w / imageSize.h;
    double viewAspect = targetSize.w / targetSize.h;

    if (imageAspect > viewAspect) {
        // Image is wider - crop sides
        double newWidth = imageSize.h * viewAspect;
        double x = (imageSize.w - newWidth) / 2;
        return Rect{x, 0, newWidth, imageSize.h};
    }
    // Image is taller - crop top/bottom
    double newHeight = imageSize.w / viewAspect;
    double y = (imageSize.h - newHeight) / 2;
    return Rect{0, y, imageSize.w, newHeight};
}

/// Scroll offset clamped to [0, contentHeight - visibleHeight]
inline double clampScrollOffset(double offset, double contentHeight,
                                double visibleHeight) {
    double maxOffset = std::max(0.0, contentHeight - visibleHeight);
    return std::max(0.0, std::min(offset, maxOffset));
}

/// Dropdown pill width for a measured title width:
/// padding + text + gap + chevron + padding
inline double pillWidthForTextWidth(double textWidth) {
    return kPillPadH + textWidth + 4 + kPillChevronWidth + kPillPadH;
}

/// Header row: [profile] [pills] [slideshow] [reload] [link].
/// Text widths are measured by the caller; unused
/// pill rects come back as Rect{}.
struct HeaderGeometry {
    Rect profileImageRect;
    Rect linkButtonRect;
    Rect reloadButtonRect;
    Rect slideshowButtonRect;
    Rect viewModePillRect;
    Rect periodPillRect;      // charts mode only
    Rect typePillRect;        // charts mode only
    Rect trackCountPillRect;  // tracks mode only
    double headerEndY;        // content starts here
};

inline HeaderGeometry headerGeometry(double topY, double width, bool chartsMode,
                                     double viewModeTextWidth, double periodTextWidth,
                                     double typeTextWidth, double trackCountTextWidth) {
    HeaderGeometry h;
    h.profileImageRect = Rect{kPadding, topY, kProfileImageSize, kProfileImageSize};

    double buttonY = topY + (kHeaderRowHeight - kHeaderButtonSize) / 2;
    h.linkButtonRect = Rect{kPadding + width - kHeaderButtonSize, buttonY,
                            kHeaderButtonSize, kHeaderButtonSize};
    h.reloadButtonRect = Rect{h.linkButtonRect.x - kHeaderButtonSize - kHeaderButtonGap,
                              buttonY, kHeaderButtonSize, kHeaderButtonSize};
    h.slideshowButtonRect = Rect{h.reloadButtonRect.x - kHeaderButtonSize - kHeaderButtonGap,
                                 buttonY, kHeaderButtonSize, kHeaderButtonSize};

    // Pills are centered in the space between profile image and buttons.
    // When they don't fit, the row starts at the nav area and runs right
    // (under the buttons, which draw and hit-test first) rather than over
    // the profile image.
    double navAreaStart = kPadding + kProfileImageSize + kHeaderSpacing;
    double navAreaWidth = width - kProfileImageSize - kHeaderSpacing -
                           (kHeaderButtonSize * 3 + kHeaderButtonGap * 2) - kHeaderSpacing;
    double navAreaCenterX = navAreaStart + navAreaWidth / 2;
    double pillY = topY + kHeaderRowHeight / 2 - kPillHeight / 2;

    double viewModePillWidth = pillWidthForTextWidth(viewModeTextWidth);
    h.periodPillRect = Rect{};
    h.typePillRect = Rect{};
    h.trackCountPillRect = Rect{};

    if (chartsMode) {
        // [Charts v] [Weekly v] [Albums v]
        double periodPillWidth = pillWidthForTextWidth(periodTextWidth);
        double typePillWidth = pillWidthForTextWidth(typeTextWidth);
        double totalWidth = viewModePillWidth + kPillGap + periodPillWidth + kPillGap + typePillWidth;
        double startX = std::max(navAreaStart, navAreaCenterX - totalWidth / 2);

        h.viewModePillRect = Rect{startX, pillY, viewModePillWidth, kPillHeight};
        h.periodPillRect = Rect{h.viewModePillRect.right() + kPillGap, pillY,
                                periodPillWidth, kPillHeight};
        h.typePillRect = Rect{h.periodPillRect.right() + kPillGap, pillY,
                              typePillWidth, kPillHeight};
    } else {
        // [Tracks v] [Show: 10 v]
        double countPillWidth = pillWidthForTextWidth(trackCountTextWidth);
        double totalWidth = viewModePillWidth + kPillGap + countPillWidth;
        double startX = std::max(navAreaStart, navAreaCenterX - totalWidth / 2);

        h.viewModePillRect = Rect{startX, pillY, viewModePillWidth, kPillHeight};
        h.trackCountPillRect = Rect{h.viewModePillRect.right() + kPillGap, pillY,
                                    countPillWidth, kPillHeight};
    }

    h.headerEndY = topY + kHeaderRowHeight + kHeaderSpacing;
    return h;
}

/// What fills the content area between header and footer
enum class ContentMode { Grid, Bubbles, TrackRows };

/// Full content-area geometry: computed BEFORE drawing so both the draw
/// pass and hit-testing consume the same rects (no draw side effects)
struct ContentGeometry {
    Rect contentAreaRect;
    double contentTotalHeight;      // for scroll bounds (0 = fits)
    double scrollOffset;            // input offset clamped to valid range
    double albumSize;               // grid tile side (0 in other modes)
    std::vector<Rect> itemRects;    // album tiles, bubbles, or track rows
    double footerY;
};

inline ContentGeometry contentGeometry(Size boundsSize, double headerEndY,
                                       ContentMode mode, std::int64_t itemCount,
                                       double requestedScrollOffset) {
    ContentGeometry c;
    double contentWidth = boundsSize.w - kPadding * 2;
    c.footerY = boundsSize.h - kFooterHeight - kPadding;

    double contentStartY = headerEndY;
    double availableHeight = (c.footerY - kPadding) - contentStartY;
    c.contentAreaRect = Rect{kPadding, contentStartY, contentWidth, availableHeight};
    c.albumSize = 0;

    // Content height first, so the scroll clamp uses CURRENT content
    GridGeometry grid = {};
    switch (mode) {
        case ContentMode::TrackRows:
            c.contentTotalHeight = itemCount * kTrackRowHeight;
            break;
        case ContentMode::Bubbles:
            c.contentTotalHeight = 0;  // bubbles fit the visible area
            break;
        case ContentMode::Grid:
            c.albumSize = albumSizeForWidth(contentWidth);
            grid = gridGeometryForWidth(contentWidth, c.albumSize, itemCount);
            c.contentTotalHeight = itemCount > 0 ? grid.contentHeight : 0;
            break;
    }
    c.scrollOffset = clampScrollOffset(requestedScrollOffset, c.contentTotalHeight,
                                       availableHeight);

    double scrolledStartY = contentStartY - c.scrollOffset;

    switch (mode) {
        case ContentMode::TrackRows:
            for (std::int64_t i = 0; i < itemCount; i++) {
                c.itemRects.push_back(Rect{kPadding, scrolledStartY + i * kTrackRowHeight,
                                           contentWidth, kTrackRowHeight});
            }
            break;

        case ContentMode::Bubbles: {
            double bubbleSize = std::min(contentWidth, availableHeight);
            double bubbleStartY = contentStartY + (availableHeight - bubbleSize) / 2;
            double areaSize = bubbleAreaSize(contentWidth, bubbleSize);
            double offsetX = kPadding + (contentWidth - areaSize) / 2;
            std::int64_t count = std::min(itemCount, kMaxBubbles);
            for (std::int64_t i = 0; i < count; i++) {
                c.itemRects.push_back(bubbleRectForIndex(i, offsetX, bubbleStartY, areaSize));
            }
            break;
        }

        case ContentMode::Grid:
            for (std::int64_t i = 0; i < itemCount; i++) {
                c.itemRects.push_back(gridRectForIndex(grid, c.albumSize, scrolledStartY, i));
            }
            break;
    }

    return c;
}

}  // namespace WidgetLayout

/// Footer status line, e.g.
/// "15 day streak | 7 scrobbles today | 2 queued"
/// "15 day streak (continue today) | 0 scrobbles today"
/// "42+ day streak... | 200+ scrobbles today"
inline std::string WidgetFooterStatusText(bool streakEnabled, std::int64_t streakDays,
                                          bool discoveryInProgress, bool needsContinuation,
                                          std::int64_t scrobbledToday, std::int64_t queueCount) {
    std::string statusText;

    // Streak (shown first when >= 2 days)
    if (streakEnabled && streakDays >= 2) {
        statusText += std::to_string(streakDays);
        if (discoveryInProgress) {
            statusText += "+ day streak...";
        } else if (needsContinuation) {
            statusText += " day streak (continue today)";
        } else {
            statusText += " day streak";
        }
        statusText += " | ";
    }

    // Scrobbled today
    if (scrobbledToday >= 200) {
        statusText += "200+ scrobbles today";
    } else {
        statusText += std::to_string(scrobbledToday) + " scrobbles today";
    }

    // Queue status
    if (queueCount > 0) {
        statusText += " | " + std::to_string(queueCount) + " queued";
    }

    return statusText;
}

/// Error footer: message truncated to 60 UTF-16 units with a retry hint
/// appended. A character that the cut would halve is left out.
inline std::string WidgetFooterErrorText(std::string_view errorMessage) {
    std::string displayError(errorMessage);
    if (text::utf16Length(errorMessage) > 60) {
        displayError = std::string(text::prefixUtf16(errorMessage, 57)) + "...";
    }
    return displayError + " (click refresh)";
}
JL_COMPONENT_END
