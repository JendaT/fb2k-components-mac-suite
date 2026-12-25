#include "CacheTestSupport.h"

using namespace cloud_streamer;

static const std::string kMix = "mixcloud://dj-one/summer-mix", kRiver = "soundcloud://dj-two/řeka", kVideo = "youtube://-bC_dE3fGh4";

static NSString* cacheFile() {
    return [temporaryHome.path stringByAppendingPathComponent:
        @"Library/Application Support/foobar2000-v2/CloudStreamer/metadata_cache.json"];
}
static void writeFile(NSString* text) {
    [NSFileManager.defaultManager createDirectoryAtPath:cacheFile().stringByDeletingLastPathComponent
                            withIntermediateDirectories:YES attributes:nil error:nil];
    [text writeToFile:cacheFile() atomically:YES encoding:NSUTF8StringEncoding error:nil];
}
static void useFixture() {
    writeFile([NSString stringWithContentsOfFile:@(JL_FIXTURES "/metadata_cache.json") encoding:NSUTF8StringEncoding error:nil]);
}
static NSDictionary* savedFile() {
    NSData* data = [NSData dataWithContentsOfFile:cacheFile()];
    return data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
}
// Never freed: a delayed save may still refer to it.
static MetadataCache& opened() {
    auto* cache = new MetadataCache;
    cache->initialize();
    return *cache;
}

// First: the other tests leave caches behind that save later.
TEST(readingSavesAfterFiveSeconds) {
    useFixture();
    NSString* before = [NSString stringWithContentsOfFile:cacheFile() encoding:NSUTF8StringEncoding error:nil];
    MetadataCache& cache = opened();
    CHECK_EQ(cache.diskUsage(), [before lengthOfBytesUsingEncoding:NSUTF8StringEncoding]);
    CHECK(cache.get(kVideo).has_value());
    const auto isSame = [&] { return [[NSString stringWithContentsOfFile:cacheFile() encoding:NSUTF8StringEncoding error:nil] isEqual:before]; };
    spinUntil([] { return false; }, 2);
    CHECK(isSame());
    CHECK(spinUntil([&] { return !isSame(); }, 10));
    CHECK(savedFile()[@"entries"][@"youtube://-bC_dE3fGh4"][@"lastAccess"] != nil);
}

TEST(readsAFile) {
    useFixture();
    MetadataCache& cache = opened();
    CHECK_EQ(cache.size(), 3);
    const auto mix = cache.get(kMix);
    CHECK(mix.has_value());
    CHECK_EQ(mix->internalURL, kMix);
    CHECK_EQ(mix->webURL, "https://www.mixcloud.com/dj-one/summer-mix/");
    CHECK_EQ(mix->service, CloudService::Mixcloud);
    CHECK_EQ(mix->title, "Summer Mix");
    CHECK_EQ(mix->artist, "DJ One");
    CHECK_EQ(mix->uploader, "DJ One");
    CHECK_EQ(mix->description, "Line one\nline \"two\"");
    CHECK_EQ(mix->duration, 3723.5);
    CHECK_EQ(mix->thumbnailURL, "https://img.example/one.jpg");
    CHECK_EQ(mix->uploadDate, "20260115");
    CHECK(mix->tags == std::vector<std::string>{"House", "Příklad"});
    CHECK_EQ(mix->chapters.size(), 2);
    CHECK_EQ(mix->chapters[0].title, "Opener");
    CHECK_EQ(mix->chapters[0].artist, "Artist A");
    CHECK_EQ(mix->chapters[0].endTime, 90.5);
    CHECK_EQ(mix->chapters[1].startTime, 90.5);
    CHECK_EQ(mix->chapters[1].artist, "");

    const auto video = cache.get(kVideo);
    CHECK(video.has_value() && video->title == "Only a title" && video->service == CloudService::YouTube);
    CHECK(video->artist.empty() && video->duration == 0 && video->tags.empty() && video->chapters.empty());
    CHECK(!cache.get("soundcloud://dj-two/other").has_value());
    CHECK(!cache.get("").has_value());
    // The other way of writing the same letter is another address.
    CHECK(!cache.get("soundcloud://dj-two/r\u030Ceka").has_value());
}

TEST(rewritesAFile) {
    useFixture();
    MetadataCache& cache = opened();
    TrackInfo added;
    added.internalURL = "soundcloud://dj-one/new/one";
    added.title = "New \"one\"";
    added.artist = "Bad \xff";
    added.duration = 61.25;
    added.service = CloudService::SoundCloud;
    added.tags = {"Techno"};
    added.chapters = {{"C", "\xff", 1.5, 2.5}};
    added.streamURL = "https://cdn.example/secret";
    cache.set("soundcloud://dj-one/new", added);
    CHECK(cache.get(kRiver).has_value());
    const double now = NSDate.date.timeIntervalSince1970;
    cache.shutdown();

    NSDictionary* root = savedFile();
    CHECK([root[@"version"] isEqual:@1]);
    CHECK_EQ(root.count, 2);
    NSDictionary* entries = root[@"entries"];
    CHECK_EQ(entries.count, 4);
    // Read: only its time has changed, and a key this version doesn't know is still there.
    NSMutableDictionary* river = [entries[@(kRiver.c_str())] mutableCopy];
    CHECK_NEAR([river[@"lastAccess"] doubleValue], now, 5);
    CHECK([river[@"fromLaterVersion"] isEqual:@{@"kept": @YES}]);
    // Not read: exactly as it was.
    CHECK_EQ([entries[@(kMix.c_str())][@"lastAccess"] doubleValue], 1764000000.123456);
    CHECK_EQ([entries[@(kMix.c_str())] count], 14);
    CHECK_EQ([entries[@(kVideo.c_str())] count], 2);

    NSMutableDictionary* one = [entries[@"soundcloud://dj-one/new"] mutableCopy];
    CHECK_NEAR([one[@"lastAccess"] doubleValue], now, 5);
    [one removeObjectForKey:@"lastAccess"];
    NSDictionary* expected = @{
        @"internalURL": @"soundcloud://dj-one/new/one", @"webURL": @"", @"service": @2, @"title": @"New \"one\"",
        // The artist isn't UTF-8 and is left out; a chapter's becomes empty.
        @"album": @"", @"uploader": @"", @"description": @"", @"duration": @61.25, @"thumbnailURL": @"", @"uploadDate": @"",
        @"tags": @[@"Techno"], @"chapters": @[@{@"title": @"C", @"artist": @"", @"start": @1.5, @"end": @2.5}]};
    CHECK([one isEqual:expected]);

    NSString* text = [NSString stringWithContentsOfFile:cacheFile() encoding:NSUTF8StringEncoding error:nil];
    CHECK([text containsString:@"\"version\" : 1"]);
    CHECK([text containsString:@"\"https:\\/\\/soundcloud.com\\/dj-two\\/řeka\""]);

    MetadataCache& again = opened();
    CHECK_EQ(again.size(), 4);
    const auto mix = again.get(kMix);
    CHECK(mix.has_value() && mix->duration == 3723.5 && mix->chapters.size() == 2);
    const auto read = again.get("soundcloud://dj-one/new");
    CHECK(read.has_value() && read->title == added.title && read->artist.empty() && read->duration == 61.25);
    CHECK(read->streamURL.empty());
}

TEST(otherVersionsAreTakenAsTheyAre) {
    for (NSString* version in @[@"", @"\"version\": 0,", @"\"version\": 7,"]) {
        writeFile([NSString stringWithFormat:@"{%@\"entries\": {\"youtube://-bC_dE3fGh4\": {\"title\": \"T\"}}, \"more\": 1}", version]);
        MetadataCache& cache = opened();
        CHECK_EQ(cache.size(), 1);
        cache.shutdown();
        NSDictionary* root = savedFile();
        CHECK([root isEqual:(@{@"version": @1, @"entries": @{@"youtube://-bC_dE3fGh4": @{@"title": @"T"}}})]);
    }
}

TEST(unreadableFiles) {
    for (NSString* text in @[@"", @"not json", @"[1]", @"{\"version\": 1}", @"{\"version\": 1, \"entries\": [1]}"]) {
        writeFile(text);
        MetadataCache& cache = opened();
        CHECK_EQ(cache.size(), 0);
        cache.shutdown();
        // Nothing was added, so the file stays.
        CHECK([[NSString stringWithContentsOfFile:cacheFile() encoding:NSUTF8StringEncoding error:nil] isEqual:text]);
    }
    [NSFileManager.defaultManager removeItemAtPath:cacheFile() error:nil];
    MetadataCache& cache = opened();
    CHECK_EQ(cache.size(), 0);
    cache.shutdown();
    CHECK(savedFile() == nil);
}

TEST(setIfAbsentKeepsAFullerEntry) {
    useFixture();
    MetadataCache& cache = opened();
    TrackInfo less;
    less.title = "Less";
    cache.setIfAbsent(kMix, less);
    cache.setIfAbsent("soundcloud://dj-one/new", less);
    CHECK_EQ(cache.get(kMix)->title, "Summer Mix");
    CHECK_EQ(cache.get("soundcloud://dj-one/new")->title, "Less");
    cache.set(kMix, less);
    CHECK_EQ(cache.get(kMix)->title, "Less");
    CHECK(cache.get(kMix)->chapters.empty());
}

TEST(prunesTheOldest) {
    auto* cache = new MetadataCache;
    const auto fill = [&](int count) {
        [cache->m_cache removeAllObjects];
        for (int i = 0; i < count; ++i) cache->m_cache[[NSString stringWithFormat:@"k%d", i]] = @{@"lastAccess": @(1000000 - i)};
    };
    fill(5000);
    cache->pruneIfNeeded();
    CHECK_EQ(cache->m_cache.count, 5000);
    fill(5003);
    cache->m_cache[@"k0"] = @{};                                   // without a time it counts as the oldest
    cache->pruneIfNeeded();
    CHECK_EQ(cache->m_cache.count, 4900);
    CHECK(cache->m_cache[@"k0"] == nil && cache->m_cache[@"k1"] != nil);
    CHECK(cache->m_cache[@"k4900"] != nil && cache->m_cache[@"k4901"] == nil && cache->m_cache[@"k5002"] == nil);
}

TEST(clearSavesAtOnce) {
    useFixture();
    MetadataCache& cache = opened();
    cache.clear();
    CHECK_EQ(cache.size(), 0);
    CHECK([savedFile() isEqual:(@{@"version": @1, @"entries": @{}})]);
}

TEST(notReady) {
    auto* cache = new MetadataCache;
    cache->set(kMix, {});
    CHECK(!cache->get(kMix).has_value());
    CHECK_EQ(cache->size(), 0);
    cache->initialize();
    cache->shutdown();
    CHECK(!cache->get(kMix).has_value());
    CHECK_EQ(cache->size(), 0);
}

TEST(oddTexts) {
    writeFile(@"{\"version\": \"1\", \"entries\": {\"youtube://-bC_dE3fGh4\": {\"title\": \"A\\u0000B\", \"artist\": \"\\uFEFFC\", "
              @"\"duration\": true, \"service\": 3.9}}}");
    MetadataCache& cache = opened();
    CHECK(!cache.m_dirty);                                         // a version as text counts
    const auto read = cache.get(kVideo);
    CHECK_EQ(read->title, "A");
    CHECK_EQ(read->artist, "C");
    CHECK_EQ(read->duration, 1.0);
    CHECK_EQ(read->service, CloudService::YouTube);
    TrackInfo info;
    info.title = std::string("A\0B", 3);
    info.artist = "\xEF\xBB\xBF" "C";
    info.tags = {"", "\xEF\xBB\xBF" "D"};
    NSDictionary* dict = cache.trackInfoToDict(info);
    CHECK([dict[@"title"] isEqual:@"A"] && [dict[@"artist"] isEqual:@"C"] && [dict[@"tags"] isEqual:(@[@"", @"D"])]);
}

// Defects, kept as they are.
TEST(wrongDataRaises) {
    auto* cache = new MetadataCache;
    TrackInfo info;
    info.tags = {"\xff"};
    CHECK(raises([&] { cache->trackInfoToDict(info); }));
    CHECK(raises([&] { cache->dictToTrackInfo(@{@"title": @5}); }));
    CHECK(raises([&] { cache->dictToTrackInfo(@{@"duration": @[]}); }));
    CHECK(raises([&] { cache->dictToTrackInfo(@{@"title": NSNull.null}); }));
}
