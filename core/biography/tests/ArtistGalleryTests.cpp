#include "biography/ArtistGallery.h"
#include "common/tests/Check.h"
using namespace jl;
using namespace jl::biography;

namespace {
using Images = std::vector<ArtistImage>;

ArtistImage image(std::string url, ArtistImageType type, BiographySource source, std::int64_t likes = 0) {
    return {.url = std::move(url), .thumbnailUrl = {}, .type = type, .source = source, .likes = likes, .originalSize = {}};
}
ArtistImage thumbnail(std::string url, BiographySource source) { return image(std::move(url), ArtistImageType::Thumbnail, source); }

// The order said once more, as plainly as it goes.
int typeOrder(ArtistImageType type) {
    switch (type) {
        case ArtistImageType::Background: return 0;
        case ArtistImageType::Thumbnail: return 1;
        case ArtistImageType::Logo: return 2;
        case ArtistImageType::Banner: return 3;
    }
    return 4;
}
int sourceOrder(BiographySource source) {
    return source == BiographySource::FanartTv ? 0 : source == BiographySource::AudioDb ? 1 : source == BiographySource::WikimediaCommons ? 2 : source == BiographySource::Deezer ? 3 : 4;
}
bool isBefore(const ArtistImage& a, const ArtistImage& b) {
    const bool pa = typeOrder(a.type) < 2, pb = typeOrder(b.type) < 2;
    if (pa != pb) return pa;
    if (a.source != b.source) return sourceOrder(a.source) < sourceOrder(b.source);
    if (a.type != b.type) return typeOrder(a.type) < typeOrder(b.type);
    return a.likes > b.likes;
}

std::uint64_t state = 0xB10B10;
std::size_t below(std::size_t n) {
    state ^= state << 13;
    state ^= state >> 7;
    state ^= state << 17;
    return static_cast<std::size_t>(state % n);
}
}

TEST(the_thumbnail_falls_back_to_the_image) {
    ArtistImage one = thumbnail("http://x/1.jpg", BiographySource::Deezer);
    CHECK_EQ(one.bestThumbnailUrl(), "http://x/1.jpg");
    one.thumbnailUrl = "http://x/1s.jpg";
    CHECK_EQ(one.bestThumbnailUrl(), "http://x/1s.jpg");
}

TEST(one_image_of_each_url) {
    Images images;
    addImages(images, Images{image("http://x/1.jpg", ArtistImageType::Background, BiographySource::FanartTv, 3),
                             image("http://x/2.jpg", ArtistImageType::Thumbnail, BiographySource::AudioDb)});
    addImages(images, Images{image("http://x/1.jpg", ArtistImageType::Thumbnail, BiographySource::AudioDb),
                             image("http://x/3.jpg", ArtistImageType::Logo, BiographySource::Deezer)});
    CHECK_EQ(images.size(), 3u);
    CHECK_EQ(images[0].source, BiographySource::FanartTv);

    images.clear();
    addImages(images, Images{image("http://y/1.jpg", ArtistImageType::Background, BiographySource::AudioDb),
                             image("http://y/1.jpg", ArtistImageType::Background, BiographySource::AudioDb),
                             image("http://x/1.jpg", ArtistImageType::Background, BiographySource::FanartTv, 1)});
    CHECK_EQ(images.size(), 2u);
    addImages(images, Images{image("http://x/1.jpg", ArtistImageType::Logo, BiographySource::Deezer)});
    CHECK_EQ(images.size(), 2u);
    addImages(images, Images{image("http://x/2.jpg", ArtistImageType::Logo, BiographySource::Deezer)});
    CHECK_EQ(images.size(), 3u);
}

TEST(the_order_of_preference) {
    Images images{image("banner-adb", ArtistImageType::Banner, BiographySource::AudioDb),
                  image("logo-ftv", ArtistImageType::Logo, BiographySource::FanartTv, 2),
                  image("bg-adb", ArtistImageType::Background, BiographySource::AudioDb, 99),
                  image("bg-ftv-low", ArtistImageType::Background, BiographySource::FanartTv, 1),
                  image("bg-ftv-high", ArtistImageType::Background, BiographySource::FanartTv, 50),
                  image("thumb-dz", ArtistImageType::Thumbnail, BiographySource::Deezer)};
    sortByPreference(images);
    const char* expected[] = {"bg-ftv-high", "bg-ftv-low", "bg-adb", "thumb-dz", "logo-ftv", "banner-adb"};
    for (std::size_t i = 0; i < images.size(); ++i) CHECK_EQ(images[i].url, expected[i]);
}

TEST(equal_images_keep_their_order_and_unknown_types_come_last) {
    Images images{image("odd", static_cast<ArtistImageType>(9), BiographySource::AudioDb, 5), image("a", ArtistImageType::Logo, BiographySource::AudioDb),
                  image("b", ArtistImageType::Logo, BiographySource::Deezer), image("c", ArtistImageType::Banner, BiographySource::AudioDb)};
    sortByPreference(images);
    const char* expected[] = {"a", "c", "odd", "b"};
    for (std::size_t i = 0; i < images.size(); ++i) CHECK_EQ(images[i].url, expected[i]);
}

// Many, since some sorts keep the order of a few by chance.
TEST(many_equal_images_keep_their_order) {
    Images images;
    std::vector<std::string> expected, second;
    for (int i = 0; i < 60; ++i) {
        const bool liked = i % 3 == 0;
        images.push_back(image("http://t/" + std::to_string(i), ArtistImageType::Background, BiographySource::FanartTv, liked ? 7 : 2));
        (liked ? expected : second).push_back(images.back().url);
    }
    expected.insert(expected.end(), second.begin(), second.end());
    sortByPreference(images);
    std::vector<std::string> order;
    for (const ArtistImage& i : images) order.push_back(i.url);
    CHECK(order == expected);
}

TEST(random_galleries_are_in_order) {
    const BiographySource sources[] = {BiographySource::FanartTv, BiographySource::AudioDb, BiographySource::Deezer, BiographySource::WikimediaCommons};
    for (int round = 0; round < 300; ++round) {
        const std::size_t n = 1 + below(20);
        Images input, images;
        for (std::size_t i = 0; i < n; ++i)
            input.push_back(image("http://r/" + std::to_string(i), static_cast<ArtistImageType>(below(4)), sources[below(4)], static_cast<std::int64_t>(below(100))));
        addImages(images, input);
        sortByPreference(images);
        CHECK_EQ(images.size(), n);
        bool ordered = true;
        for (std::size_t i = 0; i + 1 < images.size(); ++i) ordered = ordered && !isBefore(images[i + 1], images[i]);
        CHECK(ordered);
    }
}
