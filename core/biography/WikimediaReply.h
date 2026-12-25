#pragma once
#include "biography/ArtistPage.h"
#include "common/Json.h"
#include <map>
JL_COMPONENT_BEGIN(biography)
struct WikidataEntry {
    std::string id;                                                // "Q642930"
    std::map<std::string, std::string> articles = {};              // of Wikipedia: the title by the language, as it is in the address ("de", "zh-yue")
    std::string image = {}, category = {};                         // at Wikimedia Commons, without "File:" and "Category:"
    bool operator==(const WikidataEntry&) const = default;
};
std::optional<WikidataEntry> wikidataEntry(const Json& reply, const std::string& id);   // nothing: there is no such entry
Credit wikipediaCredit(std::string pageUrl);                       // of an introduction
std::string articleUrl(const std::string& language, const std::string& title);

// The introduction of the article that is about this entry of Wikidata. Nothing for any other subject, which a redirect may lead to,
// for a list of meanings and without a text.
std::optional<ArtistText> introduction(const Json& reply, const std::string& language, const std::string& wikidataId);

struct CommonsFile {
    std::string title;                                             // "File:Murcof.jpg"
    ArtistImage image;                                             // 500 and 1920 pixels wide, or the original if that is smaller
    bool isJpeg = false, isPng = false;
};
// Those that may be shown: with a licence, and neither a logo nor a cover as far as their categories say.
std::vector<CommonsFile> commonsFiles(const Json& reply);
// At most eight: the entry's own image, then a category's photos, evenly out of all of them. An image of its own that is small comes last.
std::vector<ArtistImage> chosenPhotos(const std::vector<CommonsFile>& files, const std::string& image);

std::string plainLine(std::string_view html);                      // without markup, with all numeric entities decoded, on one line
JL_COMPONENT_END
