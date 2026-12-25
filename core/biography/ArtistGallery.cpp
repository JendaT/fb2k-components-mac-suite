#include "biography/ArtistGallery.h"
#include <algorithm>
#include <climits>
#include <tuple>
#include <unordered_set>
JL_COMPONENT_BEGIN(biography)
void addImages(std::vector<ArtistImage>& images, std::span<const ArtistImage> more) {
    std::unordered_set<std::string> seen;
    for (const ArtistImage& image : images) seen.insert(image.url);
    for (const ArtistImage& image : more)
        if (seen.insert(image.url).second) images.push_back(image);
}

void sortByPreference(std::vector<ArtistImage>& images) {
    const auto rank = [](const ArtistImage& image) {
        constexpr BiographySource order[] = {BiographySource::FanartTv, BiographySource::AudioDb, BiographySource::WikimediaCommons, BiographySource::Deezer};
        const int type = static_cast<int>(image.type);
        const bool photo = image.type == ArtistImageType::Background || image.type == ArtistImageType::Thumbnail;
        return std::tuple(!photo, std::ranges::find(order, image.source) - std::begin(order), type >= 0 ? type : INT_MAX);
    };
    std::ranges::stable_sort(images, [&](const ArtistImage& a, const ArtistImage& b) {
        const auto left = rank(a), right = rank(b);
        return left != right ? left < right : a.likes > b.likes;
    });
}
JL_COMPONENT_END
