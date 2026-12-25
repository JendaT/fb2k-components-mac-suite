#include "cloud_streamer/MetadataCache.h"
#include <fstream>
#include <iterator>
#include <limits>
#include "cloud_streamer/tests/CacheTestSupport.h"

using namespace jl::cloud_streamer;
using jl::Json;

static const std::string kMix = "mixcloud://dj-one/summer-mix", kRiver = "soundcloud://dj-two/řeka", kVideo = "youtube://-bC_dE3fGh4";
static const std::string kFolder = "/home/CloudStreamer", kFile = kFolder + "/metadata_cache.json";

static std::string fixture() {
    std::ifstream in(JL_FIXTURES "/metadata_cache.json", std::ios::binary);
    return {std::istreambuf_iterator<char>(in), {}};
}

struct Setup {
    explicit Setup(std::optional<std::string> file = std::nullopt) { if (file) files->addFile(kFile, *file); }
    std::unique_ptr<MetadataCache> made() const { return std::make_unique<MetadataCache>(files, executor, clock, log, kFolder, jl::path::Style::Posix); }
    std::unique_ptr<MetadataCache> opened() const { auto cache = made(); cache->initialize(); return cache; }
    std::string text() const { return files->textAt(kFile).value_or(""); }
    Json saved() const { auto json = jl::parseJson(text()); return json ? json.value() : Json(); }
    Json entry(const std::string& key) const { const Json root = saved(); const Json* e = root.find("entries"); const Json* found = e ? e->find(key) : nullptr; return found ? *found : Json(); }
    double now() const { return jl::unixSeconds(clock->wall()); }

    std::shared_ptr<jl::ManualClock> clock = std::make_shared<jl::ManualClock>();
    std::shared_ptr<jl::ManualExecutor> executor = std::make_shared<jl::ManualExecutor>(clock);
    std::shared_ptr<jl::MemoryFiles> files = std::make_shared<jl::MemoryFiles>(clock);
    std::shared_ptr<Lines> log = std::make_shared<Lines>();
};
static Json json(std::string_view text) { return jl::parseJson(text).value(); }

TEST(readingSavesAfterFiveSeconds) {
    Setup s(fixture());
    const auto cache = s.opened();
    CHECK(s.log->has("MetadataCache initialized with 3 entries"));
    CHECK_EQ(cache->diskUsage(), fixture().size());
    CHECK(cache->get(kVideo).has_value());
    s.executor->advance(jl::Millis(3000));
    CHECK(cache->get(kMix).has_value());                           // doesn't put it off
    s.executor->advance(jl::Millis(1999));
    s.executor->runAll();
    CHECK_EQ(s.text(), fixture());
    s.executor->advance(jl::Millis(1));
    s.executor->runAll();
    CHECK(s.text() != fixture());
    CHECK_EQ(s.entry(kVideo).asObject()->size(), 3);
    CHECK(s.log->has("Metadata cache saved: 3 entries"));
}

TEST(everyChangeIsSavedAfterFiveSeconds) {
    TrackInfo info;
    info.title = "T";
    const auto savesInTime = [](Setup& s) {
        const std::string before = s.text();
        s.executor->runAll();
        s.executor->advance(jl::Millis(4999));
        s.executor->runAll();
        CHECK_EQ(s.text(), before);
        s.executor->advance(jl::Millis(1));
        s.executor->runAll();
        CHECK(s.text() != before);
    };
    {
        Setup s;
        const auto cache = s.opened();
        cache->set(kMix, info);
        savesInTime(s);
        CHECK_EQ(s.entry(kMix).stringOr("title"), "T");
        cache->setIfAbsent(kVideo, info);                          // and again after a save
        savesInTime(s);
        CHECK_EQ(s.entry(kVideo).stringOr("title"), "T");
    }
    {
        Setup s(fixture());
        const auto cache = s.opened();
        cache->setIfAbsent(kVideo, info);                          // only its time changes
        savesInTime(s);
        CHECK_EQ(s.entry(kVideo).stringOr("title"), "Only a title");
        CHECK_NEAR(s.entry(kVideo).find("lastAccess")->asDouble().value(), s.now(), 5.001);
    }
    Setup s(fixture());
    const auto cache = s.opened();
    cache->remove(kMix);
    savesInTime(s);
    CHECK_EQ(s.saved().find("entries")->asObject()->size(), 2);
}

TEST(readsAFile) {
    Setup s(fixture());
    const auto cache = s.opened();
    CHECK_EQ(cache->size(), 3);
    const auto mix = cache->get(kMix);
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

    const auto video = cache->get(kVideo);
    CHECK(video.has_value() && video->title == "Only a title" && video->service == CloudService::YouTube);
    CHECK(video->artist.empty() && video->duration == 0 && video->tags.empty() && video->chapters.empty());
    CHECK(!cache->get("soundcloud://dj-two/other").has_value());
    CHECK(!cache->get("").has_value());
    // The other way of writing the same letter is another address.
    CHECK(!cache->get("soundcloud://dj-two/r\u030Ceka").has_value());
}

TEST(rewritesAFile) {
    Setup s(fixture());
    const auto cache = s.opened();
    TrackInfo added;
    added.internalURL = "soundcloud://dj-one/new/one";
    added.title = "New \"one\"";
    added.artist = "Bad \xff";
    added.duration = 61.25;
    added.service = CloudService::SoundCloud;
    added.tags = {"Techno"};
    added.chapters = {{"C", "\xff", 1.5, 2.5}};
    added.streamURL = "https://cdn.example/secret";
    cache->set("soundcloud://dj-one/new", added);
    CHECK(cache->get(kRiver).has_value());
    cache->shutdown();

    const Json root = s.saved(), before = json(fixture());
    CHECK_EQ(root.intOr("version", 0), 1);
    CHECK_EQ(root.asObject()->size(), 2);
    const Json* entries = root.find("entries");
    CHECK_EQ(entries->asObject()->size(), 4);
    // Read: only its time has changed, and a key this version doesn't know is still there.
    Json river = s.entry(kRiver), oldRiver = *before.find("entries")->find(kRiver);
    CHECK_NEAR(river.find("lastAccess")->asDouble().value(), s.now(), 0.001);
    CHECK(*river.find("fromLaterVersion") == json(R"({"kept": true})"));
    river.erase("lastAccess");
    oldRiver.erase("lastAccess");
    CHECK(river == oldRiver);
    // Not read: exactly as it was.
    CHECK_EQ(s.entry(kMix).find("lastAccess")->asDouble().value(), 1764000000.123456);
    CHECK_EQ(s.entry(kMix).asObject()->size(), 14);
    CHECK(s.entry(kMix) == *before.find("entries")->find(kMix));
    CHECK_EQ(s.entry(kVideo).asObject()->size(), 2);

    Json one = s.entry("soundcloud://dj-one/new");
    CHECK_NEAR(one.find("lastAccess")->asDouble().value(), s.now(), 0.001);
    one.erase("lastAccess");
    // The artist isn't UTF-8 and is left out; a chapter's becomes empty.
    CHECK(one == json(R"({"internalURL": "soundcloud://dj-one/new/one", "webURL": "", "service": 2, "title": "New \"one\"",
        "album": "", "uploader": "", "description": "", "duration": 61.25, "thumbnailURL": "", "uploadDate": "",
        "tags": ["Techno"], "chapters": [{"title": "C", "artist": "", "start": 1.5, "end": 2.5}]})"));

    CHECK(s.text().find("\"version\" : 1") != std::string::npos);
    CHECK(s.text().find("\"https:\\/\\/soundcloud.com\\/dj-two\\/řeka\"") != std::string::npos);

    const auto again = s.opened();
    CHECK_EQ(again->size(), 4);
    const auto mix = again->get(kMix);
    CHECK(mix.has_value() && mix->duration == 3723.5 && mix->chapters.size() == 2);
    const auto read = again->get("soundcloud://dj-one/new");
    CHECK(read.has_value() && read->title == added.title && read->artist.empty() && read->duration == 61.25);
    CHECK(read->streamURL.empty());
}

TEST(anUntouchedFileIsRewrittenAsItWas) {
    Setup s(fixture());
    const auto cache = s.opened();
    cache->remove("soundcloud://dj-one/none");
    cache->flush();
    CHECK_EQ(s.text() + "\n", fixture());
}

TEST(otherVersionsAreTakenAsTheyAre) {
    for (const char* version : {"", "\"version\": 0,", "\"version\": 7,"}) {
        Setup s("{" + std::string(version) + R"("entries": {"youtube://-bC_dE3fGh4": {"title": "T"}}, "more": 1})");
        const auto cache = s.opened();
        CHECK_EQ(cache->size(), 1);
        cache->shutdown();
        CHECK(s.saved() == json(R"({"version": 1, "entries": {"youtube://-bC_dE3fGh4": {"title": "T"}}})"));
    }
}

TEST(unreadableFiles) {
    for (const char* text : {"", "not json", "[1]", R"({"version": 1})", R"({"version": 1, "entries": [1]})"}) {
        Setup s(text);
        const auto cache = s.opened();
        CHECK_EQ(cache->size(), 0);
        cache->shutdown();
        // Nothing was added, so the file stays.
        CHECK_EQ(s.text(), text);
    }
    Setup s;
    const auto cache = s.opened();
    CHECK(s.log->has("No existing metadata cache file"));
    CHECK_EQ(cache->size(), 0);
    CHECK_EQ(cache->diskUsage(), 0);
    cache->shutdown();
    CHECK(!s.files->exists(kFile));
}

TEST(setIfAbsentKeepsAFullerEntry) {
    Setup s(fixture());
    const auto cache = s.opened();
    TrackInfo less;
    less.title = "Less";
    cache->setIfAbsent(kMix, less);
    cache->setIfAbsent("soundcloud://dj-one/new", less);
    CHECK_EQ(cache->get(kMix)->title, "Summer Mix");
    CHECK_EQ(cache->get("soundcloud://dj-one/new")->title, "Less");
    cache->set(kMix, less);
    CHECK_EQ(cache->get(kMix)->title, "Less");
    CHECK(cache->get(kMix)->chapters.empty());
}

TEST(prunesTheOldest) {
    const auto file = [](int count) {
        std::string text = R"({"version": 1, "entries": {"k0": {"title": "no time"})";
        for (int i = 1; i < count; ++i) text += ",\"k" + std::to_string(i) + "\": {\"lastAccess\": " + std::to_string(1000000 - i) + "}";
        return text + "}}";
    };
    TrackInfo info;
    {
        Setup s(file(4999));
        const auto cache = s.opened();
        cache->set("new", info);
        CHECK_EQ(cache->size(), 5000);
    }
    Setup s(file(5002));
    const auto cache = s.opened();
    CHECK_EQ(cache->size(), 5002);                                 // loading alone removes nothing
    cache->set("new", info);
    CHECK_EQ(cache->size(), 4900);
    CHECK(s.log->has("Pruned 103 old metadata entries"));
    CHECK(!cache->get("k0").has_value() && cache->get("k1").has_value());   // without a time it counts as the oldest
    CHECK(cache->get("k4899").has_value() && !cache->get("k4900").has_value() && !cache->get("k5001").has_value());
    CHECK(cache->get("new").has_value());
}

TEST(clearSavesAtOnce) {
    Setup s(fixture());
    const auto cache = s.opened();
    cache->clear();
    CHECK_EQ(cache->size(), 0);
    CHECK(s.saved() == json(R"({"version": 1, "entries": {}})"));
}

TEST(aFailedSaveIsTriedAgain) {
    Setup s(fixture());
    const auto cache = s.opened();
    cache->remove(kMix);
    s.files->setFreeSpace(10);
    cache->flush();
    CHECK(s.log->has("Failed to write metadata cache file"));
    CHECK_EQ(s.text(), fixture());
    s.files->setFreeSpace(1000000);
    cache->flush();
    CHECK_EQ(s.saved().find("entries")->asObject()->size(), 2);
}

TEST(notReady) {
    Setup s;
    const auto cache = s.made();
    cache->set(kMix, {});
    CHECK(!cache->get(kMix).has_value());
    CHECK_EQ(cache->size(), 0);
    cache->initialize();
    cache->shutdown();
    CHECK(!cache->get(kMix).has_value());
    CHECK_EQ(cache->size(), 0);
}

TEST(goneWithASaveWaiting) {
    Setup s(fixture());
    s.opened()->remove(kMix);
    CHECK_EQ(s.saved().find("entries")->asObject()->size(), 2);    // saved on the way out
    const std::string text = s.text();
    s.executor->advance(jl::Millis(10000));
    s.executor->runAll();
    CHECK_EQ(s.text(), text);
}

TEST(oddTexts) {
    Setup s(R"({"version": "1", "entries": {"youtube://-bC_dE3fGh4": {"title": "A\u0000B", "artist": "\uFEFFC", "duration": true, "service": 3.9}}})");
    const std::string before = s.text();
    const auto cache = s.opened();
    cache->flush();
    CHECK_EQ(s.text(), before);                                    // a version as text counts
    const auto read = cache->get(kVideo);
    CHECK_EQ(read->title, "A");
    CHECK_EQ(read->artist, "C");
    CHECK_EQ(read->duration, 1.0);
    CHECK_EQ(read->service, CloudService::YouTube);
    TrackInfo info;
    info.title = std::string("A\0B", 3);
    info.artist = "\xEF\xBB\xBF" "C";
    info.album = "\xA9 A";
    info.tags = {"", "\xEF\xBB\xBF" "D"};
    cache->set("k", info);
    cache->flush();
    const Json saved = s.entry("k");
    CHECK(saved.stringOr("title") == "A" && saved.stringOr("artist") == "C" && *saved.find("tags") == json(R"(["", "D"])"));
    CHECK_EQ(saved.stringOr("album"), "\uFFFD A");
}

TEST(oddValuesInAFile) {
    // Numbers beyond 32 bits lose their upper part, text stops at the limit.
    Setup s("{\"version\": 4294967297, \"entries\": {\"a\": {\"service\": 4294967298, \"tags\": {}, \"chapters\": {}},"
            "\"b\": {\"service\": \"4294967298\"}, \"\xEF\xBB\xBF" "c\": {\"title\": \"first\"}, \"c\": {\"title\": \"second\"}}}");
    const std::string before = s.text();
    const auto cache = s.opened();
    cache->flush();
    CHECK_EQ(s.text(), before);                                    // the version counts as 1
    const auto a = cache->get("a");
    CHECK(a.has_value() && a->tags.empty() && a->chapters.empty());
    CHECK_EQ(static_cast<int>(a->service), 2);
    CHECK_EQ(static_cast<int>(cache->get("b")->service), 2147483647);
    CHECK_EQ(cache->size(), 3);                                    // a mark in front is no part of a key
    CHECK_EQ(cache->get("c")->title, "first");
}

TEST(aNumberThatIsNotFiniteIsSavedAsZero) {
    constexpr double endless = std::numeric_limits<double>::infinity();
    Setup s;
    TrackInfo info;
    info.title = "T";
    info.duration = endless;
    info.chapters = {{"C", "", -endless, std::numeric_limits<double>::quiet_NaN()}};
    s.opened()->set("k", info);
    const auto read = s.opened()->get("k");
    CHECK(read.has_value() && read->title == "T" && read->duration == 0);
    CHECK(read->chapters.size() == 1 && read->chapters[0].startTime == 0 && read->chapters[0].endTime == 0);
}

// Defects, kept as they are.
TEST(wrongDataRaises) {
    Setup s(R"({"version": 1, "entries": {"a": {"title": 5}, "b": {"duration": []}, "c": {"title": null}, "d": 5, "e": {"chapters": {"x": 1}}}})");
    const auto cache = s.opened();
    TrackInfo info;
    info.tags = {"\xff"};
    CHECK(raises([&] { cache->set("k", info); }));
    for (const char* key : {"a", "b", "c", "d", "e"}) CHECK(raises([&] { cache->get(key); }));
}
