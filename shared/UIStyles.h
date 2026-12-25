//
//  UIStyles.h
//  Shared UI styles for foobar2000 macOS components
//
//  Common visual definitions to ensure consistent look across:
//  - foo_jl_simplaylist_mac
//  - foo_jl_queue_manager
//  - Other list-based UI components
//

#pragma once

#import <Cocoa/Cocoa.h>

#include "common/UiMetrics.h"

namespace fb2k_ui {

// Sizes and strengths: core/common/UiMetrics.h
using jl::ui::SizeVariant;     // display density
using jl::ui::AccentMode;      // the column header bar
using jl::ui::rowHeight, jl::ui::rowFontSize, jl::ui::headerHeight, jl::ui::headerFontSize;
using jl::ui::kHeaderTextPadding, jl::ui::kCellTextPadding, jl::ui::kResizeHandleWidth, jl::ui::kStatusBarFontSize;

static const CGFloat kDefaultRowHeight = 22.0;
static const CGFloat kDefaultHeaderHeight = 22.0;
static const CGFloat kHeaderFontSize = 11.0;
static const CGFloat kRowFontSize = 12.0;

// Appearance detection
inline BOOL isDarkMode() {
    NSAppearance *appearance = [NSApp effectiveAppearance];
    return [appearance bestMatchFromAppearancesWithNames:
            @[NSAppearanceNameDarkAqua, NSAppearanceNameAqua]] == NSAppearanceNameDarkAqua;
}

inline BOOL shouldReduceTransparency() {
    return [[NSWorkspace sharedWorkspace] accessibilityDisplayShouldReduceTransparency];
}

// Color blending helper
inline NSColor* blendColors(NSColor* base, NSColor* overlay, CGFloat factor) {
    NSColor *baseRGB = [base colorUsingColorSpace:[NSColorSpace sRGBColorSpace]];
    NSColor *overlayRGB = [overlay colorUsingColorSpace:[NSColorSpace sRGBColorSpace]];
    if (!baseRGB || !overlayRGB) return base;
    CGFloat r = baseRGB.redComponent * (1 - factor) + overlayRGB.redComponent * factor;
    CGFloat g = baseRGB.greenComponent * (1 - factor) + overlayRGB.greenComponent * factor;
    CGFloat b = baseRGB.blueComponent * (1 - factor) + overlayRGB.blueComponent * factor;
    return [NSColor colorWithSRGBRed:r green:g blue:b alpha:1.0];
}

// Background colors
inline NSColor* backgroundColor() {
    return [NSColor controlBackgroundColor];
}

inline NSColor* alternateRowColor() {
    return [[NSColor controlBackgroundColor] blendedColorWithFraction:jl::ui::kAlternateRowTint
                                                              ofColor:[NSColor labelColor]];
}

// Header colors (accent and glass aware)
inline NSColor* headerBackgroundColor(AccentMode accent = AccentMode::None) {
    NSColor *base = backgroundColor();
    if (accent == AccentMode::Tinted) {
        return blendColors(base, [NSColor controlAccentColor], jl::ui::kHeaderAccentTint);
    }
    return base;
}

inline NSColor* headerBackgroundColorForGlass(AccentMode accent = AccentMode::None) {
    if (shouldReduceTransparency()) {
        return [headerBackgroundColor(accent) colorWithAlphaComponent:jl::ui::kGlassHeaderOpaqueAlpha];
    }
    if (accent == AccentMode::Tinted) {
        return [[NSColor controlAccentColor] colorWithAlphaComponent:jl::ui::kGlassHeaderAccentAlpha];
    }
    return nil;
}

inline NSColor* headerTopHighlightColor(AccentMode accent = AccentMode::None) {
    if (accent != AccentMode::None) return nil;
    return [[NSColor whiteColor] colorWithAlphaComponent:jl::ui::headerHighlightAlpha(isDarkMode())];
}

inline NSColor* headerTopHighlightColorForGlass(AccentMode accent = AccentMode::None) {
    if (accent != AccentMode::None) return nil;
    if (shouldReduceTransparency()) {
        return headerTopHighlightColor(accent);
    }
    return nil;
}

inline NSColor* headerBottomBorderColor() {
    return [NSColor separatorColor];
}

inline NSColor* headerDividerColor() {
    return [NSColor separatorColor];
}

// Selection colors
inline NSColor* selectedBackgroundColor() {
    return [NSColor selectedContentBackgroundColor];
}

// Now playing row fill. A new colour on each call, so it resolves with the appearance current where it is called.
inline NSColor* nowPlayingBackgroundColor() {
    return [[NSColor systemYellowColor] colorWithAlphaComponent:jl::ui::kNowPlayingAlpha];
}

// System accent color, for accented text such as a queue position
inline NSColor* accentColor() {
    return [NSColor controlAccentColor];
}

// Text colors
inline NSColor* textColor() {
    return [NSColor labelColor];
}

inline NSColor* selectedTextColor() {
    return [NSColor selectedMenuItemTextColor];
}

inline NSColor* secondaryTextColor() {
    return [NSColor secondaryLabelColor];
}

inline NSColor* headerTextColor() {
    return [NSColor secondaryLabelColor];
}

// Separator and indicator colors
inline NSColor* separatorColor() {
    return [NSColor separatorColor];
}

inline NSColor* dropIndicatorColor() {
    return [NSColor systemBlueColor];
}

inline NSColor* focusRingColor() {
    return [NSColor selectedContentBackgroundColor];
}

// Glass container helpers
inline NSView* createGlassContainer(NSRect frame) {
    NSVisualEffectView *effectView = [[NSVisualEffectView alloc] initWithFrame:frame];
    effectView.material = NSVisualEffectMaterialSidebar;
    effectView.blendingMode = NSVisualEffectBlendingModeBehindWindow;
    effectView.state = NSVisualEffectStateActive;
    return effectView;
}

inline void configureScrollViewForGlass(NSScrollView *scrollView, BOOL glass) {
    if (glass) {
        scrollView.drawsBackground = NO;
        scrollView.backgroundColor = [NSColor clearColor];
    } else {
        scrollView.drawsBackground = YES;
        scrollView.backgroundColor = backgroundColor();
    }
}

// Font helpers
inline NSFont* headerFont(SizeVariant size = SizeVariant::Normal) {
    return [NSFont systemFontOfSize:headerFontSize(size) weight:NSFontWeightRegular];
}

inline NSFont* rowFont(SizeVariant size = SizeVariant::Normal) {
    return [NSFont systemFontOfSize:rowFontSize(size)];
}

inline NSFont* monospacedDigitFont(SizeVariant size = SizeVariant::Normal) {
    return [NSFont monospacedDigitSystemFontOfSize:rowFontSize(size) weight:NSFontWeightRegular];
}

inline NSFont* statusBarFont() {
    return [NSFont systemFontOfSize:kStatusBarFontSize];
}

} // namespace fb2k_ui
