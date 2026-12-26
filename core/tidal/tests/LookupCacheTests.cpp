// The cache of lookups as a JSON file, and records that are none. What a lookup does is in ../fb2k/tests/LookupScenarios.h.
#include "tidal/LookupCache.h"
#include "common/tests/Check.h"
#include "common/tests/Fakes.h"

using namespace jl;
using namespace jl::tidal;

namespace {

constexpr char kPath[] = "/profile/tidal_lookup_cache.json";

struct Kept {
    std::shared_ptr<MemoryFiles> files = std::make_shared<MemoryFiles>();
    std::shared_ptr<ManualClock> clock = std::make_shared<ManualClock>();  // 1728000000

    Kept() { files->addFolder("/profile"); }
    LookupCache open() { return LookupCache(jsonLookupCacheFile([] { return std::string(kPath); }, files), clock); }
};

}

TEST(overARestart) {
    Kept kept;
    {
        LookupCache cache = kept.open();
        CHECK(!cache.find("id:1"));
        CHECK(cache.takeChanges() == nullptr);
        cache.store("id:1", {.status = LookupStatus::Found, .match = LookupMatch::TrackId, .bpm = 123.456f, .key = "F#m", .trackId = "1"});
        cache.store("id:2", {.status = LookupStatus::NotFound});
        const auto write = cache.takeChanges();
        CHECK(write != nullptr);
        if (write) write();
        CHECK(cache.takeChanges() == nullptr);
    }
    LookupCache cache = kept.open();
    const auto facts = cache.find("id:1");
    CHECK(facts.has_value());
    if (facts) {
        CHECK(facts->status == LookupStatus::Found && facts->match == LookupMatch::TrackId);
        CHECK_EQ(facts->bpm, 123.456f);
        CHECK_EQ(facts->key, "F#m");
        CHECK_EQ(facts->trackId, "1");
    }
    CHECK(cache.find("id:2").has_value());
    kept.clock->sleep(std::chrono::days(30));
    CHECK(cache.find("id:2").has_value());
    kept.clock->sleep(std::chrono::seconds(1));
    CHECK(!cache.find("id:2"));
    CHECK(cache.find("id:1").has_value());
}

TEST(whatIsNoRecord) {
    Kept kept;
    kept.files->addFile(kPath, R"({"a":{"s":"1","m":1,"b":100},"b":{"s":1,"m":"by id","b":100,"k":"C","id":"5","t":1},"c":7,"d":{"s":4000000000},"e":{"s":1,"b":"x"}})");
    LookupCache cache = kept.open();
    CHECK(!cache.find("a"));
    CHECK(!cache.find("c"));
    CHECK(!cache.find("d"));
    const auto b = cache.find("b");
    CHECK(b && b->match == LookupMatch::None && b->bpm == 100.0f && b->trackId == "5");
    const auto e = cache.find("e");
    CHECK(e && e->bpm == 0.0f);
}

TEST(noPlaceForIt) {
    LookupCache cache({.path = []() -> Result<std::string> { return Error{ErrorKind::Failed, 0, "no profile"}; }, .read = nullptr, .write = nullptr},
                      std::make_shared<ManualClock>());
    CHECK(!cache.find("id:1"));
    cache.store("id:1", {.status = LookupStatus::Found});
    CHECK(cache.find("id:1").has_value());
    CHECK(cache.takeChanges() == nullptr);
}
