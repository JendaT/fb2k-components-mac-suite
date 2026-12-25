#include "biography/ImageReplies.h"
#include "biography/ApiConstants.h"
#include "biography/Names.h"
#include "biography/ReplyValues.h"
#include "common/Text.h"
JL_COMPONENT_BEGIN(biography)
std::vector<ArtistImage> audioDbImages(const Json& artist) {
    using enum ArtistImageType;
    constexpr std::pair<std::string_view, ArtistImageType> kinds[] = {
        {"strArtistFanart", Background}, {"strArtistFanart2", Background}, {"strArtistFanart3", Background}, {"strArtistFanart4", Background},
        {"strArtistThumb", Thumbnail}, {"strArtistLogo", Logo}, {"strArtistWideThumb", Thumbnail}, {"strArtistBanner", Banner},
        {"strArtistCutout", Thumbnail}, {"strArtistClearart", Logo}};
    std::vector<ArtistImage> images;
    for (const auto& [key, type] : kinds) {
        const std::string* address = textIn(artist, key);
        if (!address || address->empty()) continue;
        const auto url = url::cleanLikeNSURL(*address);
        if (!url) continue;
        ArtistImage image{.url = *url, .thumbnailUrl = {}, .type = type, .source = BiographySource::AudioDb, .originalSize = {}};
        if (type == Background) image.thumbnailUrl = url::cleanLikeNSURL(*address + "/preview");
        images.push_back(std::move(image));
    }
    return images;
}

std::vector<ArtistImage> fanartTvImages(const Json& reply) {
    using enum ArtistImageType;
    constexpr std::pair<std::string_view, ArtistImageType> kinds[] = {
        {"artistbackground", Background}, {"artistthumb", Thumbnail}, {"hdmusiclogo", Logo}, {"musiclogo", Logo}, {"musicbanner", Banner}};
    std::vector<ArtistImage> images;
    for (const auto& [key, type] : kinds) {
        const Json::Array* items = arrayIn(reply, key);
        if (!items) continue;
        for (const Json& item : *items) {
            const std::string* address = textIn(item, "url");
            if (!address || address->empty()) continue;
            if (const auto url = url::cleanLikeNSURL(*address))
                images.push_back({.url = *url, .thumbnailUrl = {}, .type = type, .source = BiographySource::FanartTv,
                                  .likes = countIn(item, "likes").value_or(0), .originalSize = {}});
        }
    }
    return images;
}

const Json* deezerArtist(const Json& results, std::string_view asked) {
    const Json::Array* all = results.asArray();
    if (!all) return nullptr;
    const Json* best = nullptr;
    NameMatch bestMatch = NameMatch::None;
    for (const Json& one : *all) {
        const std::string* name = textIn(one, "name");
        const NameMatch match = name ? matchNames(*name, asked) : NameMatch::None;
        if (match >= NameMatch::Folded && match > bestMatch) { best = &one; bestMatch = match; }
    }
    return best;
}

std::optional<ArtistImage> deezerImage(const Json& artist) {
    const auto orSmaller = [&](std::string_view key, const std::string* smaller) {
        const std::string* address = textIn(artist, key);
        return address && !address->empty() ? address : smaller;
    };
    const std::string* big = orSmaller("picture_big", orSmaller("picture_medium", nullptr));
    const std::string* largest = orSmaller("picture_xl", big);
    if (!largest || text::find(*largest, kDeezerPlaceholderHash, 0)) return std::nullopt;
    const auto url = url::cleanLikeNSURL(*largest);
    if (!url) return std::nullopt;
    return ArtistImage{.url = *url, .thumbnailUrl = big ? url::cleanLikeNSURL(*big) : std::nullopt, .type = ArtistImageType::Thumbnail,
                       .source = BiographySource::Deezer, .originalSize = {1000, 1000}};
}
JL_COMPONENT_END
