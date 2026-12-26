#pragma once

#include "album_art/HeroImageSet.h"
#include "album_art/HeroLayout.h"
#include "common/ArtPalette.h"

JL_COMPONENT_BEGIN(album_art)

// The Hero view's colours, fades and small shapes. Back to front it draws: the base colour, the backdrop, the cover's shadow,
// the cover with a hairline inside its edge, or the placeholder with its symbol; the text; the dots and the two arrows.

struct HeroColours {
    std::optional<Paint> base;                                     // none: what is behind the view shows
    Paint title, secondary;                                        // secondary: artist and album
    std::optional<Paint> dots;                                     // none without art, when there are no dots
    double shadow = 0, hairline = 0;                               // opacities. The shadow is black, the line white on dark and black on light
};
// art: the palette of the track's art, or null. contrast: the user wants more of it.
HeroColours heroColours(const palette::Palette* art, bool hasTrack, bool inShell, bool dark, bool contrast);

// A cross-fade that slows down at both ends.
struct HeroFade {
    double seconds = 0;                                            // 0: none
    bool everything = false;                                       // the background too, so that nothing snaps under the cover; else the cover and its shadow
};
HeroFade heroFade(HeroTransition transition, bool reduceMotion);
inline constexpr double kHeroArrowFade = 0.15;                     // when the pointer comes or goes. With reduced motion, or if they change for another reason, they switch at once

// The arrows: white chevrons on black discs. The dots: circles of kHeroDotSize in the text's colour.
inline constexpr double kHeroChevronSize = 13;                     // semibold
inline constexpr double kHeroArrowOpacity = 0.40, kHeroArrowLitOpacity = 0.55;   // lit: under the pointer, or pressed
inline constexpr double kHeroDotOpacity = 0.35, kHeroDotShownOpacity = 0.95;     // shown: the dot of the shown picture

// For a screen reader; the dots have the names of their pictures.
inline constexpr const char* kHeroViewName = "Album Art";
inline constexpr const char* kHeroPreviousName = "Previous Image";
inline constexpr const char* kHeroNextName = "Next Image";
inline constexpr const char* kHeroDotShownValue = "Shown";

// The placeholder's symbol, from the cover's corner: a music note, as large as fits, in the system's tertiary text colour.
HeroRect heroSymbolRect(const HeroRect& cover);
// kDriveNotAvailable under the symbol, also from the cover's corner: one centred line in the secondary text colour. Empty: no room.
inline constexpr double kHeroNoticeSize = 11;
HeroRect heroNoticeRect(const HeroRect& cover);

struct HeroRing { HeroRect rect; double radius = 0; };
HeroRing heroFocusRing(const HeroLayout& layout, double width, double height);   // around the cover, or in a view without room for one around everything

JL_COMPONENT_END
