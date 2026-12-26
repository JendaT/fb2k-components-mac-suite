#include "album_art/HeroLook.h"

JL_COMPONENT_BEGIN(album_art)

HeroColours heroColours(const palette::Palette* art, bool hasTrack, bool inShell, bool dark, bool contrast) {
    HeroColours c;
    c.shadow = dark ? 0.45 : 0.22;
    c.hairline = contrast ? 0.25 : 0.10;
    if (art) {
        const palette::Scheme& scheme = dark ? art->dark : art->light;
        const auto paint = [](const Rgba& colour) { return Paint{Colour{{colour.r, colour.g, colour.b}}}; };
        c.base = paint(scheme.base);
        c.title = paint(scheme.text);
        c.secondary = paint(contrast ? scheme.text : scheme.secondaryText);
        c.dots = c.title;
        return c;
    }
    if (!inShell) c.base = Paint{Role::Background};
    c.title = Paint{hasTrack ? Role::Text : Role::SecondaryText};
    c.secondary = Paint{Role::SecondaryText};
    return c;
}

HeroFade heroFade(HeroTransition transition, bool reduceMotion) {
    if (reduceMotion) return {};
    switch (transition) {
        case HeroTransition::None: return {};
        case HeroTransition::Track: return {.seconds = 0.30, .everything = true};
        case HeroTransition::Step: return {.seconds = 0.25};
        case HeroTransition::Slideshow: return {.seconds = 0.60};
    }
    return {};
}

HeroRect heroSymbolRect(const HeroRect& cover) {
    const double side = std::round(std::min(cover.w, cover.h) * 0.36);
    return {std::round((cover.w - side) / 2), std::round((cover.h - side) / 2), side, side};
}

HeroRect heroNoticeRect(const HeroRect& cover) {
    constexpr double kInset = 6, kHeight = 15, kNarrowest = 120;
    const HeroRect symbol = heroSymbolRect(cover);
    const HeroRect notice{kInset, symbol.maxY() + kInset, cover.w - 2 * kInset, kHeight};
    return cover.w < kNarrowest || notice.maxY() > cover.h ? HeroRect{} : notice;
}

HeroRing heroFocusRing(const HeroLayout& layout, double width, double height) {
    const HeroRect rect = layout.cover.empty() ? HeroRect{2, 2, width - 4, height - 4} : layout.cover;
    return {rect, std::min(layout.coverRadius, std::min(rect.w, rect.h) / 2)};
}

JL_COMPONENT_END
