#pragma once
#include "biography/ArtistPage.h"
#include "common/Colour.h"
JL_COMPONENT_BEGIN(biography)
std::string emptyMessage(std::string_view artist);                 // nothing found. Without an artist nothing is playing or selected
std::string offlineMessage(std::string_view artist);
inline constexpr std::string_view kNoArtistTag = "This track has no artist tag.";
inline constexpr std::string_view kBusyMessage = "The services are busy. Trying again soon.";
std::string loadingMessage(std::string_view artist);
inline constexpr std::string_view kTryAgain = "Try Again";

std::string_view sourceName(BiographySource source);

inline constexpr int kNoAction = -1, kChooseArtist = -2;             // from 0 on: shows the similar artist of that number
struct TextRun {
    std::string text;
    std::optional<Font> font;                                      // none: the text system's own, which sets the height of the gap under the name
    Role colour = Role::Text;
    int action = kNoAction;                                        // what a click on it does
};
// The artist's name, how sure or old this is, and the best text, which has this size; the others keep their proportion to it.
inline constexpr double kNormalTextSize = 13;
std::vector<TextRun> articleText(const ArtistPage& page, const LocalCalendar& calendar, double textSize = kNormalTextSize);
double creditSize(double textSize);                                // under the text
double captionSize(double textSize);                               // on the thumbnails
JL_COMPONENT_END
