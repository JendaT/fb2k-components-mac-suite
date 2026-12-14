//
//  SimPlaylistAppearance.h
//  foo_simplaylist_mac
//
//  What the panel draws with: fb2k_ui's colours and fonts (shared/UIStyles.h), except where the user set one on the
//  Appearance page (Core/AppearanceOverrides.h). Each function here answers the override if there is one, otherwise
//  what fb2k_ui answers, so with nothing set every call returns what the call it replaced did.
//
//  The overrides are the process's: every panel loads the same stored settings, and the controller hands the loaded
//  ones to setActive() before its view takes them. Main thread, like all drawing. No SDK; header only, so the view's
//  SDK-free compile and the tests that link the view need nothing more.
//
//  Anything that keeps colours or fonts between draws, an NSDictionary of text attributes say, must rebuild when
//  styleToken() has changed: it changes with the overrides and with the appearance the colour pair is chosen by.
//

#pragma once

#import <Cocoa/Cocoa.h>

#include "../Core/AppearanceOverrides.h"
#import "../../../../shared/ThemeColor.h"
#import "../../../../shared/UIStyles.h"

namespace simplaylist_ui {

inline simplaylist::AppearanceOverrides &activeOverrides() {
    static simplaylist::AppearanceOverrides overrides;
    return overrides;
}

inline unsigned long &overridesGeneration() {
    static unsigned long generation = 0;
    return generation;
}

// Takes the overrides in. Returns whether they differ from the ones in use.
inline bool setActive(const simplaylist::AppearanceOverrides &next) {
    if (next == activeOverrides()) return false;
    activeOverrides() = next;
    overridesGeneration()++;
    return true;
}

// Which colour pair draws: the mode's, or with System the appearance being drawn in.
inline BOOL drawsDark() {
    switch (activeOverrides().colorMode) {
        case simplaylist::kColorModeLight:
            return NO;
        case simplaylist::kColorModeDark:
            return YES;
        default: {
            NSAppearanceName name = [NSAppearance.currentDrawingAppearance
                bestMatchFromAppearancesWithNames:@[NSAppearanceNameAqua, NSAppearanceNameDarkAqua]];
            return [name isEqualToString:NSAppearanceNameDarkAqua];
        }
    }
}

// Changes whenever a cached colour or font would be stale.
inline unsigned long styleToken() {
    return overridesGeneration() * 2 + (drawsDark() ? 1 : 0);
}

// The NSAppearance a forced colour mode gives the panel's views, nil with System (they follow the window).
inline NSAppearance *forcedAppearance() {
    switch (activeOverrides().colorMode) {
        case simplaylist::kColorModeLight:
            return [NSAppearance appearanceNamed:NSAppearanceNameAqua];
        case simplaylist::kColorModeDark:
            return [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
        default:
            return nil;
    }
}

// ---- Colours ----

// The user's colour for the role in the pair drawing now, nil when not set. Cached per pair until the overrides change.
inline NSColor *overrideColor(simplaylist::ColorRole role) {
    const simplaylist::AppearanceOverrides &overrides = activeOverrides();
    const BOOL dark = drawsDark();
    const uint32_t argb = overrides.color(role, dark);
    if (!simplaylist::colorIsSet(argb)) return nil;
    static NSColor *cache[2][simplaylist::kColorRoleCount];
    static unsigned long cacheGeneration = ~0UL;
    if (cacheGeneration != overridesGeneration()) {
        for (int pair = 0; pair < 2; pair++) {
            for (int i = 0; i < simplaylist::kColorRoleCount; i++) cache[pair][i] = nil;
        }
        cacheGeneration = overridesGeneration();
    }
    const int pair = dark ? 1 : 0;
    if (!cache[pair][(int)role]) cache[pair][(int)role] = JLColorFromARGB(argb);
    return cache[pair][(int)role];
}

inline NSColor *backgroundColor() {
    return overrideColor(simplaylist::ColorRole::Background) ?: fb2k_ui::backgroundColor();
}

inline NSColor *alternateRowColor() {
    NSColor *background = overrideColor(simplaylist::ColorRole::Background);
    if (!background) return fb2k_ui::alternateRowColor();
    NSColor *blended = [background blendedColorWithFraction:0.03
                                                    ofColor:overrideColor(simplaylist::ColorRole::Text) ?: [NSColor labelColor]];
    return blended ?: background;
}

inline NSColor *textColor() {
    return overrideColor(simplaylist::ColorRole::Text) ?: fb2k_ui::textColor();
}

inline NSColor *secondaryTextColor() {
    return overrideColor(simplaylist::ColorRole::DimmedText) ?: fb2k_ui::secondaryTextColor();
}

inline NSColor *selectedTextColor() {
    return overrideColor(simplaylist::ColorRole::SelectedText) ?: fb2k_ui::selectedTextColor();
}

inline NSColor *selectedBackgroundColor() {
    return overrideColor(simplaylist::ColorRole::SelectionBackground) ?: fb2k_ui::selectedBackgroundColor();
}

inline NSColor *nowPlayingBackgroundColor() {
    return overrideColor(simplaylist::ColorRole::NowPlayingRow) ?: fb2k_ui::nowPlayingBackgroundColor();
}

// The album header's title: the user's colour, else what the style drew it in (List's text colour, Rows' secondary).
inline NSColor *albumHeaderTextColor(NSColor *fallback) {
    return overrideColor(simplaylist::ColorRole::AlbumHeaderText) ?: fallback;
}

// The column header's text, the band's included.
inline NSColor *headerTextColor() {
    return overrideColor(simplaylist::ColorRole::ColumnHeaderText) ?: fb2k_ui::headerTextColor();
}

// The band's text was the text colour, not the header's secondary one.
inline NSColor *bandTextColor() {
    return overrideColor(simplaylist::ColorRole::ColumnHeaderText) ?: fb2k_ui::textColor();
}

inline NSColor *headerBackgroundColor(fb2k_ui::AccentMode accent = fb2k_ui::AccentMode::None) {
    // The bar's own colour, else the list's, as the bar follows the list's background by default.
    NSColor *background = overrideColor(simplaylist::ColorRole::ColumnHeaderBackground)
                              ?: overrideColor(simplaylist::ColorRole::Background);
    if (!background) return fb2k_ui::headerBackgroundColor(accent);
    return accent == fb2k_ui::AccentMode::Tinted ? fb2k_ui::blendColors(background, [NSColor controlAccentColor], 0.2)
                                                 : background;
}

// A set background is drawn in glass mode too: glass is what the user turned on to see through, but a colour they
// picked for the bar is theirs.
inline NSColor *headerBackgroundColorForGlass(fb2k_ui::AccentMode accent = fb2k_ui::AccentMode::None) {
    if (overrideColor(simplaylist::ColorRole::ColumnHeaderBackground)) return simplaylist_ui::headerBackgroundColor(accent);
    return fb2k_ui::headerBackgroundColorForGlass(accent);  // glass: the list's colour isn't drawn, so neither is the bar's
}

// A highlight over a colour the user picked would tint it.
inline NSColor *headerTopHighlightColor(fb2k_ui::AccentMode accent = fb2k_ui::AccentMode::None) {
    if (overrideColor(simplaylist::ColorRole::ColumnHeaderBackground)) return nil;
    return fb2k_ui::headerTopHighlightColor(accent);
}

inline NSColor *headerTopHighlightColorForGlass(fb2k_ui::AccentMode accent = fb2k_ui::AccentMode::None) {
    if (overrideColor(simplaylist::ColorRole::ColumnHeaderBackground)) return nil;
    return fb2k_ui::headerTopHighlightColorForGlass(accent);
}

// What the role draws in with nothing set, resolved for one appearance, as the Appearance page shows it in a role's
// well. The roles that start from another (the header's background, the album header's text) show what they start from.
inline NSColor *systemColorFor(simplaylist::ColorRole role, BOOL dark) {
    __block NSColor *resolved = nil;
    NSAppearance *appearance = [NSAppearance appearanceNamed:dark ? NSAppearanceNameDarkAqua : NSAppearanceNameAqua];
    [appearance performAsCurrentDrawingAppearance:^{
        NSColor *color = nil;
        switch (role) {
            case simplaylist::ColorRole::Background:
            case simplaylist::ColorRole::ColumnHeaderBackground:
                color = fb2k_ui::backgroundColor();
                break;
            case simplaylist::ColorRole::Text:
            case simplaylist::ColorRole::AlbumHeaderText:
                color = fb2k_ui::textColor();
                break;
            case simplaylist::ColorRole::DimmedText:
            case simplaylist::ColorRole::ColumnHeaderText:
                color = fb2k_ui::secondaryTextColor();
                break;
            case simplaylist::ColorRole::SelectionBackground:
                color = fb2k_ui::selectedBackgroundColor();
                break;
            case simplaylist::ColorRole::SelectedText:
                color = fb2k_ui::selectedTextColor();
                break;
            default:
                color = fb2k_ui::nowPlayingBackgroundColor();
                break;
        }
        resolved = [color colorUsingColorSpace:[NSColorSpace displayP3ColorSpace]] ?: color;
    }];
    return resolved;
}

// ---- Font sizes ----

// The size for the role: the user's, else the automatic one the caller has for its style and display size.
inline CGFloat fontSize(simplaylist::FontRole role, CGFloat automatic) {
    const int32_t set = activeOverrides().font(role);
    return set > 0 ? (CGFloat)set : automatic;
}

// The track text, as fb2k_ui::rowFont, whose size the display size gives.
inline CGFloat rowFontSize(fb2k_ui::SizeVariant size) {
    return fontSize(simplaylist::FontRole::TrackText, fb2k_ui::rowFontSize(size));
}

inline NSFont *rowFont(fb2k_ui::SizeVariant size = fb2k_ui::SizeVariant::Normal) {
    return [NSFont systemFontOfSize:simplaylist_ui::rowFontSize(size)];
}

// The details: List's other columns and the right side of Rows' tracks (the length). Their automatic size is the
// display size's, as the track text's is, so the two start equal.
inline CGFloat detailsFontSize(fb2k_ui::SizeVariant size) {
    return fontSize(simplaylist::FontRole::Details, fb2k_ui::rowFontSize(size));
}

inline NSFont *detailsFont(fb2k_ui::SizeVariant size = fb2k_ui::SizeVariant::Normal) {
    return [NSFont systemFontOfSize:simplaylist_ui::detailsFontSize(size)];
}

inline NSFont *detailsMonospacedDigitFont(fb2k_ui::SizeVariant size = fb2k_ui::SizeVariant::Normal) {
    return [NSFont monospacedDigitSystemFontOfSize:simplaylist_ui::detailsFontSize(size) weight:NSFontWeightRegular];
}

// The column header bar, and a bound panel's band (its automatic size is the header size's).
inline CGFloat headerFontSize(fb2k_ui::SizeVariant size) {
    return fontSize(simplaylist::FontRole::ColumnHeader, fb2k_ui::headerFontSize(size));
}

inline NSFont *headerFont(fb2k_ui::SizeVariant size = fb2k_ui::SizeVariant::Normal) {
    return [NSFont systemFontOfSize:simplaylist_ui::headerFontSize(size) weight:NSFontWeightRegular];
}

// The album header's title, at the size the style draws it without an override. Its duration and badge take this size.
inline CGFloat albumHeaderFontSize(CGFloat automatic) {
    return fontSize(simplaylist::FontRole::AlbumHeader, automatic);
}

inline CGFloat subgroupHeaderFontSize(CGFloat automatic) {
    return fontSize(simplaylist::FontRole::SubgroupHeader, automatic);
}

}  // namespace simplaylist_ui
