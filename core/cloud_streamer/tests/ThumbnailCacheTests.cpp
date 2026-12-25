#include "cloud_streamer/ThumbnailCache.h"
#include "cloud_streamer/tests/CacheTestSupport.h"

using namespace jl::cloud_streamer;
using jl::Error;
using jl::ErrorKind;
using jl::HttpRequest;
using jl::HttpResponse;
using jl::Result;

static const std::string kFolder = "/caches/thumbnails", kOne = "https://img.example/one";
static const auto name = ThumbnailCache::fileNameFor;

static std::string textOfData(const jl::SharedBytes& data) { return data ? std::string(data->begin(), data->end()) : "(none)"; }

struct Setup {
    Setup() { cache->initialize(); }
    static std::string at(const std::string& file) { return kFolder + "/" + file; }
    bool exists(const std::string& file) const { return files->exists(at(file)); }
    // Only told to be that large.
    void put(const std::string& file, uint64_t size, double daysOld) const {
        files->addFile(at(file), "abc");
        const jl::WallTime modified = jl::fromUnixSeconds(jl::unixSeconds(clock->wall()) - daysOld * 86400);
        files->setInfo(at(file), [&](jl::FileInfo& info) { info.size = size; info.modified = modified; });
    }
    void prune() const { cache->prune(); executor->runAll(); }
    void answer(int status, std::optional<std::string> type, std::string body = "picture") const {
        http->setAnswer([=](const HttpRequest&) {
            HttpResponse r = jl::FakeHttp::text(status, body);
            if (type) r.headers = {{"content-type", *type}};
            return r;
        });
    }
    void deliver() const { executor->runAll(); http->deliverAll(); executor->runAll(); }
    ThumbnailResult fetched(const std::string& url) const {
        ThumbnailResult out;
        bool there = false;
        cache->fetch(url, [&](const ThumbnailResult& r) { out = r; there = true; CHECK(executor->onMain()); });
        CHECK(!there);                                             // a download never answers inside the call
        deliver();
        CHECK(there);
        return out;
    }

    std::shared_ptr<jl::ManualClock> clock = std::make_shared<jl::ManualClock>();
    std::shared_ptr<jl::ManualExecutor> executor = std::make_shared<jl::ManualExecutor>(clock);
    std::shared_ptr<jl::MemoryFiles> files = std::make_shared<jl::MemoryFiles>(clock);
    std::shared_ptr<jl::FakeHttp> http = std::make_shared<jl::FakeHttp>();
    std::shared_ptr<Lines> log = std::make_shared<Lines>();
    std::shared_ptr<ThumbnailCache> cache = std::make_shared<ThumbnailCache>(files, http, executor, clock, log, kFolder, jl::path::Style::Posix);
};

TEST(fileNames) {
    CHECK_EQ(name(kOne), "676a5014e63986548f4197a99a61dcccd9534aa91878e7ce893dd3204f4e14b7.jpg");
    CHECK_EQ(name("https://img.example/one.JPG?x=.png"), "4b17791a45b91bc98dbaa0edbedaaa9791308cc31df23900cf44ee3b73e8bf0d.png");
    CHECK_EQ(name("https://img.example/ř.webp"), "cdfea69e9a54346d2d41a1af56541c986106252efd00464ef246774a30c57e81.webp");
    CHECK_EQ(name("https://img.example/a.GIF"), "6552deebcae39e45e46b9c4e7334a403dc433f37c8b795eb9d489201052ff351.gif");
    CHECK_EQ(name("https://img.example/\xff"), "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855.jpg");   // not UTF-8
    Setup s;
    s.put(name(kOne), 3, 0);
    CHECK_EQ(s.cache->getCachedPath(kOne).value_or(""), Setup::at("676a5014e63986548f4197a99a61dcccd9534aa91878e7ce893dd3204f4e14b7.jpg"));
}

TEST(ageOfAFile) {
    Setup s;
    CHECK(!s.cache->getCachedPath(kOne).has_value());
    s.put(name(kOne), 3, 29.9);
    CHECK(s.cache->getCachedPath(kOne).has_value());
    s.put(name(kOne), 3, 30.1);
    CHECK(!s.cache->getCachedPath(kOne).has_value());
    CHECK(!s.exists(name(kOne)));
    CHECK(!s.cache->getCachedPath("").has_value());
}

TEST(aFileThatIsThereAnswersAtOnce) {
    Setup s;
    s.put(name(kOne), 3, 0);
    int calls = 0;
    s.cache->fetch(kOne, [&](const ThumbnailResult& r) { ++calls; CHECK(r.success && !r.filePath.empty() && !r.imageData); });
    CHECK_EQ(calls, 1);
    s.cache->fetchData(kOne, [&](const ThumbnailResult& r) { ++calls; CHECK(r.success && textOfData(r.imageData) == "abc"); });
    CHECK_EQ(calls, 2);
    s.cache->fetch("", [&](const ThumbnailResult& r) {
        ++calls;
        CHECK(!r.success);
        CHECK_EQ(r.errorMessage, "Cache not initialized or invalid URL");
    });
    CHECK_EQ(calls, 3);
    s.deliver();
    CHECK(s.http->requests().empty());
}

TEST(anAddressThatIsNone) {
    Setup s;
    for (const char* url : {"https://[img.example/one", "https://img.example/\xff"}) {
        const ThumbnailResult r = s.fetched(url);
        CHECK(!r.success && r.errorMessage == "Invalid URL");
    }
    CHECK(s.http->requests().empty());
}

TEST(theClientItWants) {
    const jl::HttpClientOptions options = ThumbnailCache::httpOptions();
    CHECK(options.cookies && options.diskCache && options.userAgent.empty());
}

TEST(downloadsOnceForAll) {
    Setup s;
    s.answer(200, "image/png");
    int plain = 0, withData = 0;
    s.cache->fetch(kOne, [&](const ThumbnailResult& r) { ++plain; CHECK(r.success && !r.imageData && r.mimeType == "image/png"); });
    s.executor->runAll();
    CHECK_EQ(s.http->waiting(), 1);
    s.cache->fetchData(kOne, [&](const ThumbnailResult& r) {
        ++withData;
        CHECK(r.success && textOfData(r.imageData) == "picture");
        CHECK_EQ(r.filePath, Setup::at(name(kOne)));
    });
    s.deliver();
    CHECK(plain == 1 && withData == 1);
    const auto requests = s.http->requests();
    CHECK_EQ(requests.size(), 1);
    CHECK(requests[0].url == kOne && requests[0].idleTimeout == std::chrono::seconds(30) && requests[0].totalTimeout == std::chrono::seconds(60));
    CHECK_EQ(s.files->textAt(Setup::at(name(kOne))).value_or(""), "picture");
    s.cache->fetch(kOne, [&](const ThumbnailResult& r) { ++plain; CHECK(r.success && r.mimeType.empty()); });
    CHECK_EQ(plain, 2);                                            // from the disk, inside the call
    CHECK_EQ(s.http->requests().size(), 1);
}

TEST(whatCountsAsAPicture) {
    Setup s;
    s.answer(200, std::nullopt);
    CHECK(s.fetched("https://img.example/untyped").success);
    s.answer(200, "image/png", "");
    CHECK(s.fetched("https://img.example/empty").success);
    CHECK_EQ(s.cache->entryCount(), 2);

    s.answer(200, "text/html");
    ThumbnailResult r = s.fetched("https://img.example/page");
    CHECK(!r.success && r.filePath.empty());
    CHECK_EQ(r.errorMessage, "Response is not an image");
    s.answer(404, "image/jpeg");
    r = s.fetched("https://img.example/missing");
    CHECK(!r.success);
    CHECK_EQ(r.errorMessage, "The server answered 404");
    for (const int status : {201, 206, 304}) {                     // only 200 will do
        s.answer(status, "image/jpeg");
        r = s.fetched("https://img.example/other");
        CHECK(!r.success);
        CHECK_EQ(r.errorMessage, "The server answered " + std::to_string(status));
    }
    s.http->setAnswer([](const HttpRequest& q) { return Result<HttpResponse>(Error{ErrorKind::Unreachable, -1004, q.url + ": Could not connect to the server."}); });
    r = s.fetched("https://img.example/ř");
    CHECK(!r.success);
    CHECK_EQ(r.errorMessage, "Could not connect to the server.");
    s.http->setAnswer([](const HttpRequest& q) { return Result<HttpResponse>(Error{ErrorKind::Timeout, 0, q.url}); });
    CHECK_EQ(s.fetched(kOne).errorMessage, "The request timed out.");
    CHECK_EQ(s.cache->entryCount(), 2);
    // A failure isn't remembered.
    const size_t before = s.http->requests().size();
    s.fetched(kOne);
    CHECK_EQ(s.http->requests().size(), before + 1);

    s.answer(200, "image/png");
    s.files->setFreeSpace(1);
    CHECK_EQ(s.fetched(kOne).errorMessage, "Failed to write cache file");
}

TEST(noAnswerAfterShutdown) {
    Setup s;
    s.answer(200, "image/png");
    int calls = 0;
    s.cache->fetch(kOne, [&](const ThumbnailResult&) { ++calls; });
    s.executor->runAll();
    CHECK_EQ(s.http->waiting(), 1);
    s.cache->shutdown();
    s.deliver();
    CHECK_EQ(calls, 0);
    CHECK(!s.exists(name(kOne)));
}

TEST(anAnswerAfterTheCacheIsGone) {
    Setup s;
    s.answer(200, "image/png");
    int calls = 0;
    s.cache->fetch(kOne, [&](const ThumbnailResult&) { ++calls; });
    s.executor->runAll();
    s.cache.reset();
    s.deliver();
    CHECK_EQ(calls, 0);
}

TEST(pruning) {
    constexpr uint64_t mb = 1024 * 1024;
    Setup s;
    // Exactly the limit is allowed, and what is too old goes whatever the size.
    s.put("a", 60 * mb, 3); s.put("b", 40 * mb, 2); s.put("old", 1, 31);
    s.prune();
    CHECK(s.exists("a") && s.exists("b") && !s.exists("old"));
    // Over it, the oldest go until 80 MB are left.
    s.put("c", 1, 1);
    s.prune();
    CHECK(!s.exists("a") && s.exists("b") && s.exists("c"));
    CHECK_EQ(s.cache->entryCount(), 2);
    CHECK_EQ(s.cache->diskUsage(), 40 * mb + 1);

    s.cache->clear();
    s.executor->runAll();
    CHECK_EQ(s.cache->entryCount(), 0);
    s.put("a", 10 * mb, 5); s.put("b", 11 * mb, 4); s.put("c", 40 * mb, 3); s.put("d", 40 * mb, 2);
    s.prune();
    CHECK(!s.exists("a") && !s.exists("b") && s.exists("c") && s.exists("d"));
    CHECK_EQ(s.cache->diskUsage(), 80 * mb);

    s.cache->clear();
    s.executor->runAll();
    // 86 MB are still too many.
    s.put("a", 15 * mb, 5); s.put("b", 6 * mb, 4); s.put("c", 40 * mb, 3); s.put("d", 40 * mb, 2);
    s.prune();
    CHECK(!s.exists("a") && !s.exists("b") && s.exists("c") && s.exists("d"));
}

TEST(removing) {
    Setup s;
    s.put(name(kOne), 3, 0);
    s.cache->remove("https://img.example/other");
    CHECK(s.exists(name(kOne)));
    s.cache->remove(kOne);
    CHECK(!s.exists(name(kOne)));
}

TEST(afterShutdown) {
    Setup s;
    s.put("a", 5, 0);
    s.cache->shutdown();
    CHECK_EQ(s.cache->entryCount(), 0);
    CHECK_EQ(s.cache->diskUsage(), 0);
    CHECK(!s.cache->getCachedPath(kOne).has_value());
}
