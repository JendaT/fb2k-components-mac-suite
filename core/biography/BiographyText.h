#pragma once
#include "biography/Biography.h"
#include "common/Colour.h"
JL_COMPONENT_BEGIN(biography)
// Without an artist nothing is playing or selected; with one, the artist has no biography.
std::string emptyMessage(std::string_view artist);
std::string loadingMessage(std::string_view artist);
inline constexpr std::string_view kNoBiographyTitle = "No biography available";   // of the error panel, unless it has another

std::string_view sourceName(BiographySource source);
std::string sourceLine(BiographySource source);                    // under the biography; empty if the source isn't known

struct TextRun {
    std::string text;
    std::optional<Font> font;                                      // none: the text system's own, which sets the height of the gap under the name
    Role colour = Role::Text;
};
std::vector<TextRun> articleText(const Biography& b);              // the artist's name and the biography
JL_COMPONENT_END
