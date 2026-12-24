#include "tidal/TidalConstants.h"

JL_COMPONENT_BEGIN(tidal)

std::string_view qualityName(Quality quality) {
    switch (quality) {
        case Quality::Low: return "LOW";
        case Quality::High: return "HIGH";
        case Quality::Lossless: return "LOSSLESS";
        case Quality::HiRes: return "HI_RES";
        case Quality::HiResLossless: return "HI_RES_LOSSLESS";
    }
    return {};
}

std::optional<Quality> qualityFromName(std::string_view name) {
    for (Quality q : {Quality::Low, Quality::High, Quality::Lossless, Quality::HiRes, Quality::HiResLossless}) {
        if (name == qualityName(q)) return q;
    }
    return std::nullopt;
}

JL_COMPONENT_END
