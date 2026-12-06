//
//  PlaybackControlsConfig.h
//  foo_jl_playback_controls_ext
//
//  Configuration storage using fb2k::configStore
//

#pragma once

#include "../fb2k_sdk.h"
#include <string>

namespace playback_controls_config {

// Configuration key prefix
static const char* const kPrefix = "foo_playback_controls.";

// Configuration keys
static const char* const kButtonOrder = "button_order";
static const char* const kTopRowFormat = "top_row_format";
static const char* const kBottomRowFormat = "bottom_row_format";
static const char* const kDisplayMode = "display_mode";
static const char* const kVolumeOrientation = "volume_orientation";
static const char* const kShowVolume = "show_volume";
static const char* const kShowTrackInfo = "show_track_info";
static const char* const kTrackInfoPosition = "track_info_position";
static const char* const kShowTime = "show_time";
static const char* const kExpandWhenTall = "expand_when_tall";
static const char* const kLaneTimeOnLeft = "lane_time_on_left";
static const char* const kLaneTitleOnRight = "lane_title_on_right";

// Default values
static const char* const kDefaultTopRowFormat = "%artist% - %title%";
static const char* const kDefaultBottomRowFormat = "%playback_time% / %length%";
static const char* const kDefaultButtonOrder = "[0,1,2,3,4,5]";

// Display modes
enum DisplayMode {
    DisplayModeFull = 0,
    DisplayModeCompact = 1
};

// Volume slider orientation
enum VolumeOrientation {
    VolumeOrientationHorizontal = 0,
    VolumeOrientationVertical = 1
};

// Where the track info sits relative to the buttons
enum TrackInfoPosition {
    TrackInfoPositionInline = 0,   // in the button row
    TrackInfoPositionTop = 1,      // own line above the buttons
    TrackInfoPositionBottom = 2,   // own line below the buttons
    TrackInfoPositionHidden = 3
};

// Button types (for ordering)
enum ButtonType {
    ButtonTypePrevious = 0,
    ButtonTypeStop = 1,
    ButtonTypePlayPause = 2,
    ButtonTypeNext = 3,
    ButtonTypeVolume = 4,
    ButtonTypeTrackInfo = 5,
    ButtonTypeCount = 6
};

// Helper functions

inline pfc::string8 getFullKey(const char* key) {
    pfc::string8 fullKey;
    fullKey << kPrefix << key;
    return fullKey;
}

inline pfc::string8 getInstanceKey(const char* instanceId, const char* key) {
    pfc::string8 fullKey;
    fullKey << kPrefix << instanceId << "." << key;
    return fullKey;
}

inline bool getConfigBool(const char* key, bool defaultVal, const char* instanceId = nullptr) {
    try {
        auto store = fb2k::configStore::get();
        if (!store.is_valid()) return defaultVal;
        pfc::string8 fullKey = instanceId ? getInstanceKey(instanceId, key) : getFullKey(key);
        return store->getConfigBool(fullKey.c_str(), defaultVal);
    } catch (...) {
        return defaultVal;
    }
}

inline void setConfigBool(const char* key, bool value, const char* instanceId = nullptr) {
    try {
        auto store = fb2k::configStore::get();
        if (!store.is_valid()) return;
        pfc::string8 fullKey = instanceId ? getInstanceKey(instanceId, key) : getFullKey(key);
        store->setConfigBool(fullKey.c_str(), value);
    } catch (...) {
        console::error("[PlaybackControls] Failed to save config bool");
    }
}

inline int64_t getConfigInt(const char* key, int64_t defaultVal, const char* instanceId = nullptr) {
    try {
        auto store = fb2k::configStore::get();
        if (!store.is_valid()) return defaultVal;
        pfc::string8 fullKey = instanceId ? getInstanceKey(instanceId, key) : getFullKey(key);
        return store->getConfigInt(fullKey.c_str(), defaultVal);
    } catch (...) {
        return defaultVal;
    }
}

inline void setConfigInt(const char* key, int64_t value, const char* instanceId = nullptr) {
    try {
        auto store = fb2k::configStore::get();
        if (!store.is_valid()) return;
        pfc::string8 fullKey = instanceId ? getInstanceKey(instanceId, key) : getFullKey(key);
        store->setConfigInt(fullKey.c_str(), value);
    } catch (...) {
        console::error("[PlaybackControls] Failed to save config int");
    }
}

inline std::string getConfigString(const char* key, const char* defaultVal, const char* instanceId = nullptr) {
    try {
        auto store = fb2k::configStore::get();
        if (!store.is_valid()) return defaultVal;
        pfc::string8 fullKey = instanceId ? getInstanceKey(instanceId, key) : getFullKey(key);
        fb2k::stringRef result = store->getConfigString(fullKey.c_str(), defaultVal);
        if (result.is_valid()) {
            return result->c_str();
        }
        return defaultVal;
    } catch (...) {
        return defaultVal;
    }
}

inline void setConfigString(const char* key, const std::string& value, const char* instanceId = nullptr) {
    try {
        auto store = fb2k::configStore::get();
        if (!store.is_valid()) return;
        pfc::string8 fullKey = instanceId ? getInstanceKey(instanceId, key) : getFullKey(key);
        store->setConfigString(fullKey.c_str(), value.c_str());
    } catch (...) {
        console::error("[PlaybackControls] Failed to save config string");
    }
}

// Convenience accessors

inline std::string getButtonOrder(const char* instanceId = nullptr) {
    return getConfigString(kButtonOrder, kDefaultButtonOrder, instanceId);
}

inline void setButtonOrder(const std::string& order, const char* instanceId = nullptr) {
    setConfigString(kButtonOrder, order, instanceId);
}

inline std::string getTopRowFormat(const char* instanceId = nullptr) {
    return getConfigString(kTopRowFormat, kDefaultTopRowFormat, instanceId);
}

inline void setTopRowFormat(const std::string& format, const char* instanceId = nullptr) {
    setConfigString(kTopRowFormat, format, instanceId);
}

inline std::string getBottomRowFormat(const char* instanceId = nullptr) {
    return getConfigString(kBottomRowFormat, kDefaultBottomRowFormat, instanceId);
}

inline void setBottomRowFormat(const std::string& format, const char* instanceId = nullptr) {
    setConfigString(kBottomRowFormat, format, instanceId);
}

inline DisplayMode getDisplayMode(const char* instanceId = nullptr) {
    return static_cast<DisplayMode>(getConfigInt(kDisplayMode, DisplayModeFull, instanceId));
}

inline void setDisplayMode(DisplayMode mode, const char* instanceId = nullptr) {
    setConfigInt(kDisplayMode, static_cast<int64_t>(mode), instanceId);
}

inline VolumeOrientation getVolumeOrientation(const char* instanceId = nullptr) {
    return static_cast<VolumeOrientation>(getConfigInt(kVolumeOrientation, VolumeOrientationHorizontal, instanceId));
}

inline void setVolumeOrientation(VolumeOrientation orientation, const char* instanceId = nullptr) {
    setConfigInt(kVolumeOrientation, static_cast<int64_t>(orientation), instanceId);
}

inline bool isVolumeVisible(const char* instanceId = nullptr) {
    return getConfigBool(kShowVolume, true, instanceId);
}

inline void setVolumeVisible(bool visible, const char* instanceId = nullptr) {
    setConfigBool(kShowVolume, visible, instanceId);
}

inline bool isTrackInfoVisible(const char* instanceId = nullptr) {
    return getConfigBool(kShowTrackInfo, true, instanceId);
}

inline void setTrackInfoVisible(bool visible, const char* instanceId = nullptr) {
    setConfigBool(kShowTrackInfo, visible, instanceId);
}

inline TrackInfoPosition getTrackInfoPosition(const char* instanceId = nullptr) {
    int64_t v = getConfigInt(kTrackInfoPosition, TrackInfoPositionInline, instanceId);
    if (v < TrackInfoPositionInline || v > TrackInfoPositionHidden) return TrackInfoPositionInline;
    return static_cast<TrackInfoPosition>(v);
}

inline void setTrackInfoPosition(TrackInfoPosition position, const char* instanceId = nullptr) {
    setConfigInt(kTrackInfoPosition, static_cast<int64_t>(position), instanceId);
}

inline bool isTimeVisible(const char* instanceId = nullptr) {
    return getConfigBool(kShowTime, true, instanceId);
}

inline void setTimeVisible(bool visible, const char* instanceId = nullptr) {
    setConfigBool(kShowTime, visible, instanceId);
}

// Three lanes (title / buttons + time / volume) when the panel is tall enough
inline bool isExpandWhenTall(const char* instanceId = nullptr) {
    return getConfigBool(kExpandWhenTall, true, instanceId);
}

inline void setExpandWhenTall(bool expand, const char* instanceId = nullptr) {
    setConfigBool(kExpandWhenTall, expand, instanceId);
}

// Three lanes: time at the left end of the button lane (default: right end)
inline bool isLaneTimeOnLeft(const char* instanceId = nullptr) {
    return getConfigBool(kLaneTimeOnLeft, false, instanceId);
}

inline void setLaneTimeOnLeft(bool left, const char* instanceId = nullptr) {
    setConfigBool(kLaneTimeOnLeft, left, instanceId);
}

// Three lanes: artist/title aligned right (default: left)
inline bool isLaneTitleOnRight(const char* instanceId = nullptr) {
    return getConfigBool(kLaneTitleOnRight, false, instanceId);
}

inline void setLaneTitleOnRight(bool right, const char* instanceId = nullptr) {
    setConfigBool(kLaneTitleOnRight, right, instanceId);
}

// Fill of the volume slider's played part
static const char* const kVolumeColorMode = "volume_color_mode";
// Custom fill as 0xAARRGGBB, Display P3 (shared/ThemeColor.h), like the visualisers' colours
static const char* const kVolumeColor = "volume_color";

enum VolumeColorMode {
    VolumeColorAccent = 0,  // system accent colour (the default, as before)
    VolumeColorGrey = 1,
    VolumeColorCustom = 2
};

// Amber, the visualisers' default dark-theme colour
constexpr uint32_t kDefaultVolumeColor = 0xFFFFB000;

inline VolumeColorMode getVolumeColorMode(const char* instanceId = nullptr) {
    int64_t v = getConfigInt(kVolumeColorMode, VolumeColorAccent, instanceId);
    if (v < VolumeColorAccent || v > VolumeColorCustom) return VolumeColorAccent;
    return static_cast<VolumeColorMode>(v);
}

inline void setVolumeColorMode(VolumeColorMode mode, const char* instanceId = nullptr) {
    setConfigInt(kVolumeColorMode, static_cast<int64_t>(mode), instanceId);
}

inline uint32_t getVolumeColor(const char* instanceId = nullptr) {
    return static_cast<uint32_t>(getConfigInt(kVolumeColor, kDefaultVolumeColor, instanceId));
}

inline void setVolumeColor(uint32_t argb, const char* instanceId = nullptr) {
    setConfigInt(kVolumeColor, static_cast<int64_t>(argb | 0xFF000000u), instanceId);
}

} // namespace playback_controls_config
