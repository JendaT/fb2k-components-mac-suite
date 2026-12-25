#include "biography/ImageReplies.h"
#include "biography/ApiConstants.h"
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

std::optional<ArtistImage> deezerImage(const Json& artist) {
    const std::string* medium = textIn(artist, "picture_medium");
    const std::string* big = textIn(artist, "picture_big");
    if (!big) big = medium;
    const std::string* largest = textIn(artist, "picture_xl");
    if (!largest) largest = big;
    if (!largest || largest->empty() || text::find(*largest, kDeezerPlaceholderHash, 0)) return std::nullopt;
    const auto url = url::cleanLikeNSURL(*largest);
    if (!url) return std::nullopt;
    return ArtistImage{.url = *url, .thumbnailUrl = big ? url::cleanLikeNSURL(*big) : std::nullopt, .type = ArtistImageType::Thumbnail,
                       .source = BiographySource::Deezer, .originalSize = {1000, 1000}};
}
JL_COMPONENT_END
