#include "biography/BiographyText.h"
JL_COMPONENT_BEGIN(biography)
std::string emptyMessage(std::string_view artist) {
    if (artist.empty()) return "No track playing";
    return "Nothing found for " + std::string(artist);
}

std::string offlineMessage(std::string_view artist) { return "You're offline. Nothing is saved for " + std::string(artist) + " yet."; }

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

static std::string notes(const ArtistPage& page, const LocalCalendar& calendar) {
    std::string out;
    const auto add = [&](const std::string& note) { out += (out.empty() ? "" : " \xC2\xB7 ") + note; };
    if (page.imagesNameOnly || (!page.texts.empty() && page.texts.front().nameOnly)) add("Matched by name only");
    if (!page.texts.empty() && page.texts.front().severalArtists) add("This text may mix several artists called " + page.who.name + ".");
    if (page.savedAt) add("Saved on " + calendar.displayDate(*page.savedAt));
    return out;
}

// One of several artists that only the name is known of.
static bool isGuessAmongSeveral(const ArtistIdentity& who) { return who.certainty == Certainty::Guess && who.namesakes.size() > 1; }

static std::string noTextMessage(const ArtistPage& page) {
    if (!page.textFailed) return "No biography available.";
    if (page.trouble == ArtistPage::Trouble::Offline) return "You're offline. No biography is saved for " + page.who.name + " yet.";
    return std::string(kBusyMessage);
}

std::vector<TextRun> articleText(const ArtistPage& page, const LocalCalendar& calendar) {
    const Font body{.size = 13};
    std::vector<TextRun> runs;
    const auto gap = [&] { if (!runs.empty()) runs.push_back({"\n\n", std::nullopt, Role::Text}); };
    if (!page.who.name.empty()) runs.push_back({page.who.name, Font{.size = 16, .weight = 700}, Role::Text});
    if (isGuessAmongSeveral(page.who)) {
        runs.push_back({"\nSeveral artists are called " + page.who.name + ". This may be the wrong one.", Font{.size = 11}, Role::TertiaryText});
        if (page.canCorrect) {
            runs.push_back({" ", Font{.size = 11}, Role::TertiaryText});
            runs.push_back({"Choose...", Font{.size = 11}, Role::TertiaryText, kChooseArtist});
        }
    }
    if (const std::string text = notes(page, calendar); !text.empty()) {
        if (!runs.empty()) runs.push_back({"\n", std::nullopt, Role::Text});
        runs.push_back({text, Font{.size = 11}, Role::TertiaryText});
    }
    if (!page.texts.empty()) { gap(); runs.push_back({page.texts.front().text, body, Role::SecondaryText}); }
    else if (!page.textPending) { gap(); runs.push_back({noTextMessage(page), body, Role::TertiaryText}); }
    if (!page.similar.empty()) {
        const Font font{.size = 12};
        gap();
        runs.push_back({"Similar artists: ", font, Role::TertiaryText});
        for (std::size_t i = 0; i < page.similar.size(); ++i) {
            if (i > 0) runs.push_back({", ", font, Role::TertiaryText});
            runs.push_back({page.similar[i].name, font, Role::SecondaryText, static_cast<int>(i)});
        }
    }
    return runs;
}
JL_COMPONENT_END
