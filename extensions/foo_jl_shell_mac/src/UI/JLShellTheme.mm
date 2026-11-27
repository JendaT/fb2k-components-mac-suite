//
//  JLShellTheme.mm
//  foo_jl_shell
//

#import "JLShellTheme.h"

namespace {

constexpr CGFloat kGlassPanelAlpha = 0.62;
constexpr CGFloat kHairlineLight = 0.07;
constexpr CGFloat kHairlineDark = 0.08;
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

jlshell::EffectiveLook JLShellCurrentLook(jlshell::Look stored) {
    const bool reduceTransparency = NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceTransparency;
    return jlshell::effectiveLook(stored, reduceTransparency, JLShellHasLiquidGlass());
}

NSColor* JLShellCanvasColor(void) {
    static NSColor* color = [NSColor colorWithName:@"JLShellCanvas"
                                   dynamicProvider:^NSColor*(NSAppearance* appearance) {
        return JLShellAppearanceKind(appearance).dark ? JLShellRGB(0x0B0B0C) : JLShellRGB(0xE5E5EA);
    }];
    return color;
}

NSColor* JLShellPanelFillColor(jlshell::Look look) {
    // controlBackgroundColor is itself dynamic; it resolves under the current
    // drawing appearance, which is why callers resolve inside
    // performAsCurrentDrawingAppearance.
    if (look == jlshell::Look::Solid) return NSColor.controlBackgroundColor;
    static NSColor* glass = [NSColor colorWithName:@"JLShellPanelGlass"
                                   dynamicProvider:^NSColor*(NSAppearance* appearance) {
        return [NSColor.controlBackgroundColor colorWithAlphaComponent:kGlassPanelAlpha];
    }];
    return glass;
}

NSColor* JLShellHairlineColor(void) {
    static NSColor* color = [NSColor colorWithName:@"JLShellHairline"
                                   dynamicProvider:^NSColor*(NSAppearance* appearance) {
        const AppearanceKind kind = JLShellAppearanceKind(appearance);
        const CGFloat alpha = kind.highContrast ? kHairlineContrast : kind.dark ? kHairlineDark : kHairlineLight;
        return kind.dark ? [NSColor colorWithWhite:1 alpha:alpha] : [NSColor colorWithWhite:0 alpha:alpha];
    }];
    return color;
}
