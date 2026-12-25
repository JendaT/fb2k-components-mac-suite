//
//  JLShellTheme.mm
//  foo_jl_shell
//

#import "JLShellTheme.h"
#import "Bridge.h"

#include "shell/ShellPalette.h"

namespace {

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

/// The panels' fill of a Glass look.
NSColor* JLShellGlassFill(NSString* name, bool clear) {
    const CGFloat alpha = jl::shell::panelAlpha({.look = jl::shell::Look::Glass, .clear = clear});
    return [NSColor colorWithName:name dynamicProvider:^NSColor*(NSAppearance* appearance) {
        return [NSColor.controlBackgroundColor colorWithAlphaComponent:alpha];
    }];
}

NSColor* JLShellHairline(NSString* name, bool clear) {
    return [NSColor colorWithName:name dynamicProvider:^NSColor*(NSAppearance* appearance) {
        const AppearanceKind kind = JLShellAppearanceKind(appearance);
        const jl::Rgba colour = jl::shell::hairlineColour(kind.dark, kind.highContrast, clear);
        return [NSColor colorWithWhite:colour.r alpha:colour.a];
    }];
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

jl::shell::EffectiveLook JLShellCurrentLook(jl::shell::Look stored, jl::shell::Corners corners, jl::shell::GlassStyle glass) {
    const bool reduceTransparency = NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceTransparency;
    return jl::shell::effectiveLook(stored, corners, glass, reduceTransparency, JLShellIncreaseContrast(),
                                  JLShellHasLiquidGlass());
}

void JLShellDrawSymbol(NSString* name, NSRect box, NSColor* tint) {
    NSImage* image = [NSImage imageWithSystemSymbolName:name accessibilityDescription:nil];
    if (!image) return;
    NSImageSymbolConfiguration* config = [NSImageSymbolConfiguration configurationWithPaletteColors:@[tint]];
    image = [image imageWithSymbolConfiguration:config] ?: image;
    const NSSize size = image.size;
    if (size.width <= 0 || size.height <= 0) return;
    [image drawInRect:jl::cg(jl::aspectFit(jl::size(size), jl::rect(box))) fromRect:NSZeroRect operation:NSCompositingOperationSourceOver fraction:1
       respectFlipped:YES hints:nil];
}

void JLShellDrawButtonWell(NSRect bounds, NSColor* tint, CGFloat radius, BOOL selected) {
    const jl::shell::ButtonWell well = jl::shell::buttonWell(selected, JLShellIncreaseContrast());
    NSBezierPath* path = [NSBezierPath bezierPathWithRoundedRect:NSInsetRect(bounds, well.kInset, well.kInset)
                                                        xRadius:radius yRadius:radius];
    [[tint colorWithAlphaComponent:well.fill] setFill];
    [path fill];
    [[tint colorWithAlphaComponent:well.stroke] setStroke];
    path.lineWidth = well.kLineWidth;
    [path stroke];
}

NSColor* JLShellCanvasColor(void) {
    static NSColor* color = [NSColor colorWithName:@"JLShellCanvas"
                                   dynamicProvider:^NSColor*(NSAppearance* appearance) {
        return jl::colour({jl::Colour{jl::shell::canvasColour(JLShellAppearanceKind(appearance).dark)}}, nil);
    }];
    return color;
}

NSColor* JLShellPanelFillColor(const jl::shell::EffectiveLook& look) {
    // controlBackgroundColor is itself dynamic; it resolves under the current
    // drawing appearance, which is why callers resolve inside
    // performAsCurrentDrawingAppearance.
    if (look.look == jl::shell::Look::Solid) return NSColor.controlBackgroundColor;
    static NSColor* const glass = JLShellGlassFill(@"JLShellPanelGlass", false);
    static NSColor* const clear = JLShellGlassFill(@"JLShellPanelClear", true);
    return look.clear ? clear : glass;
}

NSColor* JLShellHairlineColor(BOOL clear) {
    static NSColor* const frosted = JLShellHairline(@"JLShellHairline", false);
    static NSColor* const clearColor = JLShellHairline(@"JLShellHairlineClear", true);
    return clear ? clearColor : frosted;
}
