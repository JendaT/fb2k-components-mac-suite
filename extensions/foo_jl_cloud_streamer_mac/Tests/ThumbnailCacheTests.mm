#include "CacheTestSupport.h"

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
