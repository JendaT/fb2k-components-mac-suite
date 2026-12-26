#pragma once

//
// Names this component is known by: the About text, the layout element's
// match_name and the preferences info popover all read them from here.
// Macros, because the About text is put together by the preprocessor.
//

#define JL_COMPONENT_FILE "foo_jl_wave_seekbar"
#define JL_COMPONENT_TITLE "Waveform Seekbar"
#define JL_LAYOUT_NAME "waveform-seekbar"
// Other names match_name accepts. Never drop one: saved layouts refer to them.
#define JL_LAYOUT_ALIASES "Waveform Seekbar", "waveform_seekbar", \
    "waveform-seekbar-mac", "wave_seekbar", "foo_wave_seekbar", \
    "foo_jl_wave_seekbar", "jl_wave_seekbar"
#define JL_LAYOUT_PARAMETERS ""
#define JL_PREFERENCES_PATH "Display > Waveform Seekbar"
#define JL_COMPONENT_FEATURES \
    "Features:\n" \
    "- Full-track waveform with per-track loudness analysis (BS.1770)\n" \
    "- Layered, Simple (two-tone, glow, heat) and Classic (solid, heat map, rainbow) styles\n" \
    "- 24 animated GPU designs in seven categories, each with its own settings\n" \
    "- Stereo, mono or split (L up, R down) channels\n" \
    "- Hover readout, loudness summary and clip markers\n" \
    "- Time ruler and dB level scale\n" \
    "- Click or drag to seek; zoom with pinch or scroll, following the cursor\n" \
    "- With BPM Analyzer: phrase markers, beat jumps and gapless beat loops\n" \
    "- Played part dimming with animated cursor effects, synced to the beat\n" \
    "- Phosphor and other color themes in Display P3, light/dark colors, glass background\n" \
    "- Waveform cache with size and age limits\n" \
    "- Lock width/height via context menu"
