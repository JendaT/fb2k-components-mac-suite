//
//  ConfigHelper.h
//  foo_wave_seekbar_mac
//
//  Helper for accessing fb2k::configStore API for persistent configuration
//

#pragma once

#include "../fb2k_sdk.h"

namespace waveform_config {

// Config key prefix for our component
static const char* const kConfigPrefix = "foo_wave_seekbar.";

// Helper functions for reading/writing config using fb2k::configStore
inline int64_t getConfigInt(const char* key, int64_t defaultVal) {
    try {
        auto store = fb2k::configStore::get();
        pfc::string8 fullKey;
        fullKey << kConfigPrefix << key;
        int64_t val = store->getConfigInt(fullKey.c_str(), defaultVal);
        return val;
    } catch (std::exception& e) {
        FB2K_console_formatter() << "[WaveSeek] getConfigInt exception: " << e.what();
        return defaultVal;
    } catch (...) {
        FB2K_console_formatter() << "[WaveSeek] getConfigInt unknown exception";
        return defaultVal;
    }
}

inline void setConfigInt(const char* key, int64_t value) {
    try {
        auto store = fb2k::configStore::get();
        pfc::string8 fullKey;
        fullKey << kConfigPrefix << key;
        store->setConfigInt(fullKey.c_str(), value);
    } catch (std::exception& e) {
        FB2K_console_formatter() << "[WaveSeek] setConfigInt exception: " << e.what();
    } catch (...) {
        FB2K_console_formatter() << "[WaveSeek] setConfigInt unknown exception";
    }
}

inline bool getConfigBool(const char* key, bool defaultVal) {
    return getConfigInt(key, defaultVal ? 1 : 0) != 0;
}

inline void setConfigBool(const char* key, bool value) {
    setConfigInt(key, value ? 1 : 0);
}

// Config keys
static const char* const kKeyWaveformStyle = "waveform_style";     // Style enum
static const char* const kKeyGradientBands = "gradient_bands";     // Classic Solid, one of GradientBandTable.h kGradientBandValues
static const char* const kKeyBodyTint = "body_tint";               // BodyTint enum (Layered)
static const char* const kKeyDisplayMode = "display_mode";          // ChannelMode enum
static const char* const kKeyHoverReadout = "hover_readout";        // readout and dashed line on hover
static const char* const kKeyReadoutPosition = "readout_position";  // ReadoutPosition enum
static const char* const kKeySummaryMode = "loudness_summary";      // SummaryMode enum
static const char* const kKeyClipMarkers = "clip_markers";          // ticks on the top edge
static const char* const kKeyClipMarkerOpacity = "clip_marker_opacity";  // 20-100 percent
static const char* const kKeyTextSize = "overlay_text_size";        // pt, one of kTextSizes
static const char* const kKeyTimeRuler = "time_ruler";              // strip under the waveform
static const char* const kKeyLevelScale = "level_scale";            // dB gutter on the right
static const char* const kKeyShadePlayedPortion = "shade_played";   // dim the played part
static const char* const kKeyPlayedDimming = "played_dimming";      // 0-100 percent
static const char* const kKeyCursorEffect = "cursor_effect";        // CursorEffect enum
static const char* const kKeyBpmSync = "bpm_sync";                  // animated effects follow the BPM tag
static const char* const kKeyCursorTime = "cursor_time";            // elapsed time chip on the cursor
static const char* const kKeyGlassBackground = "glass_background";  // Translucent blur background
static const char* const kKeyColorMode = "color_mode";              // ColorMode: which colour pair is drawn
static const char* const kKeyZoomEnabled = "zoom_enabled";          // pinch and scroll zoom
static const char* const kKeyZoomDetail = "zoom_detail";            // fine detail for deep zoom
static const char* const kKeyPhraseMarkers = "phrase_markers";      // beat grid phrase markers (BPM Analyzer)
static const char* const kKeyPhraseLength = "phrase_length";        // 16 or 32 beats
static const char* const kKeyPhraseBreakColours = "phrase_break_colours";  // off: every marker in the guide colour
static const char* const kKeyPhraseFollowGrid = "phrase_follow_grid";      // markers follow a new grid (tempo change, edit)
static const char* const kKeyControlsMode = "controls_mode";             // ControlsMode: the cog's choice at the bottom right
static const char* const kKeyZoomFollow = "zoom_follow";                 // ZoomFollow: the view follows the cursor when zoomed in
static const char* const kKeyMixerOutputBufferMs = "mixer_output_buffer_ms";   // foobar2000's output buffer while the mixer is on; 0 leaves it
static const char* const kKeyMixerSavedBufferMs = "mixer_saved_output_buffer_ms"; // the user's own, put back when the mixer goes off
static const char* const kKeyBeatSize = "beat_size";                     // loop and jump length in beats: 1 to 32
static const char* const kKeySnapToBeat = "snap_to_beat";               // mixer: clicks and the hover line on the nearest beat
static const char* const kKeyGridMode = "grid_mode";                // 0 master grid (1 follow regions: later)
static const char* const kKeyCacheSizeMB = "cache_size_mb";
static const char* const kKeyCacheRetentionDays = "cache_retention_days";
static const char* const kKeyWaveColorLight = "wave_color_light";
static const char* const kKeyBgColorLight = "bg_color_light";
static const char* const kKeyWaveColorDark = "wave_color_dark";
static const char* const kKeyBgColorDark = "bg_color_dark";
static const char* const kKeyLockWidth = "lock_width";
static const char* const kKeyLockedWidth = "locked_width";
static const char* const kKeyLockHeight = "lock_height";
static const char* const kKeyLockedHeight = "locked_height";
static const char* const kKeyLockRelative = "lock_relative";            // locked sizes kept as a share of the screen
static const char* const kKeyLockedWidthShare = "locked_width_share";   // millionths of the screen's width
static const char* const kKeyLockedHeightShare = "locked_height_share"; // millionths of the screen's height

} // namespace waveform_config
