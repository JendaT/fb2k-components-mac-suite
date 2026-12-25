//
//  TidalModels.cpp
//

#include "tidal/Models.h"

#include "common/Text.h"

JL_COMPONENT_BEGIN(tidal)

std::string Track::displayTitle() const {
    if (!version || version->empty() || text::find(title, *version, text::FoldCase)) return title;
    return title + " (" + *version + ")";
}

JL_COMPONENT_END
