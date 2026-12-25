//
//  DesignList.mm
//  foo_wave_seekbar_mac
//

#include "DesignList.h"
#include "GpuEngine.h"
#include "GpuRendererSources.h"

#include <algorithm>
#include <cstring>
#include <initializer_list>

JL_COMPONENT_BEGIN(wave_seekbar)

namespace {

using namespace waveseek::gpu;

const char *shaderOf(const std::string &slug) {
    for (size_t i = 0; i < kRendererSourceCount; ++i) {
        if (slug == kRendererSources[i].slug) return kRendererSources[i].shader;
    }
    return "";
}

}  // namespace

const std::vector<DesignInfo> &designInfos() {
    static const std::vector<DesignInfo> all = [] {
        std::vector<DesignInfo> infos;
        for (const Design &d : designs()) {
            const char *shader = shaderOf(d.slug);
            const auto has = [shader](std::initializer_list<const char *> words) {
                return std::ranges::any_of(words, [shader](const char *w) { return std::strstr(shader, w) != nullptr; });
            };
            DesignInfo info{ .slug = d.slug, .number = d.number, .title = d.title, .tagline = d.tagline, .category = d.category,
                             .readsWaveColour = has({ "accent(u)", "u.acR", "u.acG", "u.acB" }),
                             .readsBackground = has({ "bgCol(u)", "u.bgR", "u.bgG", "u.bgB" }),
                             .readsLiveData = has({ "buffer(1)", "buffer(2)" }) };
            for (const DesignParam &p : d.params) info.params.push_back({ p.name, p.label, p.minValue, p.maxValue, p.defaultValue });
            infos.push_back(std::move(info));
        }
        return infos;
    }();
    return all;
}

const DesignInfo *designInfo(const std::string &slug) {
    const auto found = std::ranges::find(designInfos(), slug, &DesignInfo::slug);
    return found != designInfos().end() ? &*found : nullptr;
}

JL_COMPONENT_END
