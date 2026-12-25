#include "scrobble/ChartItem.h"

#include "scrobble/ReplyValues.h"

JL_COMPONENT_BEGIN(scrobble)

// Last.fm deprecated artist images in May 2019 and returns this placeholder
// for all artist/track image requests. We detect and ignore it.
static constexpr std::string_view kPlaceholderHash = "2a96cbd8b46e442fc41c2b86b821562f";

std::optional<ChartItem> chartItemFrom(const Json& entry) {
    ChartItem item;
    item.name = textIn(entry, "name").value_or("");
    if (item.name.empty()) return std::nullopt;

    item.artist = textOrMember(entry.find("artist"), "name").value_or("");
    item.playcount = countOf(entry.find("playcount"));
    if (const Json* attr = entry.find("@attr")) item.rank = countOf(attr->find("rank"));
    item.imageUrl = bestImageUrl(entry.find("image"));
    item.pageUrl = textIn(entry, "url").value_or("");
    item.musicBrainzId = notEmpty(textIn(entry, "mbid"));
    item.albumName = notEmpty(textOrMember(entry.find("album"), "#text"));
    return item;
}

std::string bestImageUrl(const Json* images) {
    const Json::Array* list = images ? images->asArray() : nullptr;
    if (!list) return {};

    for (const std::string_view size : {"extralarge", "large", "medium", "small"}) {
        for (const Json& image : *list) {
            if (textIn(image, "size") != size) continue;
            const std::string url = textIn(image, "#text").value_or("");
            if (url.empty()) continue;
            return url.find(kPlaceholderHash) == std::string::npos ? url : std::string();
        }
    }
    return {};
}

JL_COMPONENT_END
