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

std::string_view sourceName(BiographySource source) {
    switch (source) {
        case BiographySource::LastFm: return "Last.fm";
        case BiographySource::Wikipedia: return "Wikipedia";
        case BiographySource::AudioDb: return "TheAudioDB";
        case BiographySource::FanartTv: return "Fanart.tv";
        case BiographySource::Deezer: return "Deezer";
        case BiographySource::Cache: return "Cache";
        case BiographySource::WikimediaCommons: return "Wikimedia Commons";
        case BiographySource::MusicBrainz: return "MusicBrainz";
        case BiographySource::Unknown: break;
    }
    return "Unknown";
}

std::string sourceLine(BiographySource source) {
    if (source == BiographySource::Unknown) return {};
    return "Source: " + std::string(sourceName(source));
}

std::vector<TextRun> articleText(const Biography& b) {
    const Font body{.size = 13};
    std::vector<TextRun> runs;
    if (!b.artistName.empty()) {
        runs.push_back({b.artistName, Font{.size = 16, .weight = 700}, Role::Text});
        runs.push_back({"\n\n", std::nullopt, Role::Text});
    }
    // An empty biography hides the summary.
    const std::string text = b.biography ? *b.biography : b.summary.value_or("");
    if (text.empty()) runs.push_back({"No biography available.", body, Role::TertiaryText});
    else runs.push_back({text, body, Role::SecondaryText});
    return runs;
}
JL_COMPONENT_END
