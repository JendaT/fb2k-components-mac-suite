#include "CacheTestSupport.h"
#include <algorithm>
#include <arpa/inet.h>
#include <netinet/in.h>
#include <sys/socket.h>
#include <thread>

using namespace cloud_streamer;

// The caches as the component makes them: their folders, and pictures over the network.

static NSString* inHome(NSString* path) { return [temporaryHome.path stringByAppendingPathComponent:path]; }
static std::string contents(NSString* path) {
    return [NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:nil].UTF8String ?: "";
}

// It closes each connection.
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
        std::string head = "HTTP/1.1 200 OK\r\nContent-Type: image/png\r\n";
        const std::string body = "picture";
        if (path == "/missing") head = "HTTP/1.1 404 Not Found\r\nContent-Type: image/jpeg\r\n";
        if (path == "/moved") head = "HTTP/1.1 302 Found\r\nLocation: /one\r\n";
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

static ThumbnailResult fetched(const std::string& url) {
    ThumbnailResult out;
    bool there = false;
    thumbnailCache().fetchData(url, [&](const ThumbnailResult& r) { out = r; there = true; CHECK(NSThread.isMainThread); });
    CHECK(!there);
    CHECK(spinUntil([&] { return there; }));
    return out;
}

TEST(metadataFile) {
    NSString* file = inHome(@"Library/Application Support/foobar2000-v2/CloudStreamer/metadata_cache.json");
    metadataCache().initialize();
    CHECK_EQ(metadataCache().size(), 0);
    TrackInfo info;
    info.title = "Příklad";
    metadataCache().set("soundcloud://dj-one/a", info);
    metadataCache().flush();
    CHECK(contents(file).find("\"soundcloud:\\/\\/dj-one\\/a\" : {") != std::string::npos);
    CHECK_EQ(metadataCache().diskUsage(), contents(file).size());
    CHECK_EQ(metadataCache().get("soundcloud://dj-one/a")->title, "Příklad");
    info.title = "Later";
    metadataCache().set("soundcloud://dj-one/a", info);
    CHECK(spinUntil([&] { return contents(file).find("Later") != std::string::npos; }, 15));   // by itself, after five seconds
}

TEST(pictures) {
    NSString* folder = inHome(@"Library/Caches/com.foobar2000.CloudStreamer/thumbnails");
    thumbnailCache().initialize();
    CHECK([NSFileManager.defaultManager fileExistsAtPath:folder]);
    const std::string url = server.address("/one");
    int plain = 0;
    server.hold = true;
    thumbnailCache().fetch(url, [&](const ThumbnailResult& r) { ++plain; CHECK(r.success && !r.imageData && r.mimeType == "image/png"); });
    CHECK(spinUntil([&] { return server.count("/one") == 1; }));
    thumbnailCache().fetch(url, [&](const ThumbnailResult&) { ++plain; });
    server.hold = false;
    CHECK(spinUntil([&] { return plain == 2; }));
    CHECK_EQ(server.count("/one"), 1);
    CHECK_EQ(contents([folder stringByAppendingPathComponent:@(ThumbnailCache::fileNameFor(url).c_str())]), "picture");
    CHECK_EQ(thumbnailCache().diskUsage(), 7);

    const ThumbnailResult moved = fetched(server.address("/moved"));
    CHECK(moved.success && moved.imageData && moved.imageData->size() == 7);
    CHECK_EQ(thumbnailCache().getCachedPath(server.address("/moved")).value_or(""), moved.filePath);
    CHECK_EQ(fetched(server.address("/missing")).errorMessage, "The server answered 404");
    CHECK_EQ(fetched("http://127.0.0.1:1/x").errorMessage, "Could not connect to the server.");
    CHECK_EQ(thumbnailCache().entryCount(), 2);
}

TEST(noAnswerAfterShutdown) {
    int calls = 0;
    server.hold = true;
    thumbnailCache().fetch(server.address("/late"), [&](const ThumbnailResult&) { ++calls; });
    CHECK(spinUntil([&] { return server.count("/late") == 1; }));
    thumbnailCache().shutdown();
    server.hold = false;
    spinUntil([] { return false; }, 0.2);
    CHECK_EQ(calls, 0);
    metadataCache().shutdown();                                    // before the home folder goes
}
