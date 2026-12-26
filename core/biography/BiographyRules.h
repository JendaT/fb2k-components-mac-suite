#pragma once
#include "common/DateTime.h"
JL_COMPONENT_BEGIN(biography)
// What the user may set. A source that is switched off is never asked, nor is what was kept of it shown.
struct Rules {
    enum class TextFirst : std::int32_t { Wikipedia = 0, LastFm = 1, AudioDb = 2 } textFirst = TextFirst::Wikipedia;
    bool textFromWikipedia = true, textFromLastFm = true, textFromAudioDb = true;   // Last.fm's tags and similar artists go with its text
    std::vector<std::string> languages = {"en"};                   // of texts, as Wikipedia names them, the best first. English is the last resort
    bool pictures = true;                                          // off: none at all
    bool picturesFromFanartTv = true, picturesFromAudioDb = true, picturesFromCommons = true, picturesFromDeezer = true;
    bool logos = false;                                            // and banners, after the photos
    bool tags = true, similar = true;
    std::chrono::hours keepFor{7 * 24};                            // then a source is asked again; what it said still shows meanwhile
    bool operator==(const Rules&) const = default;
};
JL_COMPONENT_END
