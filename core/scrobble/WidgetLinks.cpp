#include "scrobble/WidgetLinks.h"

#include "common/Text.h"
#include "common/Url.h"

JL_COMPONENT_BEGIN(scrobble)

bool isWebUrl(std::string_view address) {
    const std::optional<url::Parts> parts = url::splitLikeNSURL(address);
    if (!parts) return false;
    const std::string scheme = text::lowerAscii(parts->scheme);
    return scheme == "https" || scheme == "http";
}

std::string libraryUrl(std::string_view user, ChartPeriod period, ChartKind kind) {
    const char* const days = period == ChartPeriod::Weekly ? "LAST_7_DAYS" : period == ChartPeriod::Monthly ? "LAST_30_DAYS" : "ALL";
    const char* const list = kind == ChartKind::Artists ? "artists" : kind == ChartKind::Tracks ? "tracks" : "albums";
    return "https://www.last.fm/user/" + url::encode(user, url::Allowed::Path) + "/library/" + list + "?date_preset=" + days;
}

std::string pageOf(const ChartItem& item) {
    if (isWebUrl(item.pageUrl)) return item.pageUrl;
    if (item.artist.empty() || item.name.empty()) return {};
    // A "/" in a name stays, and leads to another page
    return "https://www.last.fm/music/" + url::encode(item.artist, url::Allowed::Path) + "/" + url::encode(item.name, url::Allowed::Path);
}

JL_COMPONENT_END
