//
//  PanelBackground.h
//  Shared panel background setting
//
//  One setting, shared by Playlist Organizer, SimPlaylist and Playback Controls,
//  so the list panels can match the dark visualizer panels. It lives in
//  foobar2000's configStore under a jl_shared key; every component reads the
//  same key and listens for changes, so editing it in one place updates all.
//
//  Requires the foobar2000 SDK (fb2k::configStore) and Cocoa.
//

#pragma once

#import <Cocoa/Cocoa.h>
#include <functional>
#include <cstdint>

namespace jl_panel_bg {

// Active value: 0 = follow the system, otherwise the custom color as 0xAARRGGBB.
// Panels listen to this key only.
static const char* const kKeyActive = "jl_shared.panel_background";
// Last custom color, so switching back to Custom restores it.
static const char* const kKeyLastColor = "jl_shared.panel_background.last_color";

// Matches the Spectrum analyzer's default dark background
constexpr uint32_t kDefaultCustomColor = 0xFF130F07;

inline uint32_t activeValue() {
    try {
        auto store = fb2k::configStore::get();
        if (!store.is_valid()) return 0;
        return static_cast<uint32_t>(store->getConfigInt(kKeyActive, 0));
    } catch (...) {
        return 0;
    }
}

inline bool isCustom() {
    return activeValue() != 0;
}

inline NSColor* colorFromARGB(uint32_t argb) {
    return [NSColor colorWithSRGBRed:((argb >> 16) & 0xFF) / 255.0
                               green:((argb >> 8) & 0xFF) / 255.0
                                blue:(argb & 0xFF) / 255.0
                               alpha:1.0];
}

inline uint32_t argbFromColor(NSColor* color) {
    NSColor* rgb = [color colorUsingColorSpace:[NSColorSpace sRGBColorSpace]];
    if (!rgb) return kDefaultCustomColor;
    auto channel = [](CGFloat v) -> uint32_t {
        return static_cast<uint32_t>(lround(fmin(fmax(v, 0.0), 1.0) * 255.0));
    };
    return 0xFF000000u | (channel(rgb.redComponent) << 16) |
           (channel(rgb.greenComponent) << 8) | channel(rgb.blueComponent);
}

// The custom color, or nil when following the system
inline NSColor* customColor() {
    uint32_t v = activeValue();
    return v ? colorFromARGB(v) : nil;
}

// The color Custom uses: the active one, else the last one picked, else the default
inline uint32_t lastCustomColor() {
    uint32_t v = activeValue();
    if (v) return v;
    try {
        auto store = fb2k::configStore::get();
        if (!store.is_valid()) return kDefaultCustomColor;
        uint32_t last = static_cast<uint32_t>(store->getConfigInt(kKeyLastColor, 0));
        return last ? last : kDefaultCustomColor;
    } catch (...) {
        return kDefaultCustomColor;
    }
}

inline void setCustomColor(uint32_t argb) {
    argb |= 0xFF000000u;  // always opaque, and never 0 (0 means "system")
    try {
        auto store = fb2k::configStore::get();
        if (!store.is_valid()) return;
        store->setConfigInt(kKeyLastColor, argb);
        store->setConfigInt(kKeyActive, argb);
    } catch (...) {
    }
}

inline void setSystem() {
    try {
        auto store = fb2k::configStore::get();
        if (!store.is_valid()) return;
        uint32_t v = activeValue();
        if (v) store->setConfigInt(kKeyLastColor, v);
        store->setConfigInt(kKeyActive, 0);
    } catch (...) {
    }
}

inline void setCustom(bool custom) {
    if (custom) setCustomColor(lastCustomColor());
    else setSystem();
}

// Appearance whose text colors read well on the given background:
// dark backgrounds get Dark Aqua (light text), light ones get Aqua.
// Returns nil when there is no custom color (inherit the window's).
inline NSAppearance* appearanceForBackground(NSColor* color) {
    if (!color) return nil;
    NSColor* rgb = [color colorUsingColorSpace:[NSColorSpace sRGBColorSpace]];
    if (!rgb) return nil;
    CGFloat luma = 0.2126 * rgb.redComponent + 0.7152 * rgb.greenComponent + 0.0722 * rgb.blueComponent;
    return [NSAppearance appearanceNamed:(luma < 0.5 ? NSAppearanceNameDarkAqua : NSAppearanceNameAqua)];
}

// A slightly lifted shade for header bars drawn on top of the custom background
inline NSColor* headerShade(NSColor* color) {
    NSColor* rgb = [color colorUsingColorSpace:[NSColorSpace sRGBColorSpace]];
    if (!rgb) return color;
    NSAppearance* app = appearanceForBackground(rgb);
    BOOL dark = [app.name isEqualToString:NSAppearanceNameDarkAqua];
    return [rgb blendedColorWithFraction:0.06 ofColor:(dark ? NSColor.whiteColor : NSColor.blackColor)] ?: rgb;
}

// Calls f on the main thread whenever the setting changes (from any component).
// Keep the returned handle; releasing it stops the notifications.
inline fb2k::objRef observe(std::function<void()> f) {
    try {
        auto store = fb2k::configStore::get();
        if (!store.is_valid()) return nullptr;
        return store->addNotify(kKeyActive, [f] {
            std::function<void()> fn = f;
            dispatch_async(dispatch_get_main_queue(), ^{ fn(); });
        });
    } catch (...) {
        return nullptr;
    }
}

// ---- Preferences row helpers ----
// A "System / Custom" popup, a color well and a short note, laid out in one
// row of a flipped preferences view. The owning page implements two tiny
// actions that call popupChanged / wellChanged below.

inline void syncControls(NSPopUpButton* popup, NSColorWell* well) {
    BOOL custom = isCustom();
    [popup selectItemAtIndex:custom ? 1 : 0];
    well.color = colorFromARGB(lastCustomColor());
    well.enabled = custom;
}

inline void popupChanged(NSPopUpButton* popup, NSColorWell* well) {
    setCustom(popup.indexOfSelectedItem == 1);
    syncControls(popup, well);
}

inline void wellChanged(NSPopUpButton* popup, NSColorWell* well) {
    setCustomColor(argbFromColor(well.color));
    syncControls(popup, well);
}

// Adds label, popup, well and note at row y. Returns the row height used.
// note: e.g. @"Shared with Playlist Organizer and Playback Controls"
inline CGFloat addPreferencesRow(NSView* parent, CGFloat labelX, CGFloat controlX, CGFloat y,
                                 CGFloat labelWidth, NSString* note, id target,
                                 SEL popupAction, SEL wellAction,
                                 NSPopUpButton* __strong* outPopup, NSColorWell* __strong* outWell) {
    NSTextField* label = [NSTextField labelWithString:@"Background:"];
    label.frame = NSMakeRect(labelX, y + 3, labelWidth, 20);
    [parent addSubview:label];

    NSPopUpButton* popup = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(controlX, y, 100, 26) pullsDown:NO];
    [popup addItemWithTitle:@"System"];
    [popup addItemWithTitle:@"Custom"];
    popup.target = target;
    popup.action = popupAction;
    [parent addSubview:popup];

    NSColorWell* well = [[NSColorWell alloc] initWithFrame:NSMakeRect(controlX + 106, y + 2, 44, 22)];
    well.target = target;
    well.action = wellAction;
    well.continuous = YES;
    [parent addSubview:well];

    NSTextField* noteLabel = [NSTextField wrappingLabelWithString:note];
    noteLabel.frame = NSMakeRect(controlX + 158, y, 150, 28);
    noteLabel.font = [NSFont systemFontOfSize:10];
    noteLabel.textColor = [NSColor secondaryLabelColor];
    [parent addSubview:noteLabel];

    syncControls(popup, well);
    if (outPopup) *outPopup = popup;
    if (outWell) *outWell = well;
    return 30;
}

} // namespace jl_panel_bg
