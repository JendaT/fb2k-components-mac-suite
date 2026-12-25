//
//  ChartItemTests.cpp
//  foo_jl_scrobble_mac
//
//  Parsing of chart entries and the choice of an image
//

#include "scrobble/ChartItem.h"

#include "common/tests/Check.h"

using namespace jl;
using namespace jl::scrobble;

static Json json(std::string_view text) {
    Result<Json> r = parseJson(text);
    CHECK(static_cast<bool>(r));
    return r ? r.value() : Json();
}
static std::string best(std::string_view images) {
    const Json list = json(images);
    return bestImageUrl(&list);
}

// user.getTopAlbums shape
TEST(full) {
    const auto a = chartItemFrom(json(R"({"name":"In Rainbows","artist":{"name":"Radiohead"},"playcount":"137",
        "@attr":{"rank":"2"},"url":"https://www.last.fm/music/Radiohead/In+Rainbows","mbid":"abc-123",
        "image":[{"size":"small","#text":"https://img/s.png"},{"size":"extralarge","#text":"https://img/xl.png"}]})"));
    CHECK(a.has_value());
    if (!a) return;
    CHECK_EQ(a->name, "In Rainbows");
    CHECK_EQ(a->artist, "Radiohead");
    CHECK_EQ(a->playcount, 137);
    CHECK_EQ(a->rank, 2);
    CHECK_EQ(a->musicBrainzId.value_or("none"), "abc-123");
    CHECK_EQ(a->imageUrl, "https://img/xl.png");
    CHECK_EQ(a->pageUrl, "https://www.last.fm/music/Radiohead/In+Rainbows");
    CHECK(!a->albumName);
}

TEST(variants) {
    const auto a = chartItemFrom(json(R"({"name":"Album","artist":"Artist","playcount":42,"@attr":{"rank":7},
        "album":{"#text":"Parent Album"},"mbid":""})"));
    CHECK(a.has_value());
    if (!a) return;
    CHECK_EQ(a->artist, "Artist");
    CHECK_EQ(a->playcount, 42);
    CHECK_EQ(a->rank, 7);
    CHECK_EQ(a->albumName.value_or("none"), "Parent Album");
    CHECK(!a->musicBrainzId);
    CHECK_EQ(a->imageUrl, "");
}

TEST(refused) {
    CHECK(!chartItemFrom(json(R"({"artist":"A"})")));
    CHECK(!chartItemFrom(json(R"({"name":""})")));
    CHECK(!chartItemFrom(json(R"({"name":7})")));
    CHECK(!chartItemFrom(json("[]")));
    CHECK(!chartItemFrom(Json()));
}

// Values of a type Last.fm shouldn't send
TEST(odd_types) {
    const auto a = chartItemFrom(json(R"({"name":"N","artist":{"name":null},"playcount":null,"@attr":{"rank":[]},
        "album":{"#text":3},"image":{"size":"large"},"url":4,"mbid":5})"));
    CHECK(a.has_value());
    if (!a) return;
    CHECK_EQ(a->artist, "");
    CHECK_EQ(a->playcount, 0);
    CHECK_EQ(a->rank, 0);
    CHECK_EQ(a->imageUrl, "");
    CHECK_EQ(a->pageUrl, "");
    CHECK(!a->albumName && !a->musicBrainzId);
}

TEST(best_image) {
    CHECK_EQ(best(R"([{"size":"small","#text":"https://img/s.png"},{"size":"medium","#text":"https://img/m.png"}])"),
             "https://img/m.png");
    CHECK_EQ(best(R"([{"size":"extralarge","#text":""},{"size":"large","#text":"https://img/l.png"}])"), "https://img/l.png");
    CHECK_EQ(best(R"([{"size":null,"#text":"https://img/n.png"},{"#text":"https://img/o.png"},5])"), "");
    CHECK_EQ(best("[]"), "");
    CHECK_EQ(best(R"({"size":"large","#text":"https://img/l.png"})"), "");
    CHECK_EQ(bestImageUrl(nullptr), "");
}

// The placeholder ends the search: no smaller image is taken instead
TEST(placeholder) {
    CHECK_EQ(best(R"([{"size":"extralarge","#text":"https://lastfm.freetls.fastly.net/i/u/300x300/2a96cbd8b46e442fc41c2b86b821562f.png"},
        {"size":"large","#text":"https://img/l.png"}])"), "");
}
