#include "tidal/DashCachePolicy.h"
#include "common/Text.h"

JL_COMPONENT_BEGIN(tidal)

std::vector<std::string> dashSegmentUrls(std::string_view mediaTemplate, std::int64_t count) {
    if (count <= 0) return {};
    // The text between the placeholders.
    std::vector<std::string_view> pieces;
    std::size_t at = 0;
    while (const auto match = text::find(mediaTemplate, "$Number$", 0, at)) {
        pieces.push_back(mediaTemplate.substr(at, match->at - at));
        at = match->at + match->length;
    }
    if (pieces.empty()) return {};
    std::vector<std::string> urls;
    urls.reserve(static_cast<std::size_t>(count));
    for (std::int64_t i = 0; i < count; ++i) {
        const std::string number = std::to_string(i);
        std::string url;
        for (std::string_view piece : pieces) {
            url += piece;
            url += number;
        }
        url += mediaTemplate.substr(at);
        urls.push_back(std::move(url));
    }
    return urls;
}

std::vector<std::string> evictionKeys(const std::vector<CachedBlob>& oldestFirst, std::int64_t capBytes) {
    std::int64_t total = 0;
    for (const CachedBlob& blob : oldestFirst) total += blob.bytes;
    std::vector<std::string> evict;
    // Always keeps the newest (last) entry, so a single oversized blob is never dropped.
    for (std::size_t i = 0; total > capBytes && i + 1 < oldestFirst.size(); ++i) {
        evict.push_back(oldestFirst[i].key);
        total -= oldestFirst[i].bytes;
    }
    return evict;
}

JL_COMPONENT_END
