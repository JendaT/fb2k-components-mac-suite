//
//  DesignChoice.h
//  foo_wave_seekbar_mac
//
//  What draws the seekbar, as stored: a category, the design last used in
//  each, every design's own params, and the quality. The preferences page
//  writes it, the platform's DesignPanel reads it. The designs themselves are
//  in DesignProgram.h.
//

#pragma once

#include "common/Settings.h"

#include <span>
#include <string>
#include <vector>

JL_COMPONENT_BEGIN(wave_seekbar)

struct DesignParamInfo {
    std::string name, label;
    float low = 0, high = 1, fallback = 0;
};
struct DesignInfo {
    std::string slug;
    int number = 0;
    std::string title, tagline;
    std::string category;                       // one of designCategories()
    std::vector<DesignParamInfo> params;
    // Whether its shader reads the colours set for the seekbar, and the audio being played
    bool readsWaveColour = false, readsBackground = false, readsLiveData = false;
    bool nativeResolution = false;              // laid out in device pixels: never drawn at a lower resolution
};

namespace settings {
inline constexpr const char *kKeyRenderCategory = "foo_wave_seekbar.render_category";
inline constexpr const char *kKeyRenderQuality = "foo_wave_seekbar.render_quality";     // 1 is Normal, all else High
inline constexpr const char *kKeyRenderParams = "foo_wave_seekbar.render_param.";       // the prefix of all paramKeys
}
// Its value is a design's number
std::string designKey(const std::string &category);
// Its value is in millionths
std::string paramKey(const DesignInfo &design, const DesignParamInfo &param);
inline constexpr double kParamUnit = 1e6;

// Stored by index: append only. The first is Classic, the seekbar's own drawing.
const std::vector<std::string> &designCategories();

// Classic when none of them is stored
int storedCategory(SettingsStore &store);
// The design of the stored category, its first of `all` when none is stored;
// null for Classic
const DesignInfo *storedDesign(SettingsStore &store, std::span<const DesignInfo> all);
// As stored, whatever its range
float storedParam(SettingsStore &store, const std::string &key, float fallback);
// All of the design's, in its order, within their ranges
std::vector<float> storedParams(SettingsStore &store, const DesignInfo &design);
// Normal quality, for all designs together
bool storedReducedQuality(SettingsStore &store);

// The same for the preferences page
struct DesignChoice {
    std::vector<std::string> categories;        // by their stored number
    int category = 0;                           // the chosen one
    std::vector<DesignInfo> designs;            // of that category
    std::size_t design = 0;                     // the chosen one of these
    bool classic() const { return category == 0; }
    const DesignInfo *chosen() const { return category > 0 && design < designs.size() ? &designs[design] : nullptr; }
};
DesignChoice storedChoice(SettingsStore &store, std::span<const DesignInfo> all);

JL_COMPONENT_END
