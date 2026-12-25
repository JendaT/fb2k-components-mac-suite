#include "biography/ApiConstants.h"
#include "biography/CacheKeys.h"
#include "biography/ImageReplies.h"
#include "biography/LastFmReply.h"
#include "biography/MusicBrainzReply.h"
#include "biography/NameMatching.h"
#include "biography/WikipediaReply.h"
#include "common/Text.h"
#include "common/Url.h"
#include "Recorded.h"
#include <algorithm>
using namespace jl;
using namespace jl::biography;

// ---- On record

TEST(recorded_names_and_keys) {
    const auto cases = recorded("names.json");
    CHECK(cases.size() >= 88);
    for (const Json& c : cases) {
        const std::string what = c.stringOr("what");
        const Json& in = *c.find("in");
        Json got = Json::object();
        if (what == "match") got = Json::boolean(nameMatches(in.stringOr("returned"), in.stringOr("requested")));
        else if (what == "artistKey") {
            got.set("lower", Json::string(text::lower(in.stringOr("name"))));
            got.set("key", Json::string(galleryFileName(in.stringOr("name"))));
        } else if (what == "imageKey") {
            if (const auto url = url::cleanLikeNSURL(in.stringOr("url"))) {
                got.set("url", Json::string(*url));
                got.set("thumb", Json::string(imageFileName(*url, true)));
                got.set("full", Json::string(imageFileName(*url, false)));
            } else got = Json();
        } else if (what == "best") {
            Json results = Json::array();
            for (const Json& name : *in.find("names")->asArray()) {
                Json one = Json::object();
                one.set("name", name);
                results.push(name.isNull() ? Json() : one);
            }
            const Json* best = bestMatch(results, in.stringOr("requested"), "name");
            got = best ? Json::integer(best - results.asArray()->data()) : Json();
        }
        same(got, *c.find("out"), what + " " + writeJson(in), __LINE__);
    }
}

TEST(recorded_cleaning) {
    const auto cases = recorded("cleaning.json");
    CHECK(cases.size() >= 41);
    for (const Json& c : cases) {
        const Json& in = *c.find("in");
        const Json& out = *c.find("out");
        std::string s = in.stringOr("text", in.stringOr("before"));
        for (std::int64_t n = in.intOr("count", 0); n > 0; --n) s += in.stringOr("unit");
        s += in.stringOr("after");
        const std::string got = cleanBiographyText(s);
        if (out.asString()) { CHECK_EQ(got, *out.asString()); continue; }
        // Where the cut went through a character of two units, NSString kept half of it. It is left out here.
        const bool halved = !out.find("hasUtf8")->asBool().value();
        CHECK_EQ(text::utf16Length(got), out.intOr("utf16Length", 0) - (halved ? 1 : 0));
        CHECK(got.starts_with(out.stringOr("start")));
    }
}

// ---- Names

TEST(names_that_match) {
    CHECK(nameMatches("Muse", "Muse"));
    CHECK(nameMatches("MUSE", "muse"));
    CHECK(nameMatches("The Beatles (Remastered)", "The Beatles"));
    CHECK(nameMatches("Beatles", "The Beatles remaster edition"));
    CHECK(nameMatches("ABBA Gold", "ABBA"));
    CHECK(!nameMatches("AC/DC Live", "AC"));
    CHECK(nameMatches("The Who", "Who"));
    CHECK(nameMatches("A Perfect Circle", "Perfect Circle"));
    CHECK(nameMatches("An Cafe", "Cafe"));
    CHECK(!nameMatches("Metallica", "Megadeth"));
    CHECK(!nameMatches("", "Muse"));
    CHECK(!nameMatches("Muse", ""));
}

static std::int64_t best(std::string_view results, std::string_view requested) {   // -1: none
    const Json all = json(results);
    const Json* found = bestMatch(all, requested, "name");
    return found ? found - all.asArray()->data() : -1;
}

TEST(best_of_the_results) {
    CHECK_EQ(best(R"([{"name": "Museum Mouth"}, {"name": "Muse"}, {"name": "Something Else"}])", "muse"), 1);
    CHECK_EQ(best(R"([{"name": "Museum Mouth"}, {"name": "Something Else"}])", "museum"), 0);
    CHECK_EQ(best(R"([{"name": "Something Else"}, {"name": "Museum Mouth"}])", "museum"), -1);
    CHECK_EQ(best(R"([{"name": "ABBA Gold Hits"}])", "abc"), -1);
    CHECK_EQ(best(R"([{"name": "Xyz"}])", "abc"), -1);
    CHECK_EQ(best(R"([{"name": "ACDC Tribute"}])", "AC"), -1);
    CHECK_EQ(best("[]", "muse"), -1);
    CHECK_EQ(best(R"(["not an object", {"name": "Muse"}])", "Muse"), 1);
    CHECK_EQ(best(R"([{"name": null}])", "muse"), -1);
    CHECK_EQ(best(R"({"name": "muse"})", "muse"), -1);
}

// ---- Keys. The hashes are those of shasum -a 256.

TEST(file_names) {
    const std::string thumb = imageFileName("https://example.com/image.jpg", true), full = imageFileName("https://example.com/image.jpg", false);
    CHECK_EQ(full, "e5db82b5bf63d49d80c5533616892d3386f43955369520986d67653c700fc53c_full");
    CHECK_EQ(thumb, "e5db82b5bf63d49d80c5533616892d3386f43955369520986d67653c700fc53c_thumb");
    CHECK(imageFileName("https://example.com/other.jpg", false) != full);
    CHECK_EQ(galleryFileName("Muse"), "4016c3db3bc3c731a4148022f43ebd6d4422b77976763135b9d9afcb9b71b2c1_gallery");
    CHECK_EQ(galleryFileName("  MUSE \n"), galleryFileName("Muse"));
    CHECK(galleryFileName("Muze") != galleryFileName("Muse"));
}

// ---- Images

TEST(images_of_audiodb) {
    using enum ArtistImageType;
    const auto images = audioDbImages(json(R"({"strArtist": "Muse", "strArtistFanart": "http://adb/fanart1.jpg", "strArtistFanart2": "http://adb/fanart2.jpg",
        "strArtistFanart3": null, "strArtistFanart4": "", "strArtistThumb": "http://adb/thumb.jpg", "strArtistLogo": "http://adb/logo.png",
        "strArtistWideThumb": "http://adb/wide.jpg", "strArtistBanner": "http://adb/banner.jpg", "strArtistCutout": "http://adb/cutout.png",
        "strArtistClearart": "http://adb/clear.png"})"));
    const std::pair<const char*, ArtistImageType> expected[] = {
        {"http://adb/fanart1.jpg", Background}, {"http://adb/fanart2.jpg", Background}, {"http://adb/thumb.jpg", Thumbnail}, {"http://adb/logo.png", Logo},
        {"http://adb/wide.jpg", Thumbnail}, {"http://adb/banner.jpg", Banner}, {"http://adb/cutout.png", Thumbnail}, {"http://adb/clear.png", Logo}};
    CHECK_EQ(images.size(), std::size(expected));
    for (std::size_t i = 0; i < std::min(images.size(), std::size(expected)); ++i) {
        CHECK_EQ(images[i].url, expected[i].first);
        CHECK_EQ(images[i].type, expected[i].second);
        CHECK_EQ(images[i].source, BiographySource::AudioDb);
        CHECK(images[i].thumbnailUrl == (images[i].type == Background ? std::optional(images[i].url + "/preview") : std::nullopt));
    }
    CHECK(audioDbImages(json("{}")).empty());
    CHECK(audioDbImages(json(R"({"strArtistThumb": 123})")).empty());
}

TEST(images_of_fanarttv) {
    using enum ArtistImageType;
    const auto images = fanartTvImages(json(R"({
        "artistbackground": [{"url": "http://ftv/bg1.jpg", "likes": "12"}, {"url": "http://ftv/bg2.jpg", "likes": 5}, "not an object", {"url": 123}, {"nourl": "x"}],
        "artistthumb": [{"url": "http://ftv/thumb.jpg"}], "hdmusiclogo": [{"url": "http://ftv/hdlogo.png"}], "musiclogo": [{"url": "http://ftv/logo.png"}],
        "musicbanner": [{"url": "http://ftv/banner.jpg"}], "unrelated": [{"url": "http://ftv/nope.jpg"}]})"));
    const struct { const char* url; ArtistImageType type; int likes; } expected[] = {
        {"http://ftv/bg1.jpg", Background, 12}, {"http://ftv/bg2.jpg", Background, 5}, {"http://ftv/thumb.jpg", Thumbnail, 0},
        {"http://ftv/hdlogo.png", Logo, 0}, {"http://ftv/logo.png", Logo, 0}, {"http://ftv/banner.jpg", Banner, 0}};
    CHECK_EQ(images.size(), std::size(expected));
    for (std::size_t i = 0; i < std::min(images.size(), std::size(expected)); ++i) {
        CHECK_EQ(images[i].url, expected[i].url);
        CHECK_EQ(images[i].type, expected[i].type);
        CHECK_EQ(images[i].likes, expected[i].likes);
        CHECK_EQ(images[i].source, BiographySource::FanartTv);
        CHECK(!images[i].thumbnailUrl);
    }
    CHECK(fanartTvImages(json(R"({"artistbackground": "zzz"})")).empty());
}

TEST(image_of_deezer) {
    auto image = deezerImage(json(R"({"picture_xl": "http://dz/xl.jpg", "picture_big": "http://dz/big.jpg", "picture_medium": "http://dz/med.jpg"})"));
    CHECK(image && image->url == "http://dz/xl.jpg" && image->thumbnailUrl == "http://dz/big.jpg");
    CHECK(image && image->source == BiographySource::Deezer && image->type == ArtistImageType::Thumbnail);
    CHECK(image && image->originalSize == Size(1000, 1000));
    image = deezerImage(json(R"({"picture_medium": "http://dz/med.jpg"})"));
    CHECK(image && image->url == "http://dz/med.jpg" && image->thumbnailUrl == "http://dz/med.jpg");
    CHECK(!deezerImage(json(R"({"picture_xl": "https://cdn-images.dzcdn.net/images/artist/d41d8cd98f00b204e9800998ecf8427e/1000x1000.jpg"})")));
    CHECK(!deezerImage(json("{}")));
    CHECK(!deezerImage(json(R"({"picture_xl": 42})")));
    image = deezerImage(json(R"({"picture_xl": "", "picture_big": "", "picture_medium": "http://dz/med.jpg"})"));
    CHECK(image && image->url == "http://dz/med.jpg" && image->thumbnailUrl == "http://dz/med.jpg");
    image = deezerImage(json(R"({"picture_xl": "http://dz/xl.jpg", "picture_big": "", "picture_medium": "http://dz/med.jpg"})"));
    CHECK(image && image->url == "http://dz/xl.jpg" && image->thumbnailUrl == "http://dz/med.jpg");
    CHECK(!deezerImage(json(R"({"picture_xl": "", "picture_big": "", "picture_medium": ""})")));
}

// ---- Last.fm

TEST(cleaning) {
    CHECK_EQ(cleanBiographyText(""), "");
    CHECK_EQ(cleanBiographyText("Hello <b>world</b>"), "Hello world");
    // Decoded before the tags go: no script comes through.
    CHECK_EQ(cleanBiographyText("safe &lt;script&gt;alert(1)&lt;/script&gt; text"), "safe alert(1) text");
    CHECK_EQ(cleanBiographyText("Simon &amp; Garfunkel"), "Simon & Garfunkel");
    CHECK_EQ(cleanBiographyText("&quot;quoted&quot; &#39;single&#39;&nbsp;end"), "\"quoted\" 'single' end");
    CHECK_EQ(cleanBiographyText("Great band. <a href=\"x\">Read more on Last.fm</a>"), "Great band.");
    CHECK_EQ(cleanBiographyText("Bio text read MORE on last.FM"), "Bio text");
    CHECK_EQ(cleanBiographyText("Read more on Last.fm. Really. Read more on Last.fm"), "Read more on Last.fm. Really.");
    CHECK_EQ(cleanBiographyText("Read more on Last.fm"), "");
    CHECK_EQ(cleanBiographyText("a <> b < c"), "a <> b < c");
    CHECK_EQ(cleanBiographyText("  \n padded \n  "), "padded");
    CHECK_EQ(cleanBiographyText(std::string(60000, 'a')).size(), 50000);
}

static Biography lastFm(std::string_view artist, std::string_view askedFor) {
    auto b = readLastFmArtist(json(artist), askedFor, WallTime(std::chrono::days(20000)));
    CHECK(b);
    return b.value_or(Biography());
}

TEST(artist_of_lastfm) {
    Biography b = lastFm(R"({"name": "Radiohead", "mbid": "a74b1b7f-71a5-4011-9441-d0b5e4122711",
        "bio": {"content": "Radiohead are an <b>English</b> rock band. Read more on Last.fm", "summary": "English rock band."},
        "tags": {"tag": [{"name": "alternative"}, {"name": "rock"}]},
        "image": [{"#text": "http://img/small.png", "size": "small"}, {"#text": "http://img/mega.png", "size": "mega"}],
        "stats": {"listeners": "5000000", "playcount": "300000000"},
        "similar": {"artist": [{"name": "Friend", "mbid": "b74b1b7f-71a5-4011-9441-d0b5e4122712", "image": [{"size": "medium", "#text": "http://img/friend.png"}]}]}})", "radio head");
    CHECK_EQ(b.artistName, "Radiohead");
    CHECK(b.mbid == "a74b1b7f-71a5-4011-9441-d0b5e4122711");
    CHECK(b.biography == "Radiohead are an English rock band.");
    CHECK(b.summary == "English rock band.");
    CHECK(b.language == "en");
    CHECK(b.tags == std::vector<std::string>({"alternative", "rock"}));
    CHECK(b.imageUrl == "http://img/mega.png");
    CHECK_EQ(b.imageSource, BiographySource::LastFm);
    CHECK_EQ(b.source, BiographySource::LastFm);
    CHECK_EQ(b.listeners, 5000000);
    CHECK_EQ(b.playcount, 300000000);
    CHECK(b.fetchedAt == WallTime(std::chrono::days(20000)));
    CHECK(b.similar && b.similar->size() == 1);
    CHECK(b.similar && b.similar->front().name == "Friend");
    CHECK(b.similar && b.similar->front().thumbnailUrl == "http://img/friend.png");
    CHECK(b.similar && b.similar->front().mbid == "b74b1b7f-71a5-4011-9441-d0b5e4122712");

    b = lastFm(R"({"name": "", "mbid": ""})", "Fallback");
    CHECK_EQ(b.artistName, "Fallback");
    CHECK(!b.mbid);
    b = lastFm("{}", "Fallback");
    CHECK_EQ(b.artistName, "Fallback");

    b = lastFm(R"({"name": "X", "tags": "not an object", "similar": ["not an object"], "image": "not an array"})", "X");
    CHECK(!b.tags);
    CHECK(!b.similar);
    CHECK(!b.imageUrl);
    b = lastFm(R"({"name": "X", "tags": {"tag": [{"name": null}, 5, {"name": "rock"}]}})", "X");
    CHECK(b.tags == std::vector<std::string>({"rock"}));
    CHECK(!lastFm(R"({"image": [{"#text": ""}, {"#text": ""}]})", "X").imageUrl);
    b = lastFm(R"({"image": [{"#text": "https://lastfm.freetls.fastly.net/i/u/2a96cbd8b46e442fc41c2b86b821562f.png"}]})", "X");
    CHECK(!b.imageUrl);
    CHECK_EQ(b.imageSource, BiographySource::Unknown);
}

// Each of these stopped the program.
TEST(wrong_types_from_lastfm_are_refused) {
    for (const std::string_view artist : {R"("text")", R"({"name": 5})", R"({"mbid": null})", R"({"bio": "text"})", R"({"bio": {"content": 5}})", R"({"stats": []})",
                                          R"({"stats": {"listeners": null}})", R"({"image": ["text"]})", R"({"image": [{"#text": 5}]})",
                                          R"({"similar": {"artist": ["text"]}})", R"({"similar": {"artist": [{"name": 5}]}})"})
        CHECK(!readLastFmArtist(parseJson(artist, {.allowFragment = true}).value(), "X", WallTime()));
}

// ---- MusicBrainz

constexpr const char* kId = "a74b1b7f-71a5-4011-9441-d0b5e4122711";

TEST(ids) {
    CHECK(isMusicBrainzId(kId));
    CHECK(isMusicBrainzId("A74B1B7F-71A5-4011-9441-D0B5E4122711"));
    CHECK(!isMusicBrainzId(""));
    CHECK(!isMusicBrainzId("not-a-uuid"));
    CHECK(!isMusicBrainzId("a74b1b7f-71a5-4011-9441-d0b5e412271"));
    CHECK(!isMusicBrainzId("a74b1b7f-71a5-4011-9441-d0b5e4122711/../x"));
    for (const char* end : {"\n", "\r\n", "\xE2\x80\xA8", " "}) CHECK(!isMusicBrainzId(std::string(kId) + end));
}

static std::optional<std::string> search(const std::string& artists, std::string_view name = "Radiohead") { return bestMusicBrainzId(json(artists), name); }

TEST(search_of_musicbrainz) {
    CHECK(search(R"({"artists": [{"id": "a74b1b7f-71a5-4011-9441-d0b5e4122711", "name": "Radiohead", "score": 100}]})") == kId);
    CHECK(search(R"({"artists": [{"id": "a74b1b7f-71a5-4011-9441-d0b5e4122711", "name": "Radiohead", "score": "95"}]})", "radiohead") == kId);
    CHECK(!search(R"({"artists": [{"id": "a74b1b7f-71a5-4011-9441-d0b5e4122711", "name": "Radiohead", "score": 60}]})"));
    CHECK(!search(R"({"artists": [{"id": "a74b1b7f-71a5-4011-9441-d0b5e4122711", "name": "Completely Different", "score": 100}]})"));
    CHECK(search(R"({"artists": [{"id": "b83c2c8f-82b6-5122-a552-e1c6f5233822", "name": "Radiohead Tribute Band", "score": 85},
                                 {"id": "a74b1b7f-71a5-4011-9441-d0b5e4122711", "name": "Radiohead", "score": 100}]})") == kId);
    CHECK(!search(R"({"artists": [{"id": "not-a-uuid", "name": "Radiohead", "score": 100}]})"));
    CHECK(!search("{}"));
    CHECK(!search(R"({"artists": "zzz"})"));
    CHECK(!search(R"({"artists": ["zzz"]})"));
}

TEST(links_of_musicbrainz) {
    CHECK(wikidataId(json(R"({"relations": [{"type": "official homepage", "url": {"resource": "https://radiohead.com"}},
                                            {"type": "wikidata", "url": {"resource": "https://www.wikidata.org/wiki/Q11647"}}]})")) == "Q11647");
    CHECK(!wikidataId(json(R"({"relations": [{"type": "discogs", "url": {"resource": "https://www.discogs.com/artist/3840"}}]})")));
    for (const char* page : {"NotAQid", "Q", "Q12a", "q12", "Q-1", ""})
        CHECK(!wikidataId(json(R"({"relations": [{"type": "wikidata", "url": {"resource": "https://www.wikidata.org/wiki/)" + std::string(page) + R"("}}]})")));
    CHECK(!wikidataId(json("{}")));
    CHECK(!wikidataId(json(R"({"relations": "zzz"})")));
    CHECK(!wikidataId(json(R"({"relations": [{"type": "wikidata", "url": "not an object"}]})")));
}

// ---- Wikipedia

TEST(title_from_wikidata) {
    CHECK(englishTitle(json(R"({"entities": {"Q11647": {"sitelinks": {"enwiki": {"site": "enwiki", "title": "Radiohead"}}}}})")) == "Radiohead");
    CHECK(!englishTitle(json(R"({"entities": {"Q11647": {"sitelinks": {"dewiki": {"site": "dewiki", "title": "Radiohead"}}}}})")));
    CHECK(!englishTitle(json("{}")));
    CHECK(!englishTitle(json(R"({"entities": "zzz"})")));
    CHECK(!englishTitle(json(R"({"entities": {"Q1": {"sitelinks": {"enwiki": {"title": ""}}}}})")));
}

TEST(summary_of_wikipedia) {
    CHECK(articleSummary(json(R"({"type": "standard", "title": "Radiohead", "extract": "Radiohead are a band."})")) == "Radiohead are a band.");
    CHECK(!articleSummary(json(R"({"type": "disambiguation", "extract": "Genesis may refer to:"})")));
    CHECK(!articleSummary(json(R"({"extract": "  \n "})")));
    CHECK(!articleSummary(json("{}")));
    CHECK(!articleSummary(json(R"({"extract": 123})")));
    CHECK(articleSummary(json(R"({"extract": "  Padded bio.  \n"})")) == "Padded bio.");
}
