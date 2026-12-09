//
//  HeroLayout.h
//  foo_jl_album_art_mac
//
//  Geometry of the Hero view, from a sidebar panel to a full page. Pure: the
//  view's size, the image's aspect and what text there is go in; every rect,
//  font and radius comes out. y grows downward, left to right only, rects on
//  0.5 pt.
//
//  Mode, in this order:
//  1. Row: H <= 160, W >= 2H and W >= 220. A bar or a top strip.
//  2. Tiny: W < 120 or H < 120. The cover only.
//  3. Otherwise a size class: Small (W < 300 or H < 300), Large (W >= 640 and
//     H >= 440), else Medium.
//  4. SideBySide (the reference's composition: text bottom left, cover right)
//     when the class is Medium or Large, W >= 1.4 H, W >= 560 and the text
//     column would be at least 160 wide. Otherwise Stacked (text under the
//     cover).
//
//  Margin m = clamp(round(0.06 min(W, H)), 12, 32); Tiny 8; Row
//  clamp(round(0.1 H), 6, 12).
//
//  Fonts (size, weight, line height):
//               title                  artist           album
//    Row        13 semibold, 16        12 regular, 15   11 regular, 14 (none when H < 72)
//    Small      14 semibold, 18        12 regular, 15   11 regular, 14
//    Medium     20 semibold, 25        15 regular, 19   13 regular, 16
//    Large      30 bold, 36, 2 lines   18 medium, 23    14 regular, 18
//  Title to artist: Small and Row 1, Medium 2, Large 4. Artist to album: 2
//  (Small and Row 1). Empty lines collapse. Only Large gives the title a
//  second line, and only when the caller asks (it measures the title at
//  textWidth and calls again with titleLines = 2).
//
//  Cover: radius clamp(round(0.025 min side), 4, 10). Shadow radius
//  clamp(round(0.05 min side), 6, 24), offset 0.35 x radius downward.
//  Text keeps out of the shadow: at least ceil(radius + offset) below the
//  cover and ceil(radius) beside it, where the shadow's alpha is under the
//  light scheme's allowance (ArtPalette's kShadowAllowance).
//
//  Dots: only with 2 or more images, Stacked and SideBySide. A 14 pt row 10 pt
//  under the cover (8 in Small), centred on it; 6 pt dots, 14 pt apart, 14x14
//  targets. Gap from the cover (or the dots) to the text: Small 8, Medium 14,
//  Large 20, and never less than the shadow rule.
//
//  SideBySide: gutter = max(m, 24, ceil(shadow radius)) (the radius is at most
//  24, so this is max(m, 24)). The cover is fitted into width
//  round(0.5 (W - 2m - gutter)) and height H - 2m - dots, its right edge at
//  W - m, the group centred vertically. The text starts at m, is
//  min(520, cover.minX - gutter - m) wide, left-aligned, its bottom level with
//  the cover's.
//  Stacked: the cover is fitted into (W - 2m) x (H - 2m - dots - gap - text)
//  and centred; the text is centred and W - 2m wide; the group is centred
//  vertically. A cover under 48 tall drops the text.
//  Row: the cover is fitted into a square of H - 2m at x = m, centred
//  vertically; the text starts max(12, ceil(shadow radius)) right of it,
//  left-aligned, centred vertically. No dots, no arrows.
//  Tiny: the cover fitted inside the bounds inset by 8.
//
//  Arrows: 28 pt circles 10 pt inside the cover's edges, centred on it
//  vertically; only with 2 or more images and a cover at least 120 wide
//  (Stacked and SideBySide). The view shows them while the pointer is over the
//  cover.
//  Backdrop: a square of side max(1.6 max(cover w, h), 0.9 max(W, H)) centred
//  on the cover.
//
//  The cover is never stretched (its aspect is the image's within 0.5 pt) and
//  never cropped (it lies inside the bounds less the margins).
//  Pure C++17. Tested by Tests/HeroLayoutTests.mm.
//

#pragma once

#include <algorithm>
#include <cmath>

namespace albumart_hero {

enum class HeroMode { Tiny, Row, Stacked, SideBySide };
enum class HeroClass { Small, Medium, Large };
enum class HeroWeight { Regular, Medium, Semibold, Bold };
enum class HeroAlign { Left, Center };

struct HeroRect {
    double x = 0, y = 0, w = 0, h = 0;
    double minX() const { return x; }
    double maxX() const { return x + w; }
    double minY() const { return y; }
    double maxY() const { return y + h; }
    double midX() const { return x + w / 2; }
    double midY() const { return y + h / 2; }
    bool empty() const { return !(w > 0 && h > 0); }
};

struct HeroFont {
    double size = 0;
    HeroWeight weight = HeroWeight::Regular;
    double lineHeight = 0;
};

struct HeroLayoutInput {
    double width = 0, height = 0;
    double imageAspect = 1;  // width / height; 1 with no image
    int titleLines = 1;      // 1, or 2 when the Large title needs it
    bool hasTitle = true, hasArtist = true, hasAlbum = true;
    int pageCount = 1;  // images the track has
};

struct HeroLayout {
    HeroMode mode = HeroMode::Tiny;
    HeroClass sizeClass = HeroClass::Small;
    double margin = 0;

    HeroRect cover;
    double coverRadius = 0, shadowRadius = 0, shadowOffsetY = 0;

    bool textHidden = true;
    HeroAlign align = HeroAlign::Center;
    double textWidth = 0;
    int titleLines = 1;
    HeroFont titleFont, artistFont, albumFont;
    HeroRect title, artist, album;  // empty when hidden

    bool showDots = false;
    HeroRect dots;  // the row; dot i's target is heroDotRect(layout, i)
    int dotCount = 0;

    bool showArrows = false;
    HeroRect arrowPrevious, arrowNext;

    HeroRect backdrop;
};

inline constexpr double kHeroDotSize = 6;
inline constexpr double kHeroDotPitch = 14;
inline constexpr double kHeroDotRow = 14;
inline constexpr double kHeroArrowSize = 28;
inline constexpr double kHeroArrowInset = 10;
inline constexpr double kHeroArrowMinCover = 120;
inline constexpr double kHeroMinCoverWithText = 48;
inline constexpr double kHeroMaxSideTextWidth = 520;
inline constexpr double kHeroMinSideTextWidth = 160;

namespace layout_detail {

inline double clampd(double v, double lo, double hi) { return std::min(hi, std::max(lo, v)); }
inline double half(double v) { return std::round(v * 2.0) / 2.0; }
inline double halfDown(double v) { return std::floor(v * 2.0 + 1e-9) / 2.0; }

inline HeroRect rounded(HeroRect r) {
    return HeroRect{half(r.x), half(r.y), std::max(0.0, half(r.w)), std::max(0.0, half(r.h))};
}

// The largest rect of the given aspect inside w x h, its size on 0.5 pt
// (rounded down, so it never leaves the box). Origin 0.
inline HeroRect fit(double aspect, double w, double h) {
    w = std::max(0.0, w);
    h = std::max(0.0, h);
    if (w <= 0 || h <= 0) return HeroRect{};
    double fw = w, fh = w / aspect;
    if (fh > h) {
        fh = h;
        fw = h * aspect;
    }
    return HeroRect{0, 0, halfDown(fw), halfDown(fh)};
}

inline double coverRadiusFor(const HeroRect& c) {
    return clampd(std::round(0.025 * std::min(c.w, c.h)), 4, 10);
}

inline double shadowRadiusFor(const HeroRect& c) {
    return clampd(std::round(0.05 * std::min(c.w, c.h)), 6, 24);
}

// How far text keeps below the cover for its shadow.
inline double shadowBelow(double radius) { return std::ceil(radius + 0.35 * radius); }

struct Fonts {
    HeroFont title, artist, album;
    double titleToArtist = 1, artistToAlbum = 1;
};

inline Fonts fontsFor(HeroMode mode, HeroClass cls) {
    Fonts f;
    if (mode == HeroMode::Row) {
        f.title = {13, HeroWeight::Semibold, 16};
        f.artist = {12, HeroWeight::Regular, 15};
        f.album = {11, HeroWeight::Regular, 14};
        f.titleToArtist = 1;
        f.artistToAlbum = 1;
        return f;
    }
    switch (cls) {
        case HeroClass::Small:
            f.title = {14, HeroWeight::Semibold, 18};
            f.artist = {12, HeroWeight::Regular, 15};
            f.album = {11, HeroWeight::Regular, 14};
            f.titleToArtist = 1;
            f.artistToAlbum = 1;
            break;
        case HeroClass::Medium:
            f.title = {20, HeroWeight::Semibold, 25};
            f.artist = {15, HeroWeight::Regular, 19};
            f.album = {13, HeroWeight::Regular, 16};
            f.titleToArtist = 2;
            f.artistToAlbum = 2;
            break;
        case HeroClass::Large:
            f.title = {30, HeroWeight::Bold, 36};
            f.artist = {18, HeroWeight::Medium, 23};
            f.album = {14, HeroWeight::Regular, 18};
            f.titleToArtist = 4;
            f.artistToAlbum = 2;
            break;
    }
    return f;
}

inline double classGap(HeroClass cls) {
    switch (cls) {
        case HeroClass::Small: return 8;
        case HeroClass::Medium: return 14;
        case HeroClass::Large: return 20;
    }
    return 8;
}

struct TextBlock {
    bool title = false, artist = false, album = false;
    int titleLines = 1;
    double height = 0;
};

inline TextBlock textBlock(const Fonts& f, bool title, bool artist, bool album, int titleLines) {
    TextBlock t{title, artist, album, titleLines, 0};
    bool any = false;
    if (title) {
        t.height += f.title.lineHeight * titleLines;
        any = true;
    }
    if (artist) {
        if (any) t.height += f.titleToArtist;
        t.height += f.artist.lineHeight;
        any = true;
    }
    if (album) {
        if (any) t.height += artist ? f.artistToAlbum : f.titleToArtist;
        t.height += f.album.lineHeight;
    }
    return t;
}

// Lays the block's lines out from top, x to x + w.
inline void placeText(HeroLayout& L, const Fonts& f, const TextBlock& t, double x, double top, double w) {
    double y = top;
    bool any = false;
    if (t.title) {
        L.title = rounded(HeroRect{x, y, w, f.title.lineHeight * t.titleLines});
        y += f.title.lineHeight * t.titleLines;
        any = true;
    }
    if (t.artist) {
        if (any) y += f.titleToArtist;
        L.artist = rounded(HeroRect{x, y, w, f.artist.lineHeight});
        y += f.artist.lineHeight;
        any = true;
    }
    if (t.album) {
        if (any) y += t.artist ? f.artistToAlbum : f.titleToArtist;
        L.album = rounded(HeroRect{x, y, w, f.album.lineHeight});
    }
    L.titleFont = f.title;
    L.artistFont = f.artist;
    L.albumFont = f.album;
    L.titleLines = t.titleLines;
    L.textWidth = std::max(0.0, half(w));
    L.textHidden = !(t.title || t.artist || t.album);
}

inline void finishCover(HeroLayout& L) {
    L.cover = rounded(L.cover);
    L.coverRadius = coverRadiusFor(L.cover);
    L.shadowRadius = shadowRadiusFor(L.cover);
    L.shadowOffsetY = 0.35 * L.shadowRadius;
}

inline void finishExtras(HeroLayout& L, double W, double H, int pages, double dotGap) {
    const bool rich = L.mode == HeroMode::Stacked || L.mode == HeroMode::SideBySide;
    if (rich && pages >= 2 && !L.cover.empty()) {
        L.showDots = true;
        L.dotCount = pages;
        const double rowW = pages * kHeroDotPitch;
        L.dots = rounded(HeroRect{L.cover.midX() - rowW / 2, L.cover.maxY() + dotGap, rowW, kHeroDotRow});
    }
    if (rich && pages >= 2 && L.cover.w >= kHeroArrowMinCover) {
        L.showArrows = true;
        const double y = L.cover.midY() - kHeroArrowSize / 2;
        L.arrowPrevious = rounded(HeroRect{L.cover.x + kHeroArrowInset, y, kHeroArrowSize, kHeroArrowSize});
        L.arrowNext =
            rounded(HeroRect{L.cover.maxX() - kHeroArrowInset - kHeroArrowSize, y, kHeroArrowSize, kHeroArrowSize});
    }
    if (!L.cover.empty()) {
        const double side = std::max(1.6 * std::max(L.cover.w, L.cover.h), 0.9 * std::max(W, H));
        L.backdrop = rounded(HeroRect{L.cover.midX() - side / 2, L.cover.midY() - side / 2, side, side});
    }
}

}  // namespace layout_detail

// Dot i's 14x14 target inside the dots row; empty without dots.
inline HeroRect heroDotRect(const HeroLayout& L, int i) {
    if (!L.showDots || i < 0 || i >= L.dotCount) return HeroRect{};
    return HeroRect{L.dots.x + i * kHeroDotPitch, L.dots.y, kHeroDotPitch, kHeroDotRow};
}

inline HeroLayout heroLayout(const HeroLayoutInput& in) {
    using namespace layout_detail;
    HeroLayout L;
    const double W = std::isfinite(in.width) ? std::max(0.0, in.width) : 0.0;
    const double H = std::isfinite(in.height) ? std::max(0.0, in.height) : 0.0;
    const double aspect = (std::isfinite(in.imageAspect) && in.imageAspect > 0) ? in.imageAspect : 1.0;
    const int pages = std::max(1, in.pageCount);

    // Row: a bar or a top strip.
    if (H <= 160 && W >= 2 * H && W >= 220) {
        L.mode = HeroMode::Row;
        L.sizeClass = HeroClass::Small;
        L.align = HeroAlign::Left;
        const double m = clampd(std::round(0.1 * H), 6, 12);
        L.margin = m;
        const double side = std::max(0.0, H - 2 * m);
        HeroRect c = fit(aspect, side, side);
        c.x = m;
        c.y = (H - c.h) / 2;
        L.cover = c;
        finishCover(L);
        const Fonts f = fontsFor(L.mode, L.sizeClass);
        const double textX = L.cover.maxX() + std::max(12.0, std::ceil(L.shadowRadius));
        const double textW = W - textX - m;
        // Lines that don't fit the strip go, album first.
        bool artist = in.hasArtist, album = in.hasAlbum && H >= 72;
        TextBlock t = textBlock(f, in.hasTitle, artist, album, 1);
        if (t.height > H && album) {
            album = false;
            t = textBlock(f, in.hasTitle, artist, album, 1);
        }
        if (t.height > H && artist) {
            artist = false;
            t = textBlock(f, in.hasTitle, artist, album, 1);
        }
        if (textW >= 40 && t.height > 0) {
            placeText(L, f, t, textX, (H - t.height) / 2, textW);
        } else {
            L.titleFont = f.title;
            L.artistFont = f.artist;
            L.albumFont = f.album;
        }
        finishExtras(L, W, H, pages, 0);
        return L;
    }

    // Tiny: the cover only.
    if (W < 120 || H < 120) {
        L.mode = HeroMode::Tiny;
        L.sizeClass = HeroClass::Small;
        L.margin = 8;
        HeroRect c = fit(aspect, W - 16, H - 16);
        c.x = (W - c.w) / 2;
        c.y = (H - c.h) / 2;
        L.cover = c;
        finishCover(L);
        const Fonts f = fontsFor(L.mode, L.sizeClass);
        L.titleFont = f.title;
        L.artistFont = f.artist;
        L.albumFont = f.album;
        finishExtras(L, W, H, pages, 0);
        return L;
    }

    const HeroClass cls = (W < 300 || H < 300) ? HeroClass::Small
                          : (W >= 640 && H >= 440) ? HeroClass::Large
                                                   : HeroClass::Medium;
    L.sizeClass = cls;
    const double m = clampd(std::round(0.06 * std::min(W, H)), 12, 32);
    L.margin = m;
    const Fonts f = fontsFor(HeroMode::Stacked, cls);
    const int titleLines = (cls == HeroClass::Large && in.titleLines >= 2) ? 2 : 1;
    const TextBlock text = textBlock(f, in.hasTitle, in.hasArtist, in.hasAlbum, titleLines);
    const bool anyText = text.height > 0;
    const double dotGap = cls == HeroClass::Small ? 8 : 10;
    const double dotsH = pages >= 2 ? dotGap + kHeroDotRow : 0;
    const double gap = classGap(cls);

    // SideBySide, when the text column is wide enough.
    if (cls != HeroClass::Small && W >= 1.4 * H && W >= 560 && anyText) {
        const double gutter = std::max(m, 24.0);  // the shadow radius is at most 24
        HeroRect c = fit(aspect, std::round(0.5 * (W - 2 * m - gutter)), H - 2 * m - dotsH);
        c.x = W - m - c.w;
        c.y = (H - (c.h + dotsH)) / 2;
        const double textW = std::min(kHeroMaxSideTextWidth, c.x - gutter - m);
        if (textW >= kHeroMinSideTextWidth && !c.empty()) {
            L.mode = HeroMode::SideBySide;
            L.align = HeroAlign::Left;
            L.cover = c;
            finishCover(L);
            const double top = std::max(m, L.cover.maxY() - text.height);
            placeText(L, f, text, m, top, textW);
            finishExtras(L, W, H, pages, dotGap);
            return L;
        }
    }

    // Stacked.
    L.mode = HeroMode::Stacked;
    L.align = HeroAlign::Center;
    const double boxW = W - 2 * m;
    double offset = 0;  // from the cover's bottom to the text's top
    HeroRect c;
    bool showText = anyText;
    if (showText) {
        // The shadow depends on the cover and the cover on the gap. Estimate
        // with the smallest gap: the final cover is no larger, so its shadow
        // needs no more room than this one.
        const HeroRect estimate = fit(aspect, boxW, H - 2 * m - dotsH - gap - text.height);
        const double need = shadowBelow(shadowRadiusFor(estimate));
        offset = std::max(dotsH + gap, need);
        c = fit(aspect, boxW, H - 2 * m - offset - text.height);
        if (c.h < kHeroMinCoverWithText) showText = false;
    }
    if (!showText) {
        offset = 0;
        c = fit(aspect, boxW, H - 2 * m - dotsH);
    }
    const double groupH = c.h + (showText ? offset + text.height : dotsH);
    c.x = (W - c.w) / 2;
    c.y = (H - groupH) / 2;
    L.cover = c;
    finishCover(L);
    if (showText) {
        placeText(L, f, text, m, L.cover.maxY() + offset, boxW);
    } else {
        L.titleFont = f.title;
        L.artistFont = f.artist;
        L.albumFont = f.album;
        L.textWidth = std::max(0.0, half(boxW));
    }
    finishExtras(L, W, H, pages, dotGap);
    return L;
}

}  // namespace albumart_hero
