#include "album_art/CoverCache.h"
#include "common/tests/Check.h"
#include "PictureSamples.h"

using namespace samples;
using namespace std::chrono_literals;

namespace {

constexpr auto kStyle = path::Style::Posix;
const std::string kFolder = "/caches/foo_jl_album_art/covers", kIndex = kFolder + "/covers.json";

struct Bench {
    std::shared_ptr<ManualClock> clock = std::make_shared<ManualClock>();
    std::shared_ptr<MemoryFiles> files = std::make_shared<MemoryFiles>(clock);
    std::shared_ptr<CoverCache> cache = open();

    std::shared_ptr<CoverCache> open() { return std::make_shared<CoverCache>(files, kFolder, clock, kStyle, 1000); }
    static std::string folder(const std::string& album) { return "mac-volume://ID/" + album; }
    static std::string key(const std::string& album) { return albumKey(folder(album), album); }
    Status add(const std::string& album, std::size_t size = 100, PictureFormat format = PictureFormat::Jpeg) {
        Picture p;
        p.bytes = shared(std::string(size, 'x'));
        p.format = format;
        p.pixels = {1400, 1300};
        clock->advance(1min);
        return cache->add({.location = folder(album) + "/01.flac", .subsong = 2, .key = key(album), .album = album, .source = "TIDAL", .when = clock->wall()}, p);
    }
    static std::string albums(const CoverCache& cache) {
        std::string all;
        for (const ShownCover& c : cache.all()) all += c.album + ";";
        return all;
    }
    std::size_t pictures() const { return static_cast<std::size_t>(std::ranges::count_if(files->paths(), [](const std::string& p) { return p.ends_with(".jpg") || p.ends_with(".png"); })); }
};

TEST(keptOverAStart) {
    Bench b;
    b.cache->load();                                               // there is no folder yet
    CHECK(b.add("A") && b.add("B"));
    const auto again = b.open();
    CHECK(again->all().empty());
    again->load();
    CHECK(Bench::albums(*again) == "A;B;" && again->size() == 200);
    const ShownCover c = *again->find(Bench::key("A"));
    CHECK(c.location == "mac-volume://ID/A/01.flac" && c.subsong == 2 && c.source == "TIDAL" && c.pixels == Size{1400, 1300} && c.size == 100 && c.folder() == Bench::folder("A"));
    CHECK_EQ(iso8601(c.when), iso8601(b.cache->find(Bench::key("A"))->when));
    CHECK_EQ(asText(*again->read(c)), std::string(100, 'x'));
    CHECK(again->latestIn(Bench::folder("B"))->album == "B" && !again->latestIn(Bench::folder("D")) && !again->find("nothing"));
    CHECK_EQ(shownLine(c), "Cover from TIDAL, 1400 x 1300, not saved");
}

TEST(limit) {
    Bench b;
    CHECK(b.add("A", 400) && b.add("B", 400) && b.add("D", 200));
    CHECK_EQ(Bench::albums(*b.cache), "A;B;D;");                   // just as much as there may be
    CHECK(b.add("E", 401));
    CHECK_EQ(Bench::albums(*b.cache), "D;E;");
    CHECK(b.pictures() == 2 && b.cache->size() == 601);
    CHECK(!b.add("F", 1001));
    CHECK_EQ(Bench::albums(*b.cache), "D;E;");
}

TEST(oneForEachAlbum) {
    Bench b;
    CHECK(b.add("A", 100) && b.add("B", 100) && b.add("A", 300, PictureFormat::Png));
    CHECK(Bench::albums(*b.cache) == "B;A;" && b.cache->size() == 400 && b.pictures() == 2);
}

TEST(aDamagedIndex) {
    for (const char* text : {"", "{\"a\": 1}", "[{\"track\": "}) {
        Bench b;
        CHECK(b.add("A"));
        b.files->addFile(kFolder + "/mine.jpg", "x");
        b.files->addFile(kIndex, text);
        b.cache = b.open();
        b.cache->load();
        CHECK(b.cache->all().empty());
        CHECK(b.pictures() == 1 && b.files->exists(kFolder + "/mine.jpg"));   // only what is its own
        CHECK(b.add("B"));
        CHECK_EQ(Bench::albums(*b.cache), "B;");
    }
}

// What is read from the index goes into paths.
TEST(aForgedIndex) {
    Bench b;
    b.files->addFile("/caches/secret.jpg", "abc");
    CHECK(b.add("A"));
    std::string index = *b.files->textAt(kIndex);
    const std::string file = b.cache->all().at(0).file;
    index.replace(index.find(file), file.size(), "../../secret.jpg");
    index.replace(index.find("100"), 3, "3");
    b.files->addFile(kIndex, index);
    const auto again = b.open();
    again->load();
    CHECK(again->all().empty() && b.files->exists("/caches/secret.jpg"));
}

TEST(picturesThatWent) {
    Bench b;
    CHECK(b.add("A") && b.add("B") && b.add("D"));
    const std::vector<ShownCover> all = b.cache->all();
    b.files->remove(b.cache->pathOf(all.at(0)));
    b.files->addFile(b.cache->pathOf(all.at(1)), "cut");
    CHECK(!b.cache->read(all.at(0)) && !b.cache->read(all.at(1)) && b.cache->read(all.at(2)));   // while it runs
    CHECK_EQ(Bench::albums(*b.cache), "D;");
    const auto again = b.open();
    again->load();
    CHECK(Bench::albums(*again) == "D;" && b.pictures() == 1);
}

TEST(aNewerOneStays) {
    Bench b;
    CHECK(b.add("A"));
    const ShownCover old = b.cache->all().at(0);
    CHECK(b.add("A", 200));
    CHECK(!b.cache->read(old));
    CHECK_EQ(b.cache->size(), 200u);
}

TEST(clearAndRemove) {
    Bench b;
    b.add("A");
    b.add("B");
    b.add("D");
    b.cache = b.open();                                            // nobody has read it yet
    b.cache->removeIn(Bench::folder("B"));
    CHECK(Bench::albums(*b.cache) == "A;D;" && b.pictures() == 2);
    const auto gone = b.cache->clear();
    CHECK(gone.size() == 2 && gone.at(1).album == "D");
    CHECK(b.cache->all().empty() && b.cache->size() == 0 && b.pictures() == 0);
    CHECK(b.cache->clear().empty());
    const auto again = b.open();
    again->load();
    CHECK(again->all().empty());
}

TEST(errors) {
    Bench b;
    CHECK(b.add("A"));
    b.files->setFreeSpace(150);                                    // enough for the picture, not for the index
    CHECK(!b.add("B"));
    CHECK(!b.cache->find(Bench::key("B")) && b.pictures() == 1);
    b.files->setFreeSpace(50);
    CHECK(!b.add("D"));
    CHECK_EQ(Bench::albums(*b.cache), "A;");

    Bench away;                                                    // the index can't be read: nothing is thrown away
    CHECK(away.add("A"));
    away.cache = away.open();
    away.files->failCall(1);
    away.cache->load();
    CHECK(away.cache->all().empty() && away.pictures() == 1);
}

TEST(leftovers) {
    Bench b;
    CHECK(b.add("A"));
    b.files->addFile(kFolder + "/.jl-0123abcd-01ab-23cd.tmp", "half");
    b.clock->advance(48h);
    b.open()->load();
    CHECK(!b.files->exists(kFolder + "/.jl-0123abcd-01ab-23cd.tmp") && b.pictures() == 1);
}

}  // namespace
