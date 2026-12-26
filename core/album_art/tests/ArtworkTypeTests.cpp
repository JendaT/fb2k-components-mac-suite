#include "album_art/ArtworkType.h"
#include "album_art/RemoteArtwork.h"
#include "common/tests/Check.h"

using namespace jl::album_art;

namespace {

TEST(names) {
    CHECK_EQ(artworkTypeName(ArtworkType::Front), "Front Cover");
    CHECK_EQ(artworkTypeName(ArtworkType::Back), "Back Cover");
    CHECK_EQ(artworkTypeName(ArtworkType::Disc), "Disc");
    CHECK_EQ(artworkTypeName(ArtworkType::Icon), "Icon");
    CHECK_EQ(artworkTypeName(ArtworkType::Artist), "Artist");
    CHECK_EQ(artworkTypeName(ArtworkType::Count), "Unknown");
}

TEST(layoutParameter) {
    const std::pair<const char*, ArtworkType> cases[] = {
        {"front", ArtworkType::Front}, {"front_cover", ArtworkType::Front}, {"Cover_Front", ArtworkType::Front},
        {"back", ArtworkType::Back}, {"BACK", ArtworkType::Back}, {"back_cover", ArtworkType::Back}, {"cover_back", ArtworkType::Back},
        {"disc", ArtworkType::Disc}, {"cd", ArtworkType::Disc}, {"CD", ArtworkType::Disc}, {"media", ArtworkType::Disc},
        {"icon", ArtworkType::Icon}, {"album_icon", ArtworkType::Icon},
        {"artist", ArtworkType::Artist}, {"Artist_Picture", ArtworkType::Artist},
        // Unknown ones show the front, and still count as given (HeroSettings.h)
        {"", ArtworkType::Front}, {"disk", ArtworkType::Front}, {"back ", ArtworkType::Front}, {"backs", ArtworkType::Front},
        {"dis\xC5\x9B", ArtworkType::Front},
    };
    for (const auto& [text, type] : cases) CHECK_EQ(parseArtworkType(text), type);
}

TEST(remoteNames) {
    const struct { RemoteType type; const char *name, *display, *file; } cases[] = {
        {RemoteType::Front, "Front", "Front Cover", "front"}, {RemoteType::Back, "Back", "Back Cover", "back"},
        {RemoteType::Disc, "Disc", "Disc", "disc"},           {RemoteType::Icon, "Icon", "Icon", "icon"},
        {RemoteType::Artist, "Artist", "Artist", "artist"},   {RemoteType::Booklet, "Booklet", "Booklet", "booklet"},
        {RemoteType::Other, "Other", "Other", "artwork"},
    };
    int number = 0;
    for (const auto& c : cases) {
        CHECK_EQ(static_cast<int>(c.type), number++);              // the order of the results
        CHECK_EQ(remoteTypeName(c.type), c.name);
        CHECK_EQ(remoteTypeDisplayName(c.type), c.display);
        CHECK_EQ(remoteTypeFileName(c.type), c.file);
    }
}

}  // namespace

TEST(typesBeside) {
    const std::vector<int> types = {0, 2, 4};
    CHECK_EQ(typeBeside(types, 0, 1), std::optional(2));
    CHECK_EQ(typeBeside(types, 4, 1), std::optional(0));
    CHECK_EQ(typeBeside(types, 2, -1), std::optional(0));
    CHECK_EQ(typeBeside(types, 0, -1), std::optional(4));
    CHECK_EQ(typeBeside(types, 3, 1), std::optional(0));
    CHECK_EQ(typeBeside(types, 3, -1), std::optional(4));
    CHECK_EQ(typeBeside({1}, 1, 1), std::optional(1));
    CHECK(!typeBeside({}, 0, 1));
}
