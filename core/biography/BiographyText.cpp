#include "biography/BiographyText.h"
JL_COMPONENT_BEGIN(biography)
std::string emptyMessage(std::string_view artist) {
    if (artist.empty()) return "No track playing";
    return "No biography found for " + std::string(artist);
}

std::string loadingMessage(std::string_view artist) {
    if (artist.empty()) return "Loading biography...";
    return "Loading biography for " + std::string(artist) + "...";
}
JL_COMPONENT_END
