#pragma once
#include "biography/ArtistImage.h"
#include "common/DateTime.h"
#include <mutex>
JL_COMPONENT_BEGIN(biography)
struct ArtistGallery {
    std::string artistName;
    std::optional<std::string> mbid;                               // what Fanart.tv was asked with
    std::vector<ArtistImage> images;
    WallTime fetchedAt{};
    bool fromCache = false, stale = false;
};

void addImages(std::vector<ArtistImage>& images, std::span<const ArtistImage> more);   // the first image of a url stays
// Fanart.tv first, then backgrounds, thumbnails, logos and banners, then the most liked. Equal ones keep their order.
void sortByPreference(std::vector<ArtistImage>& images);

// Collects what the sources answer to one question. Any thread.
class GalleryFetch {
public:
    GalleryFetch(std::string artistName, std::optional<std::string> mbid) : artistName_(std::move(artistName)), mbid_(std::move(mbid)) {}

    // Once for each source that was asked. Does nothing after completion.
    void record(std::span<const ArtistImage> images, std::optional<Error> error = {});
    bool tryComplete();                                            // true for one caller only: the time limit races with the last answer
    bool completed() const;
    bool allFailed() const;                                        // there were answers, all of them errors, and no image
    std::optional<Error> firstError() const;
    std::size_t imageCount() const;
    // Last.fm's picture of the artist steps in if there are no others, but not its star.
    ArtistGallery gallery(const std::optional<std::string>& fallbackUrl, WallTime now) const;

private:
    using Lock = std::lock_guard<std::mutex>;
    const std::string artistName_;
    const std::optional<std::string> mbid_;
    mutable std::mutex mutex_;
    std::vector<ArtistImage> images_;
    std::optional<Error> firstError_;
    int answers_ = 0, errors_ = 0;
    bool completed_ = false;
};
JL_COMPONENT_END
