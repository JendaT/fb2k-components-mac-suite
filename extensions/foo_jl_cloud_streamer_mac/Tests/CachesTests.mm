#import <Foundation/Foundation.h>
#include "../src/Integration/CloudParts.h"
#include "common/tests/Check.h"
#include <algorithm>
#include <arpa/inet.h>
#include <cstdlib>
#include <netinet/in.h>
#include <sys/socket.h>
#include <thread>
#include <unistd.h>

using namespace jl::cloud_streamer;

// The parts as the component makes them: the caches' folders, and pictures and ranges over the network.

// An empty home folder for this program alone, so that nothing touches the user's caches.
struct TemporaryHome {
    NSString* path;
    TemporaryHome() {
        std::string pattern = std::string(NSTemporaryDirectory().UTF8String) + "cloud-streamer-test.XXXXXX";
        path = @(mkdtemp(pattern.data()));
        setenv("CFFIXED_USER_HOME", path.UTF8String, 1);
        NSString* support = NSSearchPathForDirectoriesInDomains(NSApplicationSupportDirectory, NSUserDomainMask, YES).firstObject;
        if (![support.stringByStandardizingPath hasPrefix:path.stringByStandardizingPath]) {
            std::printf("the home folder can't be moved\n");
            std::_Exit(1);
        }
    }
    ~TemporaryHome() { [NSFileManager.defaultManager removeItemAtPath:path error:nil]; }
};
static TemporaryHome temporaryHome;

static bool spinUntil(const std::function<bool()>& done, double timeoutSeconds = 10) {
    NSDate* deadline = [NSDate dateWithTimeIntervalSinceNow:timeoutSeconds];
    while (!done()) {
        if (deadline.timeIntervalSinceNow <= 0) return false;
        CFRunLoopRunInMode(kCFRunLoopDefaultMode, 0.005, true);
    }
    return true;
}

struct Quiet final : jl::Log { void line(std::string_view) override {} };

static CloudStreamer& cloud() {
    static auto* const made = new CloudStreamer(macPlatform(jl::makeMemorySettings(), std::make_shared<Quiet>()));
    return *made;
}

static NSString* inHome(NSString* path) { return [temporaryHome.path stringByAppendingPathComponent:path]; }
static std::string contents(NSString* path) {
    return [NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:nil].UTF8String ?: "";
}

// It closes each connection.
struct Server {
    int listener = socket(AF_INET, SOCK_STREAM, 0), port = 0;
    std::mutex mutex;
    std::vector<std::string> asked;
    std::string last;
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
        { std::lock_guard<std::mutex> lock(mutex); last = request; }
        std::string head = "HTTP/1.1 200 OK\r\nContent-Type: image/png\r\n";
        const std::string body = "picture";
        if (path == "/missing") head = "HTTP/1.1 404 Not Found\r\nContent-Type: image/jpeg\r\n";
        if (path == "/moved") head = "HTTP/1.1 302 Found\r\nLocation: /one\r\n";
        if (path == "/range") head = "HTTP/1.1 206 Partial Content\r\nContent-Range: bytes 100-106/2000\r\nSet-Cookie: a=b\r\n";
        const std::string all = head + "Content-Length: " + std::to_string(body.size()) + "\r\nConnection: close\r\n\r\n" + body;
        send(s, all.data(), all.size(), 0);
        close(s);
    }
    int count(const std::string& path) {
        std::lock_guard<std::mutex> lock(mutex);
        return (int)std::count(asked.begin(), asked.end(), path);
    }
    bool sent(const std::string& line) {
        std::lock_guard<std::mutex> lock(mutex);
        return last.find("\r\n" + line) != std::string::npos;
    }
    std::string address(const std::string& path) const { return "http://127.0.0.1:" + std::to_string(port) + path; }
};
static Server& server = *new Server;

static ThumbnailResult fetched(const std::string& url) {
    ThumbnailResult out;
    bool there = false;
    cloud().thumbnails->fetchData(url, [&](const ThumbnailResult& r) { out = r; there = true; CHECK(NSThread.isMainThread); });
    CHECK(!there);
    CHECK(spinUntil([&] { return there; }));
    return out;
}

TEST(metadataFile) {
    NSString* file = inHome(@"Library/Application Support/foobar2000-v2/CloudStreamer/metadata_cache.json");
    cloud().metadata->initialize();
    CHECK_EQ(cloud().metadata->size(), 0);
    TrackInfo info;
    info.title = "Příklad";
    cloud().metadata->set("soundcloud://dj-one/a", info);
    cloud().metadata->flush();
    CHECK(contents(file).find("\"soundcloud:\\/\\/dj-one\\/a\" : {") != std::string::npos);
    CHECK_EQ(cloud().metadata->diskUsage(), contents(file).size());
    CHECK_EQ(cloud().metadata->get("soundcloud://dj-one/a")->title, "Příklad");
    info.title = "Later";
    cloud().metadata->set("soundcloud://dj-one/a", info);
    CHECK(spinUntil([&] { return contents(file).find("Later") != std::string::npos; }, 15));   // by itself, after five seconds
}

TEST(pictures) {
    NSString* folder = inHome(@"Library/Caches/com.foobar2000.CloudStreamer/thumbnails");
    cloud().thumbnails->initialize();
    CHECK([NSFileManager.defaultManager fileExistsAtPath:folder]);
    const std::string url = server.address("/one");
    int plain = 0;
    server.hold = true;
    cloud().thumbnails->fetch(url, [&](const ThumbnailResult& r) { ++plain; CHECK(r.success && !r.imageData && r.mimeType == "image/png"); });
    CHECK(spinUntil([&] { return server.count("/one") == 1; }));
    cloud().thumbnails->fetch(url, [&](const ThumbnailResult&) { ++plain; });
    server.hold = false;
    CHECK(spinUntil([&] { return plain == 2; }));
    CHECK_EQ(server.count("/one"), 1);
    CHECK_EQ(contents([folder stringByAppendingPathComponent:@(ThumbnailCache::fileNameFor(url).c_str())]), "picture");
    CHECK_EQ(cloud().thumbnails->diskUsage(), 7);

    const ThumbnailResult moved = fetched(server.address("/moved"));
    CHECK(moved.success && moved.imageData && moved.imageData->size() == 7);
    CHECK_EQ(cloud().thumbnails->getCachedPath(server.address("/moved")).value_or(""), moved.filePath);
    CHECK_EQ(fetched(server.address("/missing")).errorMessage, "The server answered 404");
    CHECK_EQ(fetched("http://127.0.0.1:1/x").errorMessage, "Could not connect to the server.");
    CHECK_EQ(cloud().thumbnails->entryCount(), 2);
}

TEST(ranges) {
    const auto fetched = [](const std::string& path) {
        const auto out = std::make_shared<RangeResponse>();
        const auto there = std::make_shared<std::atomic<bool>>(false);
        cloud().fetchRange(path, 100, 7, [out, there](const RangeResponse& r) { *out = r; *there = true; });
        CHECK(spinUntil([&] { return there->load(); }));
        return *out;
    };
    for (int turn = 0; turn < 2; ++turn) {                         // the second would bring the cookie back
        const RangeResponse r = fetched(server.address("/range"));
        CHECK(r.status == 206 && r.totalSize == 2000 && r.message.empty());
        CHECK(r.data && std::string(r.data->begin(), r.data->end()) == "picture");
        CHECK(server.sent("Range: bytes=100-106\r\n") && server.sent("Accept-Encoding: identity\r\n") && !server.sent("Cookie"));
    }
    CHECK_EQ(fetched("http://127.0.0.1:1/a").message, "Could not connect to the server.");
}

// What is searched for reaches yt-dlp in the form that NSTask gives it.
TEST(argumentsOfYtDlp) {
    const std::string search = "scsearch50:Bj\u00f6rk";
    std::string said;
    std::atomic<bool> there{false};
    const auto started = macPlatform(jl::makeMemorySettings(), std::make_shared<Quiet>()).processes;
    const auto run = started->start({.program = "/bin/echo", .arguments = {search}}, [&](jl::ProcessResult r) { said = r.output; there = true; });
    CHECK(run);
    CHECK(spinUntil([&] { return there.load(); }));

    NSTask* task = [[NSTask alloc] init];
    task.executableURL = [NSURL fileURLWithPath:@"/bin/echo"];
    task.arguments = @[ @(search.c_str()) ];
    NSPipe* pipe = [NSPipe pipe];
    task.standardOutput = pipe;
    CHECK([task launchAndReturnError:nil]);
    NSData* theirs = [pipe.fileHandleForReading readDataToEndOfFile];
    [task waitUntilExit];
    CHECK_EQ(said, std::string(static_cast<const char*>(theirs.bytes), theirs.length));
    CHECK_EQ(said, "scsearch50:Bjo\u0308rk\n");
}

TEST(noAnswerAfterShutdown) {
    int calls = 0;
    server.hold = true;
    cloud().thumbnails->fetch(server.address("/late"), [&](const ThumbnailResult&) { ++calls; });
    CHECK(spinUntil([&] { return server.count("/late") == 1; }));
    cloud().thumbnails->shutdown();
    server.hold = false;
    spinUntil([] { return false; }, 0.2);
    CHECK_EQ(calls, 0);
    cloud().metadata->shutdown();                                    // before the home folder goes
}
