//
//  WaveformConfig.h
//  foo_wave_seekbar_mac
//
//  Configuration variables for the waveform seekbar
//

#pragma once

#include "../fb2k_sdk.h"

namespace waveform_config {

// Configuration GUIDs
static const GUID guid_cfg_display_mode = {
    0x1A2B3C4D, 0x5E6F, 0x7A8B,
    {0x9C, 0x0D, 0x1E, 0x2F, 0x3A, 0x4B, 0x5C, 0x6D}
};

static const GUID guid_cfg_shade_played = {
    0x2B3C4D5E, 0x6F7A, 0x8B9C,
    {0x0D, 0x1E, 0x2F, 0x3A, 0x4B, 0x5C, 0x6D, 0x7E}
};

static const GUID guid_cfg_flip_display = {
    0x3C4D5E6F, 0x7A8B, 0x9C0D,
    {0x1E, 0x2F, 0x3A, 0x4B, 0x5C, 0x6D, 0x7E, 0x8F}
};

static const GUID guid_cfg_cache_size_mb = {
    0x4D5E6F7A, 0x8B9C, 0x0D1E,
    {0x2F, 0x3A, 0x4B, 0x5C, 0x6D, 0x7E, 0x8F, 0x90}
};

static const GUID guid_cfg_cache_retention_days = {
    0x5E6F7A8B, 0x9C0D, 0x1E2F,
    {0x3A, 0x4B, 0x5C, 0x6D, 0x7E, 0x8F, 0x90, 0xA1}
};

// Color configuration GUIDs (light mode)
static const GUID guid_cfg_wave_color_light = {
    0x6F7A8B9C, 0x0D1E, 0x2F3A,
    {0x4B, 0x5C, 0x6D, 0x7E, 0x8F, 0x90, 0xA1, 0xB2}
};

static const GUID guid_cfg_played_color_light = {
    0x7A8B9C0D, 0x1E2F, 0x3A4B,
    {0x5C, 0x6D, 0x7E, 0x8F, 0x90, 0xA1, 0xB2, 0xC3}
};

static const GUID guid_cfg_bg_color_light = {
    0x8B9C0D1E, 0x2F3A, 0x4B5C,
    {0x6D, 0x7E, 0x8F, 0x90, 0xA1, 0xB2, 0xC3, 0xD4}
};

// Color configuration GUIDs (dark mode)
static const GUID guid_cfg_wave_color_dark = {
    0x9C0D1E2F, 0x3A4B, 0x5C6D,
    {0x7E, 0x8F, 0x90, 0xA1, 0xB2, 0xC3, 0xD4, 0xE5}
};

static const GUID guid_cfg_played_color_dark = {
    0x0D1E2F3A, 0x4B5C, 0x6D7E,
    {0x8F, 0x90, 0xA1, 0xB2, 0xC3, 0xD4, 0xE5, 0xF6}
};

static const GUID guid_cfg_bg_color_dark = {
    0x1E2F3A4B, 0x5C6D, 0x7E8F,
    {0x90, 0xA1, 0xB2, 0xC3, 0xD4, 0xE5, 0xF6, 0x07}
};

// Preferences page GUID (shared by page registration and "open preferences" actions)
static const GUID guid_preferences_page = {
    0xABCD1234, 0x5678, 0x9ABC,
    {0xDE, 0xF0, 0x12, 0x34, 0x56, 0x78, 0x9A, 0xBC}
};

// Waveform styles
// Stored under waveform_style. 0-2 are the original styles with their
// original values, so a style chosen before the redesign carries over.
enum Style {
    StyleSolid = 0,     // Classic: theme colour fading from the centre out in gradient bands
    StyleHeatMap = 1,   // Classic: colour per column by peak, blue -> green -> yellow -> red
    StyleRainbow = 2,   // Classic: hue runs through the rainbow across the track
    StyleLayered = 3,   // peak envelope around a loudness body, dBFS axis
    StyleTwoTone = 4,   // Simple: split L/R lanes, linear, flat peak and RMS core
    StyleGlow = 5,      // Simple: peaks fade to the tips, hot RMS core
    StyleHeat = 6,      // Simple: colour by amplitude, deep -> accent -> hot
    StyleCount
};

// Channels shown, stored under display_mode with the original values
enum ChannelMode {
    ChannelsStereo = 0, // L and R in their own lanes
    ChannelsMono = 1,   // mixed to one
    ChannelsSplit = 2,  // L up, R down around one centre line
    ChannelModeCount
};

// When the loudness summary badge shows
enum SummaryMode {
    SummaryOff = 0,
    SummaryOnHover = 1,
    SummaryAlways = 2
};

// How strongly Layered's body follows the spectral balance
enum BodyTint {
    BodyTintOff = 0,
    BodyTintSubtle = 1,
    BodyTintStrong = 2
};
constexpr float kBodyTintStrength[] = { 0.0f, 0.5f, 1.0f };

// The controls the cog at the bottom right offers on hover: none, the mixer
// (beat jumps and loops, clicks seek to a beat) or analytics (the loudness
// summary and the hover readout, as set in the preferences)
enum ControlsMode {
    ControlsNone = 0,
    ControlsMixer = 1,
    ControlsAnalytics = 2
};

// Which colour pair the seekbar draws with: the one for foobar2000's
// appearance, or always the light or the dark one
enum ColorMode {
    ColorModeSystem = 0,
    ColorModeLight = 1,
    ColorModeDark = 2
};

// Zoomed in, how the view follows the playback cursor: not at all; keeping
// it where it is once it is in view (panning moves that spot); or keeping it
// in the centre, the only mode that shows space beyond the track's ends
enum ZoomFollow {
    FollowNone = 0,
    FollowCursor = 1,
    FollowCentre = 2
};

// Where the hover readout sits
enum ReadoutPosition {
    ReadoutFollowsMouse = 0,
    ReadoutTopRight = 1,
    ReadoutBottomRight = 2      // above the loudness summary when that shows
};

// Default values
constexpr int kDefaultStyle = StyleTwoTone;
constexpr int kDefaultReadoutPosition = ReadoutFollowsMouse;
constexpr int kDefaultBodyTint = BodyTintOff;
constexpr int kDefaultGradientBands = 8;        // Classic Solid; choices in GradientBandTable.h
constexpr bool kDefaultHoverReadout = true;
constexpr int kDefaultSummaryMode = SummaryOnHover;
constexpr bool kDefaultClipMarkers = true;
constexpr int kDefaultClipMarkerOpacity = 67;  // percent
constexpr int kMinClipMarkerOpacity = 20;
constexpr int kMaxClipMarkerOpacity = 100;
constexpr int kDefaultTextSize = 14;            // overlay and scale text, pt
constexpr int kTextSizes[] = { 10, 12, 14, 16 };
constexpr bool kDefaultTimeRuler = false;
constexpr bool kDefaultLevelScale = true;
constexpr int kDefaultChannelMode = ChannelsStereo;
// Played part: dimmed by an overlay of the background, shaped at the cursor.
// Stored under cursor_effect by number, so the numbers stay put: a retired
// effect keeps its number and loads as another (cursorEffectFromStored).
enum CursorEffect {
    CursorEffectNone = 0,           // Sharp transition, no effect
    CursorEffectGradient = 1,       // Fade gradient at edge
    CursorEffectGlow = 2,           // Bloom from the cursor line, pulsing
    CursorEffectScanline = 3,       // Multiple thin vertical lines
    CursorEffectPulse = 4,          // Breathing played area
    CursorEffectTrail = 5,          // Retired (a longer Gradient): loads as Gradient
    CursorEffectShimmer = 6,        // Oscillating brightness bands
    CursorEffectParticles = 7,      // Sparks off the waveform, more where louder (experimental)
    CursorEffectFirewall = 8,       // Flames standing on the cursor (experimental)
    CursorEffectEarthcrusher = 9,   // Jagged cursor, cracked scorched waveform behind it (experimental)
    CursorEffectCount
};

// The effect to draw for a stored value: Trail as Gradient, anything unknown
// as None (the default)
constexpr int cursorEffectFromStored(int64_t stored) {
    if (stored == CursorEffectTrail) return CursorEffectGradient;
    return stored >= 0 && stored < CursorEffectCount ? (int)stored : CursorEffectNone;
}

// Effects that move by themselves: redrawn every frame while playing
constexpr bool cursorEffectAnimates(int effect) {
    switch (effect) {
        case CursorEffectGlow: case CursorEffectScanline: case CursorEffectPulse: case CursorEffectShimmer:
        case CursorEffectParticles: case CursorEffectFirewall: case CursorEffectEarthcrusher:
            return true;
        default:
            return false;
    }
}

// Animated effects whose pulse follows the beat with BPM sync on. Particles
// burst on the music's own beats, from the waveform's level.
constexpr bool cursorEffectSyncsToBeat(int effect) {
    return cursorEffectAnimates(effect) && effect != CursorEffectParticles;
}
constexpr bool kDefaultShadePlayedPortion = true;
constexpr int kDefaultPlayedDimming = 25;       // percent: 0 = as bright as the rest
constexpr int kDefaultCursorEffect = CursorEffectNone;
constexpr bool kDefaultBpmSync = false;         // sync animated cursor effects to the track's BPM
constexpr bool kDefaultCursorTime = false;       // elapsed time chip beside the cursor
constexpr bool kDefaultGlassBackground = false; // Opaque background by default
constexpr int kDefaultColorMode = ColorModeSystem;
constexpr bool kDefaultZoomEnabled = true;
constexpr bool kDefaultZoomDetail = false;      // fine detail: more disk per track, see TrackAnalyzer.h
constexpr bool kDefaultPhraseMarkers = false;   // off until validated against a library
constexpr int kDefaultPhraseLength = 32;
constexpr bool kDefaultPhraseBreakColours = true;
constexpr bool kDefaultPhraseFollowGrid = true;
constexpr int kDefaultControlsMode = ControlsNone;
constexpr int kDefaultMixerOutputBufferMs = 100;   // a loop or jump change is heard after about this
constexpr int kMixerOutputBufferChoices[] = { 0, 50, 100, 150, 200 };
constexpr bool kDefaultSnapToBeat = true;        // mixer: a click jumps to the nearest beat, keeping the beat
constexpr bool kDefaultLockRelative = true;     // a locked size stays in proportion on another display
constexpr int kMinLockedWidth = 100;            // points; the element's own minimum size
constexpr int kMinLockedHeight = 40;
constexpr int kDefaultZoomFollow = FollowNone;
constexpr int kDefaultCacheSizeMB = 2048;
constexpr int kDefaultCacheRetentionDays = 180;

// Default colors (ARGB): the P4 white theme
constexpr uint32_t kDefaultWaveColorLight = 0xFF3C434B;
constexpr uint32_t kDefaultBgColorLight = 0xFFF4F5F6;

constexpr uint32_t kDefaultWaveColorDark = 0xFFE6EDF2;
constexpr uint32_t kDefaultBgColorDark = 0xFF0F1113;

} // namespace waveform_config

// Note: Configuration is now stored via fb2k::configStore API
// See ConfigHelper.h for access functions
