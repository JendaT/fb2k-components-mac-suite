#include "biography/ApiConstants.h"
#include "biography/ImageCache.h"
#include "biography/CacheKeys.h"
#include "common/tests/Fakes.h"
#include "Recorded.h"
using namespace jl;
using namespace jl::biography;

namespace {
// A file is "p<width>x<height>".
struct Drawn final : Picture { explicit Drawn(Size s) { size = s; } };
struct TextCodec final : PictureCodec {
    int opened = 0;
    std::function<void()> meanwhile;                               // while one is decoded
    std::vector<int> edges;
    PictureRef open(ByteView file) override { ++opened; return read(file, 1e9); }
    PictureRef decode(ByteView file, int longestEdge) override {
        edges.push_back(longestEdge);
        if (meanwhile) meanwhile();
        return read(file, longestEdge);
    }
    Bytes png(const Picture& p) override {
        const std::string text = "p" + std::to_string(static_cast<int>(p.size.w)) + "x" + std::to_string(static_cast<int>(p.size.h));
        return Bytes(text.begin(), text.end());
    }
    static PictureRef read(ByteView file, double edge) {
        const std::string text(file.begin(), file.end());
        const std::size_t x = text.find('x');
        if (!text.starts_with('p') || x == text.npos) return nullptr;
        const double w = std::stod(text.substr(1)), h = std::stod(text.substr(x + 1)), scale = std::min(1.0, edge / std::max(w, h));
        return std::make_shared<Drawn>(Size{w * scale, h * scale});
    }
};

constexpr std::uint64_t kLimit = 200 * 1024 * 1024;
const std::string kLane = "com.foobar2000.biography.imagecache";

struct World {
    std::shared_ptr<ManualClock> clock = std::make_shared<ManualClock>();
    std::shared_ptr<ManualExecutor> executor = std::make_shared<ManualExecutor>(clock);
    std::shared_ptr<MemoryFiles> files = std::make_shared<MemoryFiles>(clock, path::Style::Posix);
    std::shared_ptr<TextCodec> codec = std::make_shared<TextCodec>();
    std::shared_ptr<FakeHttp> http = std::make_shared<FakeHttp>([](const HttpRequest&) { return FakeHttp::text(200, "p3000x750"); });
    std::shared_ptr<Lines> log = std::make_shared<Lines>();
    std::unique_ptr<ImageCache> cache = open();
    std::vector<double> widths;                                    // of what came; 0: none
    std::vector<PictureOutcome> outcomes;

    World() { executor->runAll(); }                                // it looks at its folder first
    std::unique_ptr<ImageCache> open(std::uint64_t limit = kLimit) { return std::make_unique<ImageCache>("/caches/images", limit, codec, http, files, executor, clock, log, path::Style::Posix); }
    void load(const std::string& url, PictureSize size = PictureSize::Full) {
        cache->load(url, size, [this](const PictureRef& p, PictureOutcome outcome) {
            CHECK(executor->onMain());
            CHECK_EQ(p != nullptr, outcome == PictureOutcome::There);
            widths.push_back(p ? p->size.w : 0);
            outcomes.push_back(outcome);
        });
        executor->runLane(kLane);                                  // which looks at the disk
    }
    void download(const std::string& url) { load(url); http->deliverAll(); executor->runAll(); }
    std::vector<std::string> names() const {                       // of the files, without their folder
        std::vector<std::string> out;
        for (const std::string& p : files->paths()) if (p.starts_with("/caches/images/")) out.push_back(p.substr(15));
        return out;
    }
    std::string file(const std::string& url, bool thumbnail = false) { return "/caches/images/" + imageFileName(url, thumbnail); }
};
const std::string kUrl = "https://img.example/a%20b.png";
}

TEST(downloaded_once_for_all_who_wait) {
    World w;
    w.load(kUrl, PictureSize::Thumbnail);
    w.load(kUrl, PictureSize::Thumbnail);
    w.load(kUrl, PictureSize::Full);
    CHECK_EQ(w.http->requests().size(), 2);
    CHECK_EQ(w.http->requests()[0].url, kUrl);
    CHECK_EQ(w.http->requests()[0].idleTimeout.count(), 60000);
    w.http->deliverAll();
    CHECK(w.widths.empty());
    w.executor->runLane(kLane);
    CHECK(w.widths.empty());
    w.executor->runMain();
    CHECK(w.widths == std::vector<double>({480, 480, 2048}));
    CHECK(w.codec->edges == std::vector<int>({480, 2048}));
    CHECK(!w.files->exists(w.file(kUrl)));
    w.executor->runAll();
    CHECK(w.files->textAt(w.file(kUrl)) == "p2048x512" && w.files->textAt(w.file(kUrl, true)) == "p480x120");

    w.load(kUrl);                                                  // from memory, and still not inside the call
    CHECK_EQ(w.widths.size(), 3);
    w.executor->runMain();
    CHECK_EQ(w.widths.size(), 4);
    CHECK_EQ(w.http->requests().size(), 2);
    CHECK_EQ(w.codec->opened, 0);
    CHECK(w.log->all == std::vector<std::string>({"[Gallery/Cache] Downloading: a b.png", "[Gallery/Cache] Downloading: a b.png",
                                                  "[Gallery/Cache] Downloaded 9 bytes from a b.png", "[Gallery/Cache] Downloaded 9 bytes from a b.png",
                                                  "[Gallery/Cache] Memory hit: a b.png"}));
}

TEST(from_the_disk) {
    World w;
    w.files->addFile(w.file(kUrl), std::string_view("p640x480"));
    const int before = w.files->calls();
    CHECK(!w.cache->find(kUrl, PictureSize::Full));                // it is the main thread that asks
    w.cache->load(kUrl, PictureSize::Full, [](const PictureRef&, PictureOutcome) {});
    CHECK_EQ(w.files->calls(), before);
    w.executor->runLane(kLane);
    CHECK(w.files->calls() > before);
    CHECK(w.cache->find(kUrl, PictureSize::Full)->size.w == 640);
    CHECK(!w.cache->find(kUrl, PictureSize::Thumbnail));
    w.load(kUrl);
    w.executor->runAll();
    CHECK(w.widths == std::vector<double>({640}));
    CHECK_EQ(w.codec->opened, 1);                                  // in memory from then on
    CHECK_EQ(w.http->requests().size(), 0);
    w.widths.clear();
    w.files->addFile(w.file("https://img.example/bad.png"), std::string_view("half a file"));
    w.load("https://img.example/bad.png");
    w.http->deliverAll();
    w.executor->runAll();
    CHECK(w.widths == std::vector<double>({2048}));
    CHECK(w.files->textAt(w.file("https://img.example/bad.png")) == "p2048x512");
}

TEST(failures_are_not_remembered) {
    World w;
    using enum PictureOutcome;
    const auto ledTo = [](const std::string& url) { HttpResponse r = FakeHttp::text(200, "p30x20"); r.finalUrl = url; return r; };
    const std::vector<std::pair<Result<HttpResponse>, PictureOutcome>> answers = {
        {Error{ErrorKind::Unreachable, 0, "no luck"}, Failed}, {FakeHttp::text(500, "p30x20"), Failed}, {FakeHttp::text(403, "p30x20"), Failed},
        {FakeHttp::text(200, "<html>"), NoPicture}, {FakeHttp::text(200, ""), NoPicture},
        {FakeHttp::text(404, "p30x20"), NoPicture}, {FakeHttp::text(410, "p30x20"), NoPicture},
        {ledTo("https://cdn.example/artist/d41d8cd98f00b204e9800998ecf8427e/500x500.jpg"), NoPicture},   // the silhouette
        {ledTo("https://cdn.example/i/2a96cbd8b46e442fc41c2b86b821562f.png"), NoPicture},                // the star
        {ledTo("https://cdn.example/other.jpg"), There}};
    for (const auto& [answer, outcome] : answers) {
        CHECK(!w.cache->find(kUrl, PictureSize::Full));
        w.http->setAnswer([&](const HttpRequest&) { return answer; });
        w.load(kUrl);
        w.http->deliverAll();
        w.executor->runAll();
        CHECK(w.outcomes.back() == outcome);
        CHECK_EQ(w.files->exists(w.file(kUrl)), outcome == There);
    }
    CHECK_EQ(w.http->requests().size(), answers.size());
}

TEST(only_the_web_is_asked) {
    World w;
    for (const char* url : {"file:///etc/hosts", "HTTPS://img.example/a.png", "ftp://img.example/a.png", "a.png", ""}) w.load(url);
    CHECK(w.widths.empty());
    w.executor->runAll();
    CHECK(w.outcomes == std::vector<PictureOutcome>(5, PictureOutcome::NoPicture));
    CHECK_EQ(w.http->requests().size(), 0);
    w.load("http://img.example/a.png");
    CHECK_EQ(w.http->requests().size(), 1);
}

TEST(fifty_pictures_in_memory) {
    World w;
    const auto url = [](int i) { return "https://img.example/" + std::to_string(i); };
    for (int i = 0; i < 51; ++i) w.files->addFile(w.file(url(i)), std::string_view("p50x50"));
    for (int i = 0; i < 51; ++i) w.load(url(i));
    CHECK_EQ(w.codec->opened, 51);
    CHECK(w.cache->find(url(1), PictureSize::Full));
    CHECK(!w.cache->find(url(0), PictureSize::Full));
}

TEST(a_hundred_megabytes_in_memory) {
    World w;
    w.http->setAnswer([](const HttpRequest&) { return FakeHttp::text(200, "p2048x2048"); });   // 16 MB: 6 fit
    const auto url = [](int i) { return "https://img.example/" + std::to_string(i); };
    for (int i = 0; i < 7; ++i) w.download(url(i));
    for (int i = 1; i < 7; ++i) CHECK(w.cache->find(url(i), PictureSize::Full));
    CHECK(!w.cache->find(url(0), PictureSize::Full));
    w.load(url(0));                                                // from the disk, where it counts as much
    CHECK(w.cache->find(url(0), PictureSize::Full) && !w.cache->find(url(1), PictureSize::Full));
}

// ---- The folder

TEST(the_least_recently_used_go) {
    World w;
    const auto url = [](int i) { return "https://img.example/" + std::to_string(i); };
    const auto name = [&](int i) { return imageFileName(url(i), false); };
    const auto are = [&](std::vector<std::string> names) { std::ranges::sort(names); return w.names() == names; };
    for (int i = 0; i < 4; ++i) { w.download(url(i)); w.executor->advance(std::chrono::hours(1)); }   // 9 bytes each
    CHECK_EQ(w.cache->bytesOnDisk(), 36);
    w.cache->setLimit(36);
    w.executor->runAll();
    CHECK(are({name(0), name(1), name(2), name(3)}));

    // Reading a file counts as using it, but it is noted once a day.
    w.cache = w.open();
    w.load(url(1));
    w.executor->runAll();
    const auto noted = [&](int i) { return w.files->stat(w.file(url(i))).value().modified; };
    const WallTime first = noted(1);
    CHECK(first < w.clock->wall());
    w.executor->advance(std::chrono::hours(24));
    w.cache = w.open();
    w.load(url(1));
    CHECK(noted(1) == w.clock->wall());
    w.cache->setLimit(20);
    w.executor->runAll();
    CHECK(are({name(1), name(3)}));
    CHECK_EQ(w.log->all.back(), "[Gallery/Cache] Removed 2 pictures that weren't used for long");
    CHECK_EQ(w.cache->bytesOnDisk(), 18);
}

TEST(when_the_folder_is_looked_at) {
    World w;
    w.cache->setLimit(90);                                         // ten files
    w.executor->runAll();
    for (int i = 0; i < 49; ++i) w.download("https://img.example/" + std::to_string(i));
    CHECK_EQ(w.names().size(), 49);
    w.download("https://img.example/49");
    CHECK_EQ(w.names().size(), 10);
    w.download("https://img.example/50");
    CHECK_EQ(w.names().size(), 11);

    // At the start.
    World full;
    full.files->addFile("/caches/images/a_full", Bytes(kLimit / 2 + 1));
    full.files->addFile("/caches/images/b_full", Bytes(kLimit / 2));
    full.cache = full.open(kLimit + 1);
    full.executor->runAll();
    CHECK_EQ(full.names().size(), 2);
    full.cache = full.open(kLimit);
    CHECK_EQ(full.names().size(), 2);
    full.executor->runAll();
    CHECK_EQ(full.names().size(), 1);
}

TEST(what_only_older_versions_read) {
    World w;
    w.files->addFile("/caches/images/a_thumb", std::string_view("old"));
    w.files->addFile("/caches/images/a_thumb2", std::string_view("p1x1"));
    w.files->addFile("/caches/images/a_full", std::string_view("p1x1"));
    w.files->addFile("/caches/gallery/b", std::string_view("old"));
    w.files->addFile("/caches/other", std::string_view("x"));
    w.cache = w.open();
    w.executor->runAll();
    CHECK(w.names() == std::vector<std::string>({"a_full", "a_thumb2"}));
    CHECK(!w.files->exists("/caches/gallery") && w.files->exists("/caches/other"));
}

TEST(cleared) {
    World w;
    w.download(kUrl);
    w.load(kUrl, PictureSize::Thumbnail);
    w.http->deliverAll();
    w.executor->runLane(kLane);                                    // its file isn't written yet
    w.cache->clear();
    CHECK(!w.cache->find(kUrl, PictureSize::Full));
    CHECK_EQ(w.cache->bytesOnDisk(), 0);                           // it waits until all is gone
    w.executor->runAll();
    CHECK(w.names().empty());
    w.download(kUrl);
    CHECK_EQ(w.widths.back(), 2048.0);
    CHECK_EQ(w.http->requests().size(), 3);
}

TEST(a_disk_that_fails) {
    World w;
    w.load(kUrl);
    w.http->deliverAll();
    w.files->failCall(1);
    w.executor->runAll();
    CHECK(w.widths == std::vector<double>({2048}));
    CHECK_EQ(w.log->all.back(), "[Gallery/Cache] Failed to write image to disk: " + imageFileName(kUrl, false));
}

TEST(ahead) {
    World w;
    w.files->addFile(w.file(kUrl), std::string_view("p640x480"));
    const std::vector<std::string> urls{kUrl, "https://img.example/next.png"};
    w.cache->loadAhead(urls, PictureSize::Full);
    w.executor->runLane(kLane);
    CHECK_EQ(w.http->requests().size(), 1);
    w.http->deliverAll();
    w.executor->runAll();
    CHECK(w.cache->find(urls[1], PictureSize::Full));
}

TEST(gone_while_it_loads) {
    World w;
    w.load(kUrl);
    w.cache.reset();
    w.http->deliverAll();
    w.executor->runAll();
    CHECK(w.widths.empty());
    CHECK(!w.files->exists(w.file(kUrl)));
}

TEST(the_downloads_stop) {
    World w;
    int answered = 0;
    w.http->setAnswer([&](const HttpRequest&) { ++answered; return FakeHttp::text(200, "p30x20"); });
    w.load(kUrl);
    w.cache.reset();
    w.http->deliverAll();
    CHECK_EQ(answered, 0);
}

// The answer is posted, but the main thread hasn't seen it yet.
TEST(gone_at_the_last_moment) {
    World downloaded, kept, refused, during;
    downloaded.load(kUrl);
    downloaded.http->deliverAll();
    downloaded.executor->runLane(kLane);
    kept.files->addFile(kept.file(kUrl), std::string_view("p640x480"));
    kept.load(kUrl);
    refused.load("file:///etc/hosts");
    for (World* w : {&downloaded, &kept, &refused}) {
        w->cache.reset();
        w->executor->runAll();
        CHECK(w->widths.empty());
    }

    during.cache->load(kUrl, PictureSize::Full, [&](const PictureRef&, PictureOutcome) { during.cache.reset(); });
    during.load(kUrl);
    during.http->deliverAll();
    during.executor->runAll();
    CHECK(!during.cache && during.widths.empty());
}

TEST(one_is_decoded_at_a_time) {
    World w;
    int now = 0, most = 0;
    w.codec->meanwhile = [&] {
        most = std::max(most, ++now);
        w.executor->runLane(kLane);                                // whatever else may start does
        --now;
    };
    for (const char* name : {"1", "2", "3"}) w.load(std::string("https://img.example/") + name);
    w.http->deliverAll();
    CHECK(w.codec->edges.empty());                                 // not on the network's thread
    w.executor->runAll();
    CHECK_EQ(most, 1);
    CHECK_EQ(w.widths.size(), 3);
}

// ---- How many at a time

TEST(three_at_a_time_from_one_host) {
    World w;
    for (const char* name : {"1", "2", "3", "4", "5"}) w.load(std::string("https://img.example/") + name);
    w.load("https://other.example/1");
    CHECK_EQ(w.http->requests().size(), 4);
    CHECK_EQ(w.http->requests()[3].url, "https://other.example/1");
    w.load("https://img.example/5");                               // waits with the one before
    w.http->deliver(1);
    w.executor->runAll();
    CHECK_EQ(w.http->requests().size(), 5);
    CHECK_EQ(w.http->requests()[4].url, "https://img.example/4");
    w.http->deliverAll();
    w.executor->runAll();
    w.http->deliverAll();
    w.executor->runAll();
    CHECK_EQ(w.http->requests().size(), 6);
    CHECK_EQ(w.widths.size(), 7);
}

TEST(a_busy_host_is_left_alone) {
    World w;
    HttpResponse busy = FakeHttp::text(429, "p30x20");
    busy.headers = {{"Retry-After", "7"}};
    w.http->setAnswer([&](const HttpRequest&) { return busy; });
    for (const char* name : {"1", "2", "3", "4"}) w.load(std::string("https://img.example/") + name);
    w.http->deliver();
    w.executor->runAll();
    w.http->setAnswer([](const HttpRequest&) { return FakeHttp::text(200, "p30x20"); });
    w.http->deliverAll();                                          // 2 and 3, which make room
    w.executor->runAll();
    w.executor->advance(Millis(6900));
    w.load("https://other.example/1");
    w.executor->runAll();
    CHECK_EQ(w.widths.size(), 2);
    CHECK_EQ(w.http->requests().size(), 3 + 1);
    w.http->deliverAll();
    w.executor->advance(Millis(200));
    w.executor->runAll();
    CHECK_EQ(w.http->requests().size(), 4 + 2);
    CHECK_EQ(w.http->requests()[4].url, "https://img.example/1");  // in its old place
    w.http->deliverAll();
    w.executor->runAll();
    CHECK(w.outcomes == std::vector<PictureOutcome>(5, PictureOutcome::There));
}

TEST(a_host_that_stays_busy) {
    World w;
    w.http->setAnswer([](const HttpRequest&) { return FakeHttp::text(503, ""); });
    const auto pass = [&](int ms) { w.http->deliverAll(); w.executor->runAll(); w.executor->advance(Millis(ms)); w.executor->runAll(); };
    w.load(kUrl);
    pass(1400);
    CHECK_EQ(w.http->requests().size(), 1);
    pass(100);
    CHECK_EQ(w.http->requests().size(), 2);
    pass(3000);
    CHECK_EQ(w.http->requests().size(), 3);
    CHECK(w.outcomes.empty());
    pass(0);
    CHECK(w.outcomes == std::vector<PictureOutcome>{PictureOutcome::Failed});
    w.load(kUrl);                                                  // waits for its turn
    CHECK_EQ(w.http->requests().size(), 3);
    pass(6000);
    CHECK_EQ(w.http->requests().size(), 4);

    // Wikimedia wants more time.
    World other;
    other.http->setAnswer([](const HttpRequest&) { return FakeHttp::text(429, ""); });
    other.load("https://upload.wikimedia.org/a.jpg");
    other.http->deliverAll();
    other.executor->runAll();
    other.executor->advance(Millis(4900));
    other.executor->runAll();
    CHECK_EQ(other.http->requests().size(), 1);
    other.executor->advance(Millis(100));
    other.executor->runAll();
    CHECK_EQ(other.http->requests().size(), 2);
    other.http->deliverAll();
    other.executor->runAll();
    other.cache.reset();                                           // while it waits
    other.executor->advance(Millis(20000));
    other.executor->runAll();
    CHECK_EQ(other.http->requests().size(), 2);
}
