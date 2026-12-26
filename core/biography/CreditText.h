#pragma once
#include "biography/ArtistPage.h"
#include "common/Input.h"
JL_COMPONENT_BEGIN(biography)
// Whose a text or a picture is, as it stands beside it. What a source leaves out stays without a link; other links than those of
// the web are dropped.
struct LinkRun {
    std::string text, url = {};                                    // empty url: plain
    bool opensTexts = false;                                       // a click opens textMenu()
    bool operator==(const LinkRun&) const = default;
};
std::string webUrl(const std::string& s);                          // as NSURL has it; empty if it isn't one of the web
std::string plain(const std::vector<LinkRun>& runs);

std::vector<LinkRun> textCredit(const ArtistText& text);           // Text: Wikipedia · CC BY-SA 4.0 · introduction
// Of the text that is shown, the first one, and of Last.fm's tags and similar artists. If there are other texts, the source's name opens the menu.
std::vector<LinkRun> pageCredit(const ArtistPage& page);

inline constexpr int kOpenSourcePage = -1;                         // the other ids are the numbers of the sources
std::vector<MenuItem> textMenu(const ArtistPage& page);            // the texts there are, always in the same order, and the page of the one that is shown

std::string tileCredit(const ArtistImage& image);                  // Itokyl · CC BY-SA 4.0, else Fanart.tv
std::vector<LinkRun> imageCredit(const ArtistImage& image);        // Photo: Itokyl · CC BY-SA 4.0 · Wikimedia Commons
std::string spokenCredit(const ArtistImage& image, std::size_t index, std::size_t count);   // index from 0
JL_COMPONENT_END
