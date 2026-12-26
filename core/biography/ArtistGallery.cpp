#include "biography/ArtistGallery.h"
#include "common/Text.h"
#include "common/Url.h"
#include <algorithm>
#include <climits>
#include <tuple>
#include <unordered_set>
JL_COMPONENT_BEGIN(biography)
std::string pictureId(const ArtistImage& image) {
    if (image.source == BiographySource::WikimediaCommons) {
        constexpr std::string_view page = "/wiki/File:";
        const std::string& url = image.credit.pageUrl;
        if (const std::size_t at = url.find(page); at != url.npos) {
            const std::string title = url.substr(at + page.size());
            return "commons:" + text::replaceAll(url::decode(title).value_or(title), "_", " ");
        }
    }
    return image.url.substr(0, image.url.find_first_of("?#"));
}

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
        return std::tuple(!isPhoto(image.type), std::ranges::find(order, image.source) - std::begin(order), type >= 0 ? type : INT_MAX);
    };
    std::ranges::stable_sort(images, [&](const ArtistImage& a, const ArtistImage& b) {
        const auto left = rank(a), right = rank(b);
        return left != right ? left < right : a.likes > b.likes;
    });
}
JL_COMPONENT_END
