//
//  SeekbarSettings.h
//  foo_wave_seekbar_mac
//
//  What the user can set: the stored keys, the choices with their numbers,
//  the defaults and ranges, and how a stored value is read.
//

#pragma once

#include "common/Settings.h"
#include <cstdint>

JL_COMPONENT_BEGIN(wave_seekbar)

// Sizes offered in the size menu: the length of a loop and of the jumps
// beside the menu
constexpr int kBeatSizeChoices[] = { 1, 2, 4, 8, 16, 32 };
constexpr int kDefaultBeatSize = 4;

namespace settings {

// The keys as they are stored
inline constexpr const char* kKeyWaveformStyle = "foo_wave_seekbar.waveform_style";     // Style enum
inline constexpr const char* kKeyGradientBands = "foo_wave_seekbar.gradient_bands";     // Classic Solid, one of GradientBandTable.h kGradientBandValues
inline constexpr const char* kKeyBodyTint = "foo_wave_seekbar.body_tint";               // BodyTint enum (Layered)
inline constexpr const char* kKeyDisplayMode = "foo_wave_seekbar.display_mode";          // ChannelMode enum
inline constexpr const char* kKeyHoverReadout = "foo_wave_seekbar.hover_readout";        // readout and dashed line on hover
inline constexpr const char* kKeyReadoutPosition = "foo_wave_seekbar.readout_position";  // ReadoutPosition enum
inline constexpr const char* kKeySummaryMode = "foo_wave_seekbar.loudness_summary";      // SummaryMode enum
inline constexpr const char* kKeyClipMarkers = "foo_wave_seekbar.clip_markers";          // ticks on the top edge
inline constexpr const char* kKeyClipMarkerOpacity = "foo_wave_seekbar.clip_marker_opacity";  // 20-100 percent
inline constexpr const char* kKeyTextSize = "foo_wave_seekbar.overlay_text_size";        // pt, one of kTextSizes
inline constexpr const char* kKeyTimeRuler = "foo_wave_seekbar.time_ruler";              // strip under the waveform
inline constexpr const char* kKeyLevelScale = "foo_wave_seekbar.level_scale";            // dB gutter on the right
inline constexpr const char* kKeyShadePlayedPortion = "foo_wave_seekbar.shade_played";   // dim the played part
inline constexpr const char* kKeyPlayedDimming = "foo_wave_seekbar.played_dimming";      // 0-100 percent
inline constexpr const char* kKeyCursorEffect = "foo_wave_seekbar.cursor_effect";        // CursorEffect enum
inline constexpr const char* kKeyBpmSync = "foo_wave_seekbar.bpm_sync";                  // animated effects follow the BPM tag
inline constexpr const char* kKeyCursorTime = "foo_wave_seekbar.cursor_time";            // elapsed time chip on the cursor
inline constexpr const char* kKeyGlassBackground = "foo_wave_seekbar.glass_background";  // Translucent blur background
inline constexpr const char* kKeyColorMode = "foo_wave_seekbar.color_mode";              // ColorMode: which colour pair is drawn
inline constexpr const char* kKeyZoomEnabled = "foo_wave_seekbar.zoom_enabled";          // pinch and scroll zoom
inline constexpr const char* kKeyZoomDetail = "foo_wave_seekbar.zoom_detail";            // fine detail for deep zoom
inline constexpr const char* kKeyPhraseMarkers = "foo_wave_seekbar.phrase_markers";      // beat grid phrase markers (BPM Analyzer)
inline constexpr const char* kKeyPhraseLength = "foo_wave_seekbar.phrase_length";        // 16 or 32 beats
inline constexpr const char* kKeyPhraseBreakColours = "foo_wave_seekbar.phrase_break_colours";  // off: every marker in the guide colour
inline constexpr const char* kKeyPhraseFollowGrid = "foo_wave_seekbar.phrase_follow_grid";      // markers follow a new grid (tempo change, edit)
inline constexpr const char* kKeyControlsMode = "foo_wave_seekbar.controls_mode";             // ControlsMode: the cog's choice at the bottom right
inline constexpr const char* kKeyZoomFollow = "foo_wave_seekbar.zoom_follow";                 // ZoomFollow: the view follows the cursor when zoomed in
inline constexpr const char* kKeyMixerOutputBufferMs = "foo_wave_seekbar.mixer_output_buffer_ms";   // foobar2000's output buffer while the mixer is on; 0 leaves it
inline constexpr const char* kKeyMixerSavedBufferMs = "foo_wave_seekbar.mixer_saved_output_buffer_ms"; // the user's own, put back when the mixer goes off
inline constexpr const char* kKeyBeatSize = "foo_wave_seekbar.beat_size";                     // loop and jump length in beats: 1 to 32
inline constexpr const char* kKeySnapToBeat = "foo_wave_seekbar.snap_to_beat";               // mixer: clicks and the hover line on the nearest beat
inline constexpr const char* kKeyGridMode = "foo_wave_seekbar.grid_mode";                // 0 master grid (1 follow regions: later)
inline constexpr const char* kKeyCacheSizeMB = "foo_wave_seekbar.cache_size_mb";
inline constexpr const char* kKeyCacheRetentionDays = "foo_wave_seekbar.cache_retention_days";
inline constexpr const char* kKeyWaveColorLight = "foo_wave_seekbar.wave_color_light";
inline constexpr const char* kKeyBgColorLight = "foo_wave_seekbar.bg_color_light";
inline constexpr const char* kKeyWaveColorDark = "foo_wave_seekbar.wave_color_dark";
inline constexpr const char* kKeyBgColorDark = "foo_wave_seekbar.bg_color_dark";
inline constexpr const char* kKeyLockWidth = "foo_wave_seekbar.lock_width";
inline constexpr const char* kKeyLockedWidth = "foo_wave_seekbar.locked_width";
inline constexpr const char* kKeyLockHeight = "foo_wave_seekbar.lock_height";
inline constexpr const char* kKeyLockedHeight = "foo_wave_seekbar.locked_height";
inline constexpr const char* kKeyLockRelative = "foo_wave_seekbar.lock_relative";            // locked sizes kept as a share of the screen
inline constexpr const char* kKeyLockedWidthShare = "foo_wave_seekbar.locked_width_share";   // millionths of the screen's width
inline constexpr const char* kKeyLockedHeightShare = "foo_wave_seekbar.locked_height_share"; // millionths of the screen's height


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
inline constexpr float kBodyTintStrength[] = { 0.0f, 0.5f, 1.0f };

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

// Sizes of an unlocked element that was never locked, points
constexpr int kDefaultLockedWidth = 400;
constexpr int kDefaultLockedHeight = 80;

// What the seekbar draws and does, read once per change of the settings.
// A value outside its choices reads as the default, one outside its range
// as the nearest end.
struct SeekbarSettings {
    int style = kDefaultStyle;                  // Style
    bool mono = false, split = false;           // neither: stereo
    bool shadePlayed = kDefaultShadePlayedPortion;
    double playedDimming = 0.0;                 // 0..1
    int cursorEffect = kDefaultCursorEffect;    // CursorEffect, never a retired one
    bool bpmSync = kDefaultBpmSync;
    bool cursorTime = kDefaultCursorTime;
    int gradientBands = kDefaultGradientBands;
    float bodyTintStrength = 0.0f;
    bool hoverReadout = kDefaultHoverReadout;
    int readoutPosition = kDefaultReadoutPosition;
    int summaryMode = kDefaultSummaryMode;
    bool clipMarkers = kDefaultClipMarkers;
    double clipMarkerOpacity = 0.0;             // 0..1
    int textSize = kDefaultTextSize;            // points
    bool timeRuler = kDefaultTimeRuler;
    bool levelScale = kDefaultLevelScale;
    bool glassBackground = kDefaultGlassBackground;
    bool zoomEnabled = kDefaultZoomEnabled;
    bool phraseMarkers = kDefaultPhraseMarkers;
    int phraseLength = kDefaultPhraseLength;    // 16 or 32
    bool phraseBreakColours = kDefaultPhraseBreakColours;
    bool phraseFollowGrid = kDefaultPhraseFollowGrid;
    int controlsMode = kDefaultControlsMode;
    int zoomFollow = kDefaultZoomFollow;
    int beatSize = kDefaultBeatSize;
    bool snapToBeat = kDefaultSnapToBeat;

    static SeekbarSettings read(SettingsStore& store);
};

// The colours for one appearance, ARGB
struct ColourPair { uint32_t wave = 0, background = 0; };
ColourPair readColours(SettingsStore& store, bool dark);

// The fine detail is gathered and kept
bool zoomDetailEnabled(SettingsStore& store);
// The mixer's controls are on: its DSP is in the chain, the output buffer short
bool mixerOn(SettingsStore& store);
// The beat grid is wanted for phrase markers, beat jumps and loops, and for
// animated cursor effects synced to the beat
bool wantsBeatGrid(SettingsStore& store);

// A width or height the user locked, in points. It is stored as that and as
// a share of the screen, which it keeps on another display.
enum class Side { Width, Height };
constexpr int minimumLength(Side side) { return side == Side::Width ? kMinLockedWidth : kMinLockedHeight; }
bool isLocked(SettingsStore& store, Side side);
// `screenLength` 0: no screen. A lock stored before shares were kept gets its share of this one.
double lockedLength(SettingsStore& store, Side side, double screenLength);
void lockLength(SettingsStore& store, Side side, double length, double screenLength);
void unlockLength(SettingsStore& store, Side side);

} // namespace settings

JL_COMPONENT_END
