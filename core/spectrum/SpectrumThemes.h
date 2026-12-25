//
//  SpectrumThemes.h
//
//  Curated color presets (MiniMeters-style). A theme stamps the bar,
//  background, and grid colors for both light and dark appearance at once.
//  Index 0 is "Custom" (applying it is a no-op); real presets start at 1.
//

#pragma once

#include "spectrum/SpectrumSettings.h"

JL_COMPONENT_BEGIN(spectrum)

struct Theme {
    const char* name;
    std::uint32_t barLight,  bgLight,  gridLight;
    std::uint32_t barDark,   bgDark,   gridDark;
};

// ARGB (0xAARRGGBB). Light variants adapt each palette to a light background.
inline constexpr Theme kThemes[] = {
    // 0: Custom sentinel — values mirror Default but are never applied.
    { "Custom",
      0xFF2E7DD1, 0xFFF2F2F2, 0xFF808080,   0xFF4DA3F0, 0xFF161616, 0xFF909090 },

    { "Default (Blue)",
      0xFF2E7DD1, 0xFFF2F2F2, 0xFF808080,   0xFF4DA3F0, 0xFF161616, 0xFF909090 },

    { "Classic (Green)",
      0xFF1B8A3A, 0xFFF4F4F4, 0xFF9AA0A0,   0xFF33FF66, 0xFF0A0A0A, 0xFF4D4D4D },

    { "Nord",
      0xFF5E81AC, 0xFFECEFF4, 0xFFB0B6C0,   0xFF88C0D0, 0xFF2E3440, 0xFF4C566A },

    { "Dracula",
      0xFF8B5CF6, 0xFFF8F8F2, 0xFFCFCFD6,   0xFFBD93F9, 0xFF282A36, 0xFF44475A },

    { "Gruvbox",
      0xFFD65D0E, 0xFFFBF1C7, 0xFFBDB4A0,   0xFFFE8019, 0xFF282828, 0xFF504945 },

    { "Solarized",
      0xFF268BD2, 0xFFFDF6E3, 0xFF93A1A1,   0xFF268BD2, 0xFF002B36, 0xFF586E75 },

    { "Tokyo Night",
      0xFF3D59A1, 0xFFD5D6DB, 0xFFA8AECB,   0xFF7AA2F7, 0xFF1A1B26, 0xFF414868 },

    { "Catppuccin",
      0xFF8839EF, 0xFFEFF1F5, 0xFFBCC0CC,   0xFFCBA6F7, 0xFF1E1E2E, 0xFF45475A },

    { "Monokai",
      0xFF4E9A06, 0xFFF8F8F2, 0xFFC8C8B8,   0xFFA6E22E, 0xFF272822, 0xFF49483E },

    { "Sunset",
      0xFFE8551A, 0xFFFFF3EC, 0xFFD8B8A0,   0xFFFF6B35, 0xFF1A0F0A, 0xFF4D3326 },

    // Named after CRT phosphors. Added after the older themes so a saved theme
    // index keeps its meaning; the menu lists them first (kThemeMenuOrder). One
    // colour per theme: the level colour, a near-black background tinted
    // towards it, and a pale grid.
    { "P31 green",
      0xFF1B8A3A, 0xFFF1F5F2, 0xFF5F7A66,   0xFF4CFF7C, 0xFF0C120E, 0xFFB8E6C4 },

    { "P3 amber",
      0xFFB86A00, 0xFFF7F3EA, 0xFF7D6E55,   0xFFFFB000, 0xFF130F07, 0xFFE8D4AE },

    { "P4 white",
      0xFF3C434B, 0xFFF4F5F6, 0xFF6E767E,   0xFFE6EDF2, 0xFF0F1113, 0xFFD5DCE2 },

    { "P7 blue",
      0xFF2D6CC0, 0xFFF0F4F9, 0xFF64748A,   0xFF6FB7FF, 0xFF0A0E15, 0xFFC4D6EC },
};

inline constexpr int kThemeCount = (int)(sizeof(kThemes) / sizeof(kThemes[0]));
static_assert(sizeof(kThemes) / sizeof(kThemes[0]) == 15, "update kThemeMenuOrder");

// Theme menu order: Custom, the phosphors, then the rest.
inline constexpr int kThemeMenuOrder[] = { 0, 11, 12, 13, 14, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10 };

// Store a theme's colors. No-op for index 0 (Custom) or invalid.
inline void applyTheme(SettingsStore& store, int index) {
    if (index <= 0 || index >= kThemeCount) return;
    const Theme& t = kThemes[index];
    store.setInt(kKeyBarColorLight,  t.barLight);
    store.setInt(kKeyBgColorLight,   t.bgLight);
    store.setInt(kKeyGridColorLight, t.gridLight);
    store.setInt(kKeyBarColorDark,   t.barDark);
    store.setInt(kKeyBgColorDark,    t.bgDark);
    store.setInt(kKeyGridColorDark,  t.gridDark);
}

JL_COMPONENT_END
