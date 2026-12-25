#include "album_art/RemoteArtwork.h"
#include "common/tests/Check.h"

using namespace jl::album_art;

namespace {

using Text = std::optional<std::string>;

RemoteArtwork made(Text fullUrl, Text hash = {}) {
    return {.sourceId = "test", .sourceName = "Test", .thumbnailUrl = "https://x/t.jpg", .fullUrl = std::move(fullUrl),
            .resolution = {1200, 1200}, .imageHash = std::move(hash)};
}

TEST(sameness) {
    CHECK(made("https://a/full.jpg", "deadbeef") == made("https://b/full.jpg", "deadbeef"));   // one picture at two services
    CHECK(!(made("https://a/full.jpg", "deadbeef") == made("https://a/full.jpg", "cafebabe")));
    CHECK(made("https://a/full.jpg") == made("https://a/full.jpg"));
    CHECK(!(made("https://a/full.jpg") == made("https://b/full.jpg")));
    CHECK(made("https://a/full.jpg", "deadbeef") == made("https://a/full.jpg"));   // one hash alone says nothing
    CHECK(made("") == made(""));
    const RemoteArtwork without = made({});
    CHECK(!(without == without));
    CHECK(made({}, "00") == made("https://a/full.jpg", "00"));
}

TEST(resolution) {
    const auto text = [](double w, double h) { RemoteArtwork a; a.resolution = {w, h}; return a.resolutionText(); };
    CHECK_EQ(text(1200, 1200), "1200x1200");
    CHECK_EQ(text(0, 0), "Unknown");
    CHECK_EQ(text(-0.0, 0), "Unknown");
    CHECK_EQ(text(0, 5), "0x5");
    CHECK_EQ(text(0.5, 1.5), "0x2");                               // halves to the even number
    CHECK_EQ(text(2.5, 3.5), "2x4");
    CHECK_EQ(text(600.4, 600.6), "600x601");
    CHECK_EQ(text(1e7, 1), "10000000x1");
}

TEST(typeWithVariants) {
    RemoteArtwork a;
    CHECK_EQ(a.typeText(), "Front Cover");
    a.type = RemoteType::Back;
    a.variants = {"Vinyl", "Limited Edition"};
    CHECK_EQ(a.typeText(), "Back Cover (Vinyl, Limited Edition)");
    a.variants = {""};
    CHECK_EQ(a.typeText(), "Back Cover ()");
}

}  // namespace
