//
//  DesignChoice.cpp
//  foo_wave_seekbar_mac
//

#include "wave_seekbar/DesignChoice.h"

#include <algorithm>
#include <iterator>
#include <limits>

JL_COMPONENT_BEGIN(wave_seekbar)

std::string designKey(const std::string &category) { return "foo_wave_seekbar.render_design_" + category; }

std::string paramKey(const DesignInfo &design, const DesignParamInfo &param) {
    return settings::kKeyRenderParams + design.slug + "." + param.name;
}

const std::vector<std::string> &designCategories() {
    static const std::vector<std::string> names = { "Classic", "Light", "Signal", "Matter", "Structure", "Arcade", "Craft", "Cosmos" };
    return names;
}

int storedCategory(SettingsStore &store) {
    const std::int64_t stored = store.getInt(settings::kKeyRenderCategory, 0);
    return stored > 0 && stored < static_cast<std::int64_t>(designCategories().size()) ? static_cast<int>(stored) : 0;
}

DesignChoice storedChoice(SettingsStore &store, std::span<const DesignInfo> all) {
    DesignChoice choice;
    choice.categories = designCategories();
    choice.category = storedCategory(store);
    if (choice.classic()) return choice;
    const std::string &category = choice.categories[static_cast<std::size_t>(choice.category)];
    std::ranges::copy_if(all, std::back_inserter(choice.designs), [&](const DesignInfo &d) { return d.category == category; });
    const std::int64_t number = store.getInt(designKey(category), 0);
    const auto stored = std::ranges::find_if(choice.designs, [&](const DesignInfo &d) { return d.number == number; });
    if (stored != choice.designs.end()) choice.design = static_cast<std::size_t>(stored - choice.designs.begin());
    return choice;
}

const DesignInfo *storedDesign(SettingsStore &store, std::span<const DesignInfo> all) {
    const DesignChoice choice = storedChoice(store, all);
    const DesignInfo *chosen = choice.chosen();
    if (!chosen) return nullptr;
    const auto found = std::ranges::find(all, chosen->slug, &DesignInfo::slug);
    return found != all.end() ? &*found : nullptr;
}

float storedParam(SettingsStore &store, const std::string &key, float fallback) {
    constexpr std::int64_t kNone = std::numeric_limits<std::int64_t>::min();
    const std::int64_t stored = store.getInt(key, kNone);
    return stored == kNone ? fallback : static_cast<float>(static_cast<double>(stored) / kParamUnit);
}

std::vector<float> storedParams(SettingsStore &store, const DesignInfo &design) {
    std::vector<float> values;
    for (const DesignParamInfo &p : design.params) {
        values.push_back(std::clamp(storedParam(store, paramKey(design, p), p.fallback), p.low, p.high));
    }
    return values;
}

bool storedReducedQuality(SettingsStore &store) { return store.getInt(settings::kKeyRenderQuality, 0) == 1; }

JL_COMPONENT_END
