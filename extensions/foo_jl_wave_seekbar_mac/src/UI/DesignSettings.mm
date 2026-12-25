//
//  DesignSettings.mm
//  foo_wave_seekbar_mac
//

#include "DesignSettings.h"
#include "GpuRendererSources.h"
#include "wave_seekbar/fb2k/SeekbarServices.h"
#include <algorithm>
#include <cmath>
#include <cstring>
#include <iterator>
#include <limits>

namespace waveseek::gpu {

const char* const kCategories[] = { "Classic", "Light", "Signal", "Matter", "Structure", "Arcade", "Craft", "Cosmos" };
const int kCategoryCount = static_cast<int>(std::size(kCategories));

namespace {

constexpr double kParamUnit = 1e6;   // params are stored in millionths
constexpr int64_t kNotStored = std::numeric_limits<int64_t>::min();

std::string stored(const std::string& key) { return "foo_wave_seekbar." + key; }
int64_t getConfigInt(const std::string& key, int64_t fallback) {
    return jl::wave_seekbar::settingsStore().getInt(stored(key), fallback);
}
void setConfigInt(const std::string& key, int64_t value) {
    jl::wave_seekbar::settingsStore().setInt(stored(key), value);
}

std::string designKey(int category) {
    return std::string("render_design_") + kCategories[category];
}

std::string paramKey(const Design& design, const DesignParam& param) {
    return "render_param." + design.slug + "." + param.name;
}

bool shaderHas(const Design& design, std::initializer_list<const char*> words) {
    for (size_t i = 0; i < kRendererSourceCount; ++i) {
        if (design.slug != kRendererSources[i].slug) continue;
        return std::any_of(words.begin(), words.end(),
                           [&](const char* w) { return std::strstr(kRendererSources[i].shader, w) != nullptr; });
    }
    return false;
}

}  // namespace

int storedCategory() {
    const int64_t c = getConfigInt("render_category", 0);
    return c > 0 && c < kCategoryCount ? static_cast<int>(c) : 0;
}

void storeCategory(int category) {
    setConfigInt("render_category", category);
}

std::vector<const Design*> designsIn(int category) {
    std::vector<const Design*> found;
    if (category <= 0 || category >= kCategoryCount) return found;
    for (const Design& d : designs()) {
        if (d.category == kCategories[category]) found.push_back(&d);
    }
    return found;
}

const Design* storedDesign(int category) {
    const std::vector<const Design*> all = designsIn(category);
    if (all.empty()) return nullptr;
    const int64_t number = getConfigInt(designKey(category), 0);
    for (const Design* d : all) {
        if (d->number == number) return d;
    }
    return all.front();
}

void storeDesign(int category, const Design& design) {
    if (category > 0 && category < kCategoryCount) setConfigInt(designKey(category), design.number);
}

std::vector<float> storedParams(const Design& design) {
    std::vector<float> values;
    for (const DesignParam& p : design.params) {
        const int64_t v = getConfigInt(paramKey(design, p), kNotStored);
        values.push_back(v == kNotStored ? p.defaultValue
                                         : std::clamp(static_cast<float>(v / kParamUnit), p.minValue, p.maxValue));
    }
    return values;
}

void storeParam(const Design& design, size_t index, float value) {
    if (index >= design.params.size() || !std::isfinite(value)) return;
    setConfigInt(paramKey(design, design.params[index]), std::llround(value * kParamUnit));
}

void resetParams(const Design& design) {
    for (size_t i = 0; i < design.params.size(); ++i) storeParam(design, i, design.params[i].defaultValue);
}

bool readsWaveColour(const Design& design) {
    return shaderHas(design, { "accent(u)", "u.acR", "u.acG", "u.acB" });
}

bool readsBackground(const Design& design) {
    return shaderHas(design, { "bgCol(u)", "u.bgR", "u.bgG", "u.bgB" });
}

bool readsLiveData(const Design& design) {
    return shaderHas(design, { "buffer(1)", "buffer(2)" });
}

bool storedReducedQuality() {
    return getConfigInt("render_quality", 0) == 1;
}

void storeReducedQuality(bool reduced) {
    setConfigInt("render_quality", reduced ? 1 : 0);
}

}  // namespace waveseek::gpu
