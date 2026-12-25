#include "biography/ArtistGallery.h"
#include "biography/ApiConstants.h"
#include <algorithm>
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
        const int type = static_cast<int>(image.type);
        const bool known = type >= 0 && type <= static_cast<int>(ArtistImageType::Banner);
        return std::tuple(image.source != BiographySource::FanartTv, known ? type : 4);
    };
    std::ranges::stable_sort(images, [&](const ArtistImage& a, const ArtistImage& b) {
        const auto left = rank(a), right = rank(b);
        return left != right ? left < right : a.likes > b.likes;
    });
}

void GalleryFetch::record(std::span<const ArtistImage> images, std::optional<Error> error) {
    const Lock l(mutex_);
    if (completed_) return;
    ++answers_;
    if (error) {
        ++errors_;
        if (!firstError_) firstError_ = std::move(error);
    }
    addImages(images_, images);
}

bool GalleryFetch::tryComplete() { const Lock l(mutex_); return !std::exchange(completed_, true); }
bool GalleryFetch::completed() const { const Lock l(mutex_); return completed_; }
bool GalleryFetch::allFailed() const { const Lock l(mutex_); return answers_ > 0 && errors_ == answers_ && images_.empty(); }
std::optional<Error> GalleryFetch::firstError() const { const Lock l(mutex_); return firstError_; }
std::size_t GalleryFetch::imageCount() const { const Lock l(mutex_); return images_.size(); }

ArtistGallery GalleryFetch::gallery(const std::optional<std::string>& fallbackUrl, WallTime now) const {
    const Lock l(mutex_);
    ArtistGallery out{.artistName = artistName_, .mbid = mbid_, .images = images_, .fetchedAt = now};
    sortByPreference(out.images);
    if (out.images.empty() && fallbackUrl && fallbackUrl->find(kLastFmPlaceholderHash) == std::string::npos)
        out.images.push_back({.url = *fallbackUrl, .thumbnailUrl = {}, .type = ArtistImageType::Thumbnail, .source = BiographySource::LastFm, .originalSize = {}});
    return out;
}
JL_COMPONENT_END
