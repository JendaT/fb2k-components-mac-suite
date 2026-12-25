#include "CacheTestSupport.h"
#include <arpa/inet.h>
#include <netinet/in.h>
#include <sys/socket.h>
#include <thread>

using namespace cloud_streamer;

static NSString* folder() {
    return [temporaryHome.path stringByAppendingPathComponent:@"Library/Caches/com.foobar2000.CloudStreamer/thumbnails"];
}
static NSString* at(NSString* name) { return [folder() stringByAppendingPathComponent:name]; }
static bool exists(NSString* name) { return [NSFileManager.defaultManager fileExistsAtPath:at(name)]; }
static ThumbnailCache& opened() {
    [NSFileManager.defaultManager removeItemAtPath:folder() error:nil];
    auto* cache = new ThumbnailCache;
    cache->initialize();
    return *cache;
}
// Large ones take no room: they are holes.
static void put(NSString* name, unsigned long long size, double daysOld) {
    [[NSData data] writeToFile:at(name) atomically:NO];
    NSFileHandle* file = [NSFileHandle fileHandleForWritingAtPath:at(name)];
    [file truncateAtOffset:size error:nil];
    [file closeFile];
    [NSFileManager.defaultManager setAttributes:@{NSFileModificationDate: [NSDate dateWithTimeIntervalSinceNow:-daysOld * 86400]}
                                   ofItemAtPath:at(name) error:nil];
}
static void prune(ThumbnailCache& cache) {
    cache.prune();
    dispatch_sync(cache.m_queue, ^{});
}

TEST(fileNames) {
    ThumbnailCache& cache = opened();
    const auto name = [&](const std::string& url) { return std::string(cache.cacheFileNameForURL(url).UTF8String); };
    CHECK_EQ(name("https://img.example/one"), "676a5014e63986548f4197a99a61dcccd9534aa91878e7ce893dd3204f4e14b7.jpg");
    CHECK_EQ(name("https://img.example/one.JPG?x=.png"), "4b17791a45b91bc98dbaa0edbedaaa9791308cc31df23900cf44ee3b73e8bf0d.png");
    CHECK_EQ(name("https://img.example/ř.webp"), "cdfea69e9a54346d2d41a1af56541c986106252efd00464ef246774a30c57e81.webp");
    CHECK_EQ(name("https://img.example/a.GIF"), "6552deebcae39e45e46b9c4e7334a403dc433f37c8b795eb9d489201052ff351.gif");
    CHECK_EQ(name("https://img.example/\xff"), "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855.jpg");   // not UTF-8
    CHECK([cache.cachePathForURL("https://img.example/one").stringByStandardizingPath
        isEqual:at(@"676a5014e63986548f4197a99a61dcccd9534aa91878e7ce893dd3204f4e14b7.jpg").stringByStandardizingPath]);
}

TEST(ageOfAFile) {
    ThumbnailCache& cache = opened();
    const std::string url = "https://img.example/one";
    NSString* name = cache.cacheFileNameForURL(url);
    CHECK(!cache.getCachedPath(url).has_value());
    put(name, 3, 29.9);
    CHECK(cache.getCachedPath(url).has_value());
    put(name, 3, 30.1);
    CHECK(!cache.getCachedPath(url).has_value());
    CHECK(!exists(name));
    CHECK(!cache.getCachedPath("").has_value());
}

TEST(aFileThatIsThereAnswersAtOnce) {
    ThumbnailCache& cache = opened();
    const std::string url = "https://img.example/one";
    put(cache.cacheFileNameForURL(url), 3, 0);
    int calls = 0;
    cache.fetch(url, [&](const ThumbnailResult& r) { ++calls; CHECK(r.success && !r.filePath.empty() && r.imageData == nil); });
    CHECK_EQ(calls, 1);
    cache.fetchData(url, [&](const ThumbnailResult& r) { ++calls; CHECK(r.success && r.imageData.length == 3); });
    CHECK_EQ(calls, 2);
    cache.fetch("", [&](const ThumbnailResult& r) {
        ++calls;
        CHECK(!r.success);
        CHECK_EQ(r.errorMessage, "Cache not initialized or invalid URL");
    });
    CHECK_EQ(calls, 3);
}

TEST(anAddressThatIsNone) {
    ThumbnailCache& cache = opened();
    int calls = 0;
    cache.fetch("https://[img.example/one", [&](const ThumbnailResult& r) { ++calls; CHECK(!r.success && r.errorMessage == "Invalid URL"); });
    CHECK_EQ(calls, 0);
    CHECK(spinUntil([&] { return calls == 1; }));
}

// A server for one test after another. It closes each connection.
struct Server {
    int listener = socket(AF_INET, SOCK_STREAM, 0), port = 0;
    std::mutex mutex;
    std::vector<std::string> asked;
    std::atomic<bool> hold{false};

    Server() {
        sockaddr_in a{};
        a.sin_family = AF_INET;
        a.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
        bind(listener, (sockaddr*)&a, sizeof a);
        listen(listener, 16);
        socklen_t size = sizeof a;
        getsockname(listener, (sockaddr*)&a, &size);
        port = ntohs(a.sin_port);
        std::thread([this] {
            for (int s; (s = accept(listener, nullptr, nullptr)) >= 0;) std::thread([this, s] { answer(s); }).detach();
        }).detach();
    }
    void answer(int s) {
        const int on = 1;
        setsockopt(s, SOL_SOCKET, SO_NOSIGPIPE, &on, sizeof on);
        std::string request;
        char part[4096];
        while (request.find("\r\n\r\n") == std::string::npos) {
            const ssize_t n = recv(s, part, sizeof part, 0);
            if (n <= 0) { close(s); return; }
            request.append(part, (size_t)n);
        }
        const std::string path = request.substr(4, request.find(' ', 4) - 4);
        { std::lock_guard<std::mutex> lock(mutex); asked.push_back(path); }
        while (hold) usleep(1000);
        std::string head = "HTTP/1.1 200 OK\r\nContent-Type: image/png\r\n", body = "picture";
        if (path == "/untyped") head = "HTTP/1.1 200 OK\r\n";
        if (path == "/page") head = "HTTP/1.1 200 OK\r\nContent-Type: text/html\r\n";
        if (path == "/missing") head = "HTTP/1.1 404 Not Found\r\nContent-Type: image/jpeg\r\n";
        if (path == "/moved") head = "HTTP/1.1 302 Found\r\nLocation: /one\r\n";
        if (path == "/empty") body = "";
        const std::string all = head + "Content-Length: " + std::to_string(body.size()) + "\r\nConnection: close\r\n\r\n" + body;
        send(s, all.data(), all.size(), 0);
        close(s);
    }
    int count(const std::string& path) {
        std::lock_guard<std::mutex> lock(mutex);
        return (int)std::count(asked.begin(), asked.end(), path);
    }
    std::string address(const std::string& path) const { return "http://127.0.0.1:" + std::to_string(port) + path; }
};
static Server& server = *new Server;

static ThumbnailResult fetched(ThumbnailCache& cache, const std::string& url) {
    ThumbnailResult out;
    bool there = false;
    cache.fetch(url, [&](const ThumbnailResult& r) { out = r; there = true; CHECK(NSThread.isMainThread); });
    CHECK(!there);                                                 // a download never answers inside the call
    CHECK(spinUntil([&] { return there; }));
    return out;
}

TEST(downloadsOnceForAll) {
    ThumbnailCache& cache = opened();
    const std::string url = server.address("/one");
    int plain = 0, withData = 0;
    server.hold = true;
    cache.fetch(url, [&](const ThumbnailResult& r) { ++plain; CHECK(r.success && r.imageData == nil && r.mimeType == "image/png"); });
    CHECK(spinUntil([&] { return server.count("/one") == 1; }));
    cache.fetchData(url, [&](const ThumbnailResult& r) {
        ++withData;
        CHECK(r.success && [r.imageData isEqual:[@"picture" dataUsingEncoding:NSUTF8StringEncoding]]);
        CHECK_EQ(r.filePath, std::string(cache.cachePathForURL(url).UTF8String));
    });
    server.hold = false;
    CHECK(spinUntil([&] { return plain == 1 && withData == 1; }));
    CHECK_EQ(server.count("/one"), 1);
    CHECK([[NSData dataWithContentsOfFile:cache.cachePathForURL(url)] isEqual:[@"picture" dataUsingEncoding:NSUTF8StringEncoding]]);
    cache.fetch(url, [&](const ThumbnailResult& r) { ++plain; CHECK(r.success && r.mimeType.empty()); });
    CHECK_EQ(plain, 2);                                            // from the disk, inside the call
    CHECK_EQ(server.count("/one"), 1);
}

TEST(whatCountsAsAPicture) {
    ThumbnailCache& cache = opened();
    CHECK(fetched(cache, server.address("/untyped")).success);
    CHECK(fetched(cache, server.address("/empty")).success);
    const ThumbnailResult moved = fetched(cache, server.address("/moved"));
    CHECK(moved.success && moved.filePath == cache.cachePathForURL(server.address("/moved")).UTF8String);
    CHECK_EQ(cache.entryCount(), 3);

    ThumbnailResult r = fetched(cache, server.address("/page"));
    CHECK(!r.success && r.filePath.empty());
    CHECK_EQ(r.errorMessage, "Response is not an image");
    r = fetched(cache, server.address("/missing"));
    CHECK(!r.success);
    CHECK_EQ(r.errorMessage, "The server answered 404");
    r = fetched(cache, "http://127.0.0.1:1/x");
    CHECK(!r.success);
    CHECK_EQ(r.errorMessage, "Could not connect to the server.");
    CHECK_EQ(cache.entryCount(), 3);
    // A failure isn't remembered.
    fetched(cache, server.address("/missing"));
    CHECK_EQ(server.count("/missing"), 2);
}

TEST(noAnswerAfterShutdown) {
    ThumbnailCache& cache = opened();
    int calls = 0;
    server.hold = true;
    cache.fetch(server.address("/late"), [&](const ThumbnailResult&) { ++calls; });
    CHECK(spinUntil([&] { return server.count("/late") == 1; }));
    cache.shutdown();
    server.hold = false;
    spinUntil([] { return false; }, 0.2);
    CHECK_EQ(calls, 0);
    CHECK(!exists(cache.cacheFileNameForURL(server.address("/late"))));
}

TEST(pruning) {
    constexpr unsigned long long mb = 1024 * 1024;
    ThumbnailCache& cache = opened();
    // Exactly the limit is allowed, and what is too old goes whatever the size.
    put(@"a", 60 * mb, 3); put(@"b", 40 * mb, 2); put(@"old", 1, 31);
    prune(cache);
    CHECK(exists(@"a") && exists(@"b") && !exists(@"old"));
    // Over it, the oldest go until 80 MB are left.
    put(@"c", 1, 1);
    prune(cache);
    CHECK(!exists(@"a") && exists(@"b") && exists(@"c"));
    CHECK_EQ(cache.entryCount(), 2);
    CHECK_EQ(cache.diskUsage(), 40 * mb + 1);

    cache.clear();
    dispatch_sync(cache.m_queue, ^{});
    CHECK_EQ(cache.entryCount(), 0);
    put(@"a", 10 * mb, 5); put(@"b", 11 * mb, 4); put(@"c", 40 * mb, 3); put(@"d", 40 * mb, 2);
    prune(cache);
    CHECK(!exists(@"a") && !exists(@"b") && exists(@"c") && exists(@"d"));
    CHECK_EQ(cache.diskUsage(), 80 * mb);
}

TEST(afterShutdown) {
    ThumbnailCache& cache = opened();
    put(@"a", 5, 0);
    cache.shutdown();
    CHECK_EQ(cache.entryCount(), 0);
    CHECK_EQ(cache.diskUsage(), 0);
    CHECK(!cache.getCachedPath("https://img.example/one").has_value());
}
