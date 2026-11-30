//
//  JLShellTheme.mm
//  foo_jl_shell
//

#import "JLShellTheme.h"

namespace {

constexpr CGFloat kGlassPanelAlpha = 0.62;
constexpr CGFloat kClearPanelAlpha = 0.40;  // Clear glass (P12-6): more of the blur shows through
constexpr CGFloat kHairlineLight = 0.07;
constexpr CGFloat kHairlineDark = 0.08;
constexpr CGFloat kClearHairlineLight = 0.10;  // the lighter fill needs a firmer edge
constexpr CGFloat kClearHairlineDark = 0.12;
constexpr CGFloat kHairlineContrast = 0.25;

struct AppearanceKind {
    bool dark;
    bool highContrast;
};

AppearanceKind JLShellAppearanceKind(NSAppearance* appearance) {
    NSAppearanceName best = [appearance bestMatchFromAppearancesWithNames:@[
        NSAppearanceNameAqua,
        NSAppearanceNameDarkAqua,
        NSAppearanceNameAccessibilityHighContrastAqua,
        NSAppearanceNameAccessibilityHighContrastDarkAqua,
    ]];
    const bool dark = [best isEqualToString:NSAppearanceNameDarkAqua] ||
                      [best isEqualToString:NSAppearanceNameAccessibilityHighContrastDarkAqua];
    const bool highContrast = [best isEqualToString:NSAppearanceNameAccessibilityHighContrastAqua] ||
                              [best isEqualToString:NSAppearanceNameAccessibilityHighContrastDarkAqua];
    return {dark, highContrast};
}

NSColor* JLShellRGB(unsigned rgb) {
    return [NSColor colorWithSRGBRed:((rgb >> 16) & 0xFF) / 255.0
                               green:((rgb >> 8) & 0xFF) / 255.0
                                blue:(rgb & 0xFF) / 255.0
                               alpha:1.0];
}

}  // namespace

BOOL JLShellHasLiquidGlass(void) {
#if __MAC_OS_X_VERSION_MAX_ALLOWED >= 260000
    if (@available(macOS 26.0, *)) return YES;
#endif
    return NO;
}

BOOL JLShellIncreaseContrast(void) {
    return NSWorkspace.sharedWorkspace.accessibilityDisplayShouldIncreaseContrast;
}

jlshell::EffectiveLook JLShellCurrentLook(jlshell::Look stored, jlshell::Corners corners, jlshell::GlassStyle glass) {
    const bool reduceTransparency = NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceTransparency;
    return jlshell::effectiveLook(stored, corners, glass, reduceTransparency, JLShellIncreaseContrast(),
                                  JLShellHasLiquidGlass());
}

NSColor* JLShellCanvasColor(void) {
    static NSColor* color = [NSColor colorWithName:@"JLShellCanvas"
                                   dynamicProvider:^NSColor*(NSAppearance* appearance) {
        return JLShellAppearanceKind(appearance).dark ? JLShellRGB(0x0B0B0C) : JLShellRGB(0xE5E5EA);
    }];
    return color;
}

NSColor* JLShellPanelFillColor(const jlshell::EffectiveLook& look) {
    // controlBackgroundColor is itself dynamic; it resolves under the current
    // drawing appearance, which is why callers resolve inside
    // performAsCurrentDrawingAppearance.
    if (look.look == jlshell::Look::Solid) return NSColor.controlBackgroundColor;
    static NSColor* glass = [NSColor colorWithName:@"JLShellPanelGlass"
                                   dynamicProvider:^NSColor*(NSAppearance* appearance) {
        return [NSColor.controlBackgroundColor colorWithAlphaComponent:kGlassPanelAlpha];
    }];
    static NSColor* clear = [NSColor colorWithName:@"JLShellPanelClear"
                                   dynamicProvider:^NSColor*(NSAppearance* appearance) {
        return [NSColor.controlBackgroundColor colorWithAlphaComponent:kClearPanelAlpha];
    }];
    return look.clear ? clear : glass;
}

NSColor* JLShellHairlineColor(BOOL clear) {
    static NSColor* frosted = [NSColor colorWithName:@"JLShellHairline"
                                     dynamicProvider:^NSColor*(NSAppearance* appearance) {
        const AppearanceKind kind = JLShellAppearanceKind(appearance);
        const CGFloat alpha = kind.highContrast ? kHairlineContrast : kind.dark ? kHairlineDark : kHairlineLight;
        return kind.dark ? [NSColor colorWithWhite:1 alpha:alpha] : [NSColor colorWithWhite:0 alpha:alpha];
    }];
    static NSColor* clearColor = [NSColor colorWithName:@"JLShellHairlineClear"
                                        dynamicProvider:^NSColor*(NSAppearance* appearance) {
        const AppearanceKind kind = JLShellAppearanceKind(appearance);
        const CGFloat alpha = kind.highContrast ? kHairlineContrast : kind.dark ? kClearHairlineDark : kClearHairlineLight;
        return kind.dark ? [NSColor colorWithWhite:1 alpha:alpha] : [NSColor colorWithWhite:0 alpha:alpha];
    }];
    return clear ? clearColor : frosted;
}
