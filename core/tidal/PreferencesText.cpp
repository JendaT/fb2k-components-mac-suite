//
//  PreferencesText.cpp
//

#include "tidal/PreferencesText.h"

#include <algorithm>

JL_COMPONENT_BEGIN(tidal)

std::size_t prefs::qualityIndex(Quality quality) {
    const auto found = std::ranges::find(kQualities, quality, &QualityChoice::quality);
    return found == kQualities.end() ? 0 : static_cast<std::size_t>(found - kQualities.begin());
}

JL_COMPONENT_END
