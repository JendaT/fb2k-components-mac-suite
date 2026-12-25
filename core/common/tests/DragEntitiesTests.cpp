#include "common/DragEntities.h"
#include "common/Path.h"
#include "common/tests/Check.h"

using namespace jl;
using namespace jl::drag;

namespace {
Json parsed(std::string_view s) { return parseJson(s).value(); }
std::string shownDrop(const std::vector<DragItem>& items, std::size_t cap = kMaxEntities) {
    const std::optional<OrderedDrop> drop = readEntities(items, cap);
    if (!drop) return "none";
    std::string out;
    for (std::size_t i = 0; i < drop->locations.size(); i++) out += drop->locations[i] + "#" + std::to_string(drop->subsongs[i]) + " ";
    return out + (drop->allLocal ? "local " : "") + "-" + std::to_string(drop->rejected);
}
// An entity's text, with more keys after the ones it has to have
std::string entity(int ord, const std::string& more, const char* dragId = "D") {
    return "{\"v\":1,\"drag\":\"" + std::string(dragId) + "\",\"ord\":" + std::to_string(ord) + ",\"src\":\"\",\"kind\":\"track\"" + more + "}";
}
std::string at(const char* location, const char* more = "") { return ",\"loc\":\"" + std::string(location) + "\"" + more; }
std::string one(const std::string& list, std::size_t cap = kMaxEntities) { return shownDrop({{parsed("[" + list + "]"), {}}}, cap); }
}

TEST(writing) {
    Entity track{"src", "track", "7", "tidal://track/7", 0, 0, std::nullopt};
    Entity album{"src", "album", std::nullopt, std::nullopt, 0, 1, std::vector<Content>{{"file:///a", 2}}};
    Entity bare{"", "", std::nullopt, std::nullopt, 3, 2, std::nullopt};
    const Json list = entitiesJson(1, "D", {track, album, bare});
    CHECK_EQ(writeJson(list, {.escapeSlashes = false}),
             "[{\"v\":1,\"drag\":\"D\",\"ord\":0,\"src\":\"src\",\"kind\":\"track\",\"id\":\"7\",\"loc\":\"tidal://track/7\",\"sub\":0},"
             "{\"v\":1,\"drag\":\"D\",\"ord\":1,\"src\":\"src\",\"kind\":\"album\",\"locs\":[{\"loc\":\"file:///a\",\"sub\":2}]},"
             "{\"v\":1,\"drag\":\"D\",\"ord\":2,\"src\":\"\",\"kind\":\"\",\"sub\":3}]");
    CHECK_EQ(shownDrop({{list, {}}}), "tidal://track/7#0 file:///a#2 -1");
    CHECK_EQ(newDragId().size(), 36);
    CHECK(newDragId() != newDragId());
}

TEST(orderAndDuplicates) {
    CHECK_EQ(shownDrop({}), "none");
    CHECK_EQ(shownDrop({{std::nullopt, {}}}), "none");
    CHECK_EQ(shownDrop({{Json(), {}}}), "-1");                                      // offered, not readable
    CHECK_EQ(one(""), "-0");
    CHECK_EQ(one(entity(2, at("file:///c")) + "," + entity(0, at("file:///a", ",\"sub\":4")) + "," + entity(2, at("file:///x"))),
             "file:///a#4 file:///c#0 local -0");
    CHECK_EQ(one(entity(0, at("file:///a")) + "," + entity(1, at("file:///b"), "E")), "file:///a#0 local -1");
    const std::string locs = ",\"locs\":[{\"loc\":\"mac-volume://v/1\"},{\"loc\":\"ftp://x\"},3,{\"loc\":\"file:///2\",\"sub\":-1}]";
    CHECK_EQ(one(entity(0, at("file:///unused") + locs) + "," + entity(1, at("https://x"))), "mac-volume://v/1#0 https://x#0 -3");
}

TEST(itemUrls) {
    int asked = 0;
    const auto url = [&](std::string s) { return std::function<std::string()>([&asked, s] { asked++; return s; }); };
    const Json two = parsed("[" + entity(0, "") + "," + entity(1, "") + "]");
    const bool windows = path::kNative == path::Style::Windows;
    const std::string local = windows ? "file://C:\\a b#0 " : "file:///a b#0 ";
    CHECK_EQ(shownDrop({{two, url(windows ? "file:///C:/a%20b/" : "file:///a%20b/")}}), local + local + "local -0");
    CHECK_EQ(asked, 1);
    CHECK_EQ(shownDrop({{two, url("http://x/%20")}}), "http://x/%20#0 http://x/%20#0 -0");
    CHECK_EQ(shownDrop({{two, url("")}}), "-2");
    CHECK_EQ(shownDrop({{two, {}}}), "-2");
    asked = 0;
    CHECK_EQ(shownDrop({{parsed("[" + entity(0, at("file:///a")) + "]"), url("file:///b")}}), "file:///a#0 local -0");
    CHECK_EQ(asked, 0);
}

TEST(shapes) {
    CHECK_EQ(one(entity(0, at("file:///a", ",\"sub\":4294967295"))), "file:///a#4294967295 local -0");
    CHECK_EQ(one(entity(0, at("file:///a", ",\"sub\":2.0,\"new\":[[1]]"))), "file:///a#2 local -0");
    CHECK_EQ(one(entity(0, at("file:///a", ",\"sub\":true"))), "file:///a#1 local -0");  // NSNumber's reading
    for (const char* more : {",\"sub\":4294967296", ",\"sub\":-1", ",\"sub\":0.5", ",\"sub\":\"1\"", ",\"sub\":null", ",\"id\":1",
                             ",\"locs\":{}", ",\"x\":null", ",\"x\":[[[1]]]"}) {
        CHECK_EQ(one(entity(0, at("file:///a", more))), "-1");
    }
    for (const char* bad : {"1", "[]", "{}", "{\"v\":0,\"drag\":\"D\",\"ord\":0,\"src\":\"\",\"kind\":\"\"}",
                            "{\"v\":1,\"drag\":\"D\",\"ord\":9223372036854775808,\"src\":\"\",\"kind\":\"\"}",
                            "{\"v\":1,\"drag\":\"D\",\"ord\":-1,\"src\":\"\",\"kind\":\"\"}",
                            "{\"v\":1,\"drag\":1,\"ord\":0,\"src\":\"\",\"kind\":\"\"}", "{\"v\":1,\"drag\":\"D\",\"ord\":0,\"kind\":\"\"}"}) {
        CHECK_EQ(one(bad), "-1");
    }
    for (const char* refused : {"", "file://", "FILE:///a", "ftp://a", "/a", "tidal:/a"}) CHECK(!isAllowedLocation(refused));
    CHECK(isAllowedLocation("soundcloud://x") && !isLocalLocation("soundcloud://x") && isLocalLocation("mac-volume://x"));
}

TEST(overTheCap) {
    const std::string three = entity(0, at("file:///a")) + "," + entity(1, at("file:///b")) + "," + entity(2, at("file:///c"));
    CHECK_EQ(one(three, 3), "file:///a#0 file:///b#0 file:///c#0 local -0");
    CHECK_EQ(one(three, 2), "-3");
    CHECK_EQ(shownDrop({{Json(), {}}, {parsed("[" + three + "]"), {}}}, 2), "-4");
    const std::string locs = ",\"locs\":[{\"loc\":\"file:///1\"},{\"loc\":\"file:///2\"}]";
    CHECK_EQ(one(entity(0, at("file:///a")) + "," + entity(1, locs), 2), "-2");       // once expanded
    CHECK_EQ(one(entity(0, locs) + "," + entity(1, at("file:///a")), 2), "-2");       // the container alone fills it
    CHECK_EQ(one(entity(0, locs) + "," + entity(1, at("file:///a")), 3), "file:///1#0 file:///2#0 file:///a#0 local -0");
    // One entity's array over the cap costs that entity, not the drag.
    CHECK_EQ(one(entity(0, at("file:///a", ",\"x\":[1,2,3]")) + "," + entity(1, at("file:///b")), 2), "file:///b#0 local -1");
    CHECK_EQ(one(entity(0, at("file:///a", ",\"x\":[1,2]")) + "," + entity(1, at("file:///b")), 2), "file:///a#0 file:///b#0 local -0");
}

TEST(damagedText) {
    const std::string text = writeJson(entitiesJson(1, "D", {{"s", "album", "1", std::nullopt, 0, 0, std::vector<Content>{{"file:///a", 1}, {"tidal://b", 0}}},
                                                            {"s", "track", std::nullopt, "file:///c", 5, 1, std::nullopt}}));
    std::uint32_t seed = 7;
    for (int round = 0; round < 5000; round++) {
        std::string damaged = text;
        for (int i = 0; i <= round % 3; i++) {
            seed = seed * 1664525u + 1013904223u;
            damaged[(seed >> 8) % damaged.size()] = "0-9\"{}[],:.a"[(seed >> 24) % 12];
        }
        const Result<Json> read = parseJson(damaged);
        if (!read) continue;
        const std::optional<OrderedDrop> drop = readEntities({{read.value(), {}}});
        CHECK(drop && drop->locations.size() <= 3 && drop->locations.size() == drop->subsongs.size());
    }
}
