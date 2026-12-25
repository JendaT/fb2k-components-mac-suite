#include "biography/GalleryCache.h"
#include "biography/CacheKeys.h"
#include "common/tests/Fakes.h"
#include "Recorded.h"
using namespace jl;
using namespace jl::biography;

namespace {
struct World {
    std::shared_ptr<ManualClock> clock = std::make_shared<ManualClock>();
    std::shared_ptr<ManualExecutor> executor = std::make_shared<ManualExecutor>(clock);
    std::shared_ptr<MemoryFiles> files = std::make_shared<MemoryFiles>(clock);
    std::shared_ptr<Lines> log = std::make_shared<Lines>();
    GalleryCache cache{"/caches/gallery", galleryJson(), files, executor, clock, log, path::Style::Posix};
};

ArtistGallery gallery() {
    ArtistGallery g{.artistName = "Ørjan \"Sånn\"", .mbid = "0a1b2c3d-1111-2222-3333-444455556666", .images = {}};
    g.images = {{.url = "https://img.example/%C3%BC%201.jpg", .thumbnailUrl = "https://img.example/%C3%BC%201.jpg/preview",
                 .type = ArtistImageType::Banner, .source = BiographySource::FanartTv, .likes = 42, .originalSize = {}},
                {.url = "https://img.example/xl.jpg", .thumbnailUrl = {}, .type = ArtistImageType::Thumbnail, .source = BiographySource::Deezer,
                 .originalSize = {1000.5, 1000}}};
    g.fetchedAt = fromUnixSeconds(1600000000.25);
    return g;
}
const std::string kPath = "/caches/gallery/" + galleryFileName("Ørjan \"Sånn\"");
bool equal(const ArtistGallery& a, const ArtistGallery& b) {
    return a.artistName == b.artistName && a.mbid == b.mbid && a.images == b.images && a.fetchedAt == b.fetchedAt && !a.fromCache && !a.stale;
}
}

TEST(kept_for_a_day) {
    World w;
    CHECK(w.files->exists("/caches/gallery"));
    CHECK(!w.cache.find("Ørjan \"Sånn\""));
    w.cache.keep(gallery());
    CHECK(!w.files->exists(kPath));                                // written by a worker
    w.executor->runAll();
    CHECK(w.files->exists(kPath));
    const auto found = w.cache.find("  ØRJAN \"sånn\" ");
    CHECK(found && equal(*found, gallery()));
    w.clock->advance(std::chrono::hours(24));
    CHECK(w.cache.find("Ørjan \"Sånn\""));
    w.clock->advance(std::chrono::milliseconds(1));
    CHECK(!w.cache.find("Ørjan \"Sånn\""));
    w.cache.keep(gallery());
    w.executor->runAll();
    CHECK(w.cache.find("Ørjan \"Sånn\""));
    CHECK(w.log->all == std::vector<std::string>({"[Gallery/Cache] Gallery cached: Ørjan \"Sånn\"", "[Gallery/Cache] Gallery cache hit:   ØRJAN \"sånn\" ",
                                                  "[Gallery/Cache] Gallery cache hit: Ørjan \"Sånn\"", "[Gallery/Cache] Gallery cached: Ørjan \"Sånn\"",
                                                  "[Gallery/Cache] Gallery cache hit: Ørjan \"Sånn\""}));
}

TEST(a_disk_that_fails) {
    World w;
    w.files->failCall(1);
    w.cache.keep(gallery());
    w.executor->runAll();
    CHECK(w.log->all == std::vector<std::string>({"[Gallery/Cache] Gallery cache write failed: made to fail"}));
    w.cache.keep(gallery());
    w.executor->runAll();
    w.files->failCall(2);                                          // found, but not read
    CHECK(!w.cache.find("Ørjan \"Sånn\""));
}

TEST(damaged_files_and_strange_values) {
    World w;
    for (const char* text : {"", "bplist00", "[]", "{}", R"({"artistName": "a"})", R"({"artistName": 1, "images": []})", R"({"artistName": "a", "images": [{}]})"}) {
        w.files->addFile(kPath, std::string_view(text));
        CHECK(!w.cache.find("Ørjan \"Sånn\""));
    }
    w.files->addFile(kPath, std::string_view(R"({"artistName": "a", "images": [{"url": "u", "likes": "x"}, {"url": "u", "likes": 5}, {"url": "v", "thumbnailURL": 1}]})"));
    const auto found = w.cache.find("Ørjan \"Sånn\"");
    CHECK(found && found->images.size() == 2 && found->images[0].likes == 0 && !found->images[1].thumbnailUrl && !found->mbid);
}
