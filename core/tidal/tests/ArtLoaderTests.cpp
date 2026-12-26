// The browser's pictures, with a text in place of a picture.
#include "ServiceHarness.h"
#include "common/tests/Check.h"
#include "tidal/ArtLoader.h"

using namespace jl;
using namespace jl::tidal;

namespace {

using Picture = std::shared_ptr<const std::string>;

struct Harness : ServiceHarness {
    int decoded = 0;
    std::size_t cost = 1;
    std::vector<std::string> heard;
    ArtLoader<Picture> loader{http, executor, [this](ByteView file) {
                                  ++decoded;
                                  const std::string words(file.begin(), file.end());
                                  return std::pair(words == "damaged" ? Picture() : std::make_shared<const std::string>(words), cost);
                              }};

    Harness() {
        respond([](const std::string &url) -> Result<HttpResponse> {
            if (url.find("/gone/") != std::string::npos) return FakeHttp::text(403, "x");
            if (url.find("/bad/") != std::string::npos) return FakeHttp::text(200, "damaged");
            if (url.find("/late/") != std::string::npos) return Error{ErrorKind::Timeout, 0, "https://resources.tidal.com/images: too late"};
            return FakeHttp::text(200, url.substr(url.rfind('/') + 1));
        });
    }
    void load(const std::string &id, int size, ArtKind kind = ArtKind::Album) {
        loader.load(id, size, kind, [this, id](const Picture &picture) { heard.push_back(id + " " + (picture ? *picture : "none")); });
    }
    std::string takeHeard() { return text::join(std::exchange(heard, {}), ", "); }
};

}

TEST(sizes) {
    CHECK_EQ(artSize(0, ArtKind::Album), 80);
    CHECK_EQ(artSize(81, ArtKind::Album), 160);
    CHECK_EQ(artSize(1081, ArtKind::Album), 1280);
    CHECK_EQ(artSize(80, ArtKind::Artist), 160);
    CHECK_EQ(artSize(480, ArtKind::Playlist), 480);
    CHECK_EQ(artSize(481, ArtKind::Playlist), 750);
}

TEST(askedForOnce) {
    Harness h;
    h.load("a-b", 80);
    h.load("a-b", 60);
    h.load("a-b", 80, ArtKind::Artist);
    CHECK_EQ(h.sent(), 2u);
    CHECK_EQ(h.url(0), "https://resources.tidal.com/images/a/b/80x80.jpg");
    CHECK(h.http->requests()[0].idleTimeout == Millis(15000) && h.http->requests()[0].totalTimeout == Millis(30000));
    CHECK(!h.loader.kept("a-b", 80, ArtKind::Album) && !h.loader.kept("a-b", 80, ArtKind::Artist));
    h.answerAll();
    CHECK_EQ(h.takeHeard(), "a-b 80x80.jpg, a-b 80x80.jpg, a-b 160x160.jpg");
    CHECK_EQ(*h.loader.kept("a-b", 80, ArtKind::Album), "80x80.jpg");
    CHECK_EQ(*h.loader.kept("a-b", 80, ArtKind::Artist), "160x160.jpg");  // the size it was asked for with
    CHECK_EQ(*h.loader.kept("a-b", 100, ArtKind::Album), "160x160.jpg");

    h.load("a-b", 80);
    CHECK_EQ(h.takeHeard(), "");  // never inside the call
    h.settle();
    CHECK_EQ(h.takeHeard(), "a-b 80x80.jpg");
    CHECK_EQ(h.sent(), 2u);
}

TEST(failuresAreRemembered) {
    const LogCapture log;
    Harness h;
    for (const char *id : {"gone-1", "bad-1", "late-1"}) h.load(id, 80);
    h.answerAll();
    CHECK_EQ(h.takeHeard(), "gone-1 none, bad-1 none, late-1 none");
    CHECK_EQ(h.decoded, 1);
    CHECK_EQ(text::join(takeLog({"AlbumArtCache: download"}), ""), "AlbumArtCache: download error: too late");
    for (const char *id : {"gone-1", "bad-1", "late-1"}) h.load(id, 80);
    h.answerAll();
    CHECK_EQ(h.takeHeard(), "");
    CHECK_EQ(h.sent(), 3u);
    h.load("gone-1", 160);  // another size may be there
    CHECK_EQ(h.sent(), 4u);
}

TEST(noIds) {
    Harness h;
    for (const char *id : {"", "../x", "../x"}) h.load(id, 80);
    CHECK_EQ(h.takeHeard(), "");
    h.settle();
    CHECK_EQ(h.takeHeard(), " none, ../x none, ../x none");
    CHECK_EQ(h.sent(), 0u);
}

TEST(bounded) {
    Harness h;
    h.cost = 20 * 1024 * 1024;
    for (const char *id : {"a", "b", "c"}) h.load(id, 80);
    h.answerAll();
    CHECK(!h.loader.kept("a", 80, ArtKind::Album));
    CHECK(h.loader.kept("b", 80, ArtKind::Album) && h.loader.kept("c", 80, ArtKind::Album));
}
