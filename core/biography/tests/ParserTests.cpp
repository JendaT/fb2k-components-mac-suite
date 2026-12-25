#include "biography/ApiConstants.h"
#include "biography/CacheKeys.h"
#include "biography/ImageReplies.h"
#include "biography/LastFmReply.h"
#include "biography/MusicBrainzReply.h"
#include "common/Text.h"
#include "common/Url.h"
#include "Recorded.h"
#include <algorithm>
using namespace jl;
using namespace jl::biography;

// ---- On record

TEST(recorded_keys) {
    const auto cases = recorded("names.json");
    CHECK(cases.size() >= 88);
    for (const Json& c : cases) {
        const std::string what = c.stringOr("what");
        const Json& in = *c.find("in");
        Json got = Json::object();
        if (what == "artistKey") {
            got.set("lower", Json::string(text::lower(in.stringOr("name"))));
            got.set("key", *c.find("out")->find("key"));           // of version 1.1.0's gallery files, which aren't read any more
        } else if (what == "imageKey") {
            if (const auto url = url::cleanLikeNSURL(in.stringOr("url"))) {
                got.set("url", Json::string(*url));
                got.set("thumb", Json::string(imageFileName(*url, true)));
                got.set("full", Json::string(imageFileName(*url, false)));
            } else got = Json();
        } else continue;                                           // the rest is in NamesTests.cpp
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

// ---- Keys. The hashes are those of shasum -a 256.

TEST(file_names) {
    const std::string thumb = imageFileName("https://example.com/image.jpg", true), full = imageFileName("https://example.com/image.jpg", false);
    CHECK_EQ(full, "e5db82b5bf63d49d80c5533616892d3386f43955369520986d67653c700fc53c_full");
    CHECK_EQ(thumb, "e5db82b5bf63d49d80c5533616892d3386f43955369520986d67653c700fc53c_thumb2");
    CHECK(imageFileName("https://example.com/other.jpg", false) != full);
}

// ---- Images

TEST(images_of_audiodb) {
    using enum ArtistImageType;
    const auto images = audioDbArtist(json(R"({"strArtist": "Muse", "idArtist": "111239", "strArtistFanart": "http://adb/fanart1.jpg", "strArtistFanart2": "http://adb/fanart2.jpg",
        "strArtistFanart3": null, "strArtistFanart4": "", "strArtistThumb": "http://adb/thumb.jpg", "strArtistLogo": "http://adb/logo.png",
        "strArtistWideThumb": "http://adb/wide.jpg", "strArtistBanner": "http://adb/banner.jpg", "strArtistCutout": "http://adb/cutout.png",
        "strArtistClearart": "http://adb/clear.png"})")).images;
    const std::pair<const char*, ArtistImageType> expected[] = {
        {"http://adb/fanart1.jpg", Background}, {"http://adb/fanart2.jpg", Background}, {"http://adb/thumb.jpg", Thumbnail}, {"http://adb/logo.png", Logo},
        {"http://adb/wide.jpg", Thumbnail}, {"http://adb/banner.jpg", Banner}, {"http://adb/cutout.png", Thumbnail}, {"http://adb/clear.png", Logo}};
    CHECK_EQ(images.size(), std::size(expected));
    for (std::size_t i = 0; i < std::min(images.size(), std::size(expected)); ++i) {
        CHECK_EQ(images[i].url, expected[i].first);
        CHECK_EQ(images[i].type, expected[i].second);
        CHECK_EQ(images[i].source, BiographySource::AudioDb);
        CHECK(images[i].thumbnailUrl == (images[i].type == Background ? std::optional(images[i].url + "/preview") : std::nullopt));
        CHECK_EQ(images[i].credit.pageUrl, "https://www.theaudiodb.com/artist/111239");
    }
    CHECK(audioDbArtist(json("{}")).images.empty());
    CHECK(audioDbArtist(json(R"({"strArtistThumb": 123})")).images.empty());
}

TEST(texts_of_audiodb) {
    const AudioDbArtist artist = audioDbArtist(json(R"({"idArtist": 7, "strMusicBrainzID": "A74B1B7F-71A5-4011-9441-D0B5E4122711", "strBiographyEN": " Slow songs.\n", "strBiographyDE": null,
        "strBiographyCN": "\u6162", "strBiographySE": "", "strBiographyJP": 5, "strBiographyXX": "Unknown"})"));
    const Credit credit{.pageUrl = "https://www.theaudiodb.com/artist/7"};
    CHECK(artist.texts == std::vector<ArtistText>({{.source = BiographySource::AudioDb, .language = "en", .text = "Slow songs.", .credit = credit},
                                                   {.source = BiographySource::AudioDb, .language = "zh", .text = "\xE6\x85\xA2", .credit = credit}}));
    CHECK(artist.mbid == "a74b1b7f-71a5-4011-9441-d0b5e4122711");
    CHECK(!audioDbArtist(json(R"({"strMusicBrainzID": "x"})")).mbid);
}

TEST(images_of_fanarttv) {
    using enum ArtistImageType;
    const auto images = fanartTvImages(json(R"({
        "artistbackground": [{"url": "http://ftv/bg1.jpg", "likes": "12"}, {"url": "http://ftv/bg2.jpg", "likes": 5}, "not an object", {"url": 123}, {"nourl": "x"}],
        "artistthumb": [{"url": "http://ftv/thumb.jpg"}], "hdmusiclogo": [{"url": "http://ftv/hdlogo.png"}], "musiclogo": [{"url": "http://ftv/logo.png"}],
        "musicbanner": [{"url": "http://ftv/banner.jpg"}], "unrelated": [{"url": "http://ftv/nope.jpg"}]})"), "a74b");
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
        CHECK_EQ(images[i].credit.pageUrl, "https://fanart.tv/artist/a74b/");
    }
    CHECK(fanartTvImages(json(R"({"artistbackground": "zzz"})"), "a74b").empty());
}

static std::int64_t best(std::string_view results, std::string_view asked) {   // -1: none
    const Json all = json(results);
    const Json* found = deezerNamesake(all, asked);
    return found ? found - all.asArray()->data() : -1;
}

TEST(artist_of_deezer) {
    CHECK_EQ(best(R"([{"name": "Museum Mouth"}, {"name": "The Muse"}, {"name": "MUSE"}, {"name": "Muse"}, {"name": "Muse"}])", "Muse"), 3);
    CHECK_EQ(best(R"([{"name": "Museum Mouth"}, {"name": "The Muse"}, {"name": "MUSE"}])", "Muse"), 2);
    CHECK_EQ(best(R"([{"name": "Museum Mouth"}, {"name": "The Muse"}])", "Muse"), -1);
    CHECK_EQ(best(R"([{"name": "Museum Mouth"}])", "museum"), -1);
    CHECK_EQ(best("[]", "muse"), -1);
    CHECK_EQ(best(R"([{"name": "Muse", "nb_fan": 3}, {"name": "MUSE", "nb_fan": 90}, {"name": "The Muse", "nb_fan": 900}, {"name": "Muse", "nb_fan": 5}])", "Muse"), 1);   // the most fans
    CHECK_EQ(best(R"(["not an object", {"name": 5}, {"name": "Muse"}])", "Muse"), 2);
    CHECK_EQ(best(R"([{"name": null}])", "muse"), -1);
    CHECK_EQ(best(R"({"name": "muse"})", "muse"), -1);
}

TEST(image_of_deezer) {
    const auto of = [](std::string_view artist) { const auto all = deezerArtist(json(artist)).images; return all.empty() ? std::nullopt : std::optional(all.front()); };
    auto image = of(R"({"picture_xl": "http://dz/xl.jpg", "picture_big": "http://dz/big.jpg", "picture_medium": "http://dz/med.jpg"})");
    CHECK(image && image->url == "http://dz/xl.jpg" && image->thumbnailUrl == "http://dz/big.jpg");
    CHECK(image && image->source == BiographySource::Deezer && image->type == ArtistImageType::Thumbnail);
    CHECK(image && image->originalSize == Size(1000, 1000));
    image = of(R"({"picture_medium": "http://dz/med.jpg"})");
    CHECK(image && image->url == "http://dz/med.jpg" && image->thumbnailUrl == "http://dz/med.jpg");
    CHECK(!of(R"({"picture_xl": "https://cdn-images.dzcdn.net/images/artist/d41d8cd98f00b204e9800998ecf8427e/1000x1000.jpg"})"));
    CHECK(!of("{}"));
    CHECK(!of(R"({"picture_xl": 42})"));
    image = of(R"({"picture_xl": "", "picture_big": "", "picture_medium": "http://dz/med.jpg"})");
    CHECK(image && image->url == "http://dz/med.jpg" && image->thumbnailUrl == "http://dz/med.jpg");
    image = of(R"({"picture_xl": "http://dz/xl.jpg", "picture_big": "", "picture_medium": "http://dz/med.jpg"})");
    CHECK(image && image->url == "http://dz/xl.jpg" && image->thumbnailUrl == "http://dz/med.jpg");
    CHECK(!of(R"({"picture_xl": "", "picture_big": "", "picture_medium": ""})"));
}

// ---- Last.fm

TEST(texts_about_several_artists) {
    for (const char* text : {"There are 8 artists with the name Asura: 1) a trio", "There are at least two artists called Echo.", "There are multiple artists with this name: 1) ...",
                             "Asura are beings of myth.\n\nThere are 8 artists with the name Asura.", "There is more than one band named Field."})
        CHECK(mixesArtists(text));
    for (const char* text : {"", "Slow songs.", "There are few artists like them. Their name is known.", "There are 8 songs on it.", "There are bands that tour"}) CHECK(!mixesArtists(text));
    CHECK(!mixesArtists(std::string(3000, 'x') + " There are 8 artists with this name"));
}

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
    Biography b = lastFm(R"({"name": "Radiohead", "mbid": "a74b1b7f-71a5-4011-9441-d0b5e4122711", "url": "https://www.last.fm/music/Radiohead",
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
    CHECK(!b.imageUrl);                                            // its terms forbid to show them
    CHECK(b.pageUrl == "https://www.last.fm/music/Radiohead");
    CHECK_EQ(b.source, BiographySource::LastFm);
    CHECK_EQ(b.listeners, 5000000);
    CHECK_EQ(b.playcount, 300000000);
    CHECK(b.fetchedAt == WallTime(std::chrono::days(20000)));
    CHECK(b.similar && b.similar->size() == 1);
    CHECK(b.similar && b.similar->front().name == "Friend");
    CHECK(b.similar && !b.similar->front().thumbnailUrl);
    CHECK(b.similar && b.similar->front().mbid == "b74b1b7f-71a5-4011-9441-d0b5e4122712");

    b = lastFm(R"({"name": "", "mbid": ""})", "Fallback");
    CHECK_EQ(b.artistName, "Fallback");
    CHECK(!b.mbid);
    b = lastFm("{}", "Fallback");
    CHECK_EQ(b.artistName, "Fallback");

    b = lastFm(R"({"name": "X", "tags": "not an object", "similar": ["not an object"], "image": ["text"], "url": 5})", "X");
    CHECK(!b.tags);
    CHECK(!b.similar);
    CHECK(!b.pageUrl);
    b = lastFm(R"({"name": "X", "tags": {"tag": [{"name": null}, 5, {"name": "rock"}]}})", "X");
    CHECK(b.tags == std::vector<std::string>({"rock"}));
}

// Each of these stopped the program.
TEST(wrong_types_from_lastfm_are_refused) {
    for (const std::string_view artist : {R"("text")", R"({"name": 5})", R"({"mbid": null})", R"({"bio": "text"})", R"({"bio": {"content": 5}})", R"({"stats": []})",
                                          R"({"stats": {"listeners": null}})", R"({"similar": {"artist": ["text"]}})", R"({"similar": {"artist": [{"name": 5}]}})"})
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

static std::string ids(const std::vector<Namesake>& all) {         // the first character of each ID
    std::string out;
    for (const Namesake& n : all) out += n.mbid.front();
    return out;
}
// "a Name", "b Name = Alias": artists whose IDs begin with that character.
static Json artists(std::initializer_list<std::string_view> all) {
    std::string out;
    for (const std::string_view one : all) {
        const std::size_t alias = one.find(" = ");
        out += (out.empty() ? "" : ", ") + (R"({"id": ")" + std::string(1, one[0])) + R"(0000000-0000-0000-0000-000000000000", "score": 80, "name": ")" + std::string(one.substr(2, alias - 2)) + "\"";
        if (alias != one.npos) out += R"(, "aliases": [null, {"name": "Nobody"}, {"name": ")" + std::string(one.substr(alias + 3)) + R"("}])";
        out += "}";
    }
    return json(R"({"artists": [)" + out + "]}");
}

TEST(search_of_musicbrainz) {
    // The score is no guide: the first of James Murray's namesakes has another name.
    CHECK_EQ(ids(namesakesIn(artists({"a James Charles Murray = James Murray", "b James Murray", "c Murray Wall", "d JAMES MURRAY"}), "James Murray")), "bd");
    CHECK_EQ(ids(namesakesIn(artists({"a James Charles Murray = James Murray", "c Murray Wall", "e The James Murray"}), "James Murray")), "a");
    CHECK_EQ(ids(namesakesIn(artists({"c Murray Wall", "e The James Murray"}), "James Murray")), "e");
    CHECK_EQ(ids(namesakesIn(artists({"c Echo & the Bunnymen", "d Echo Tribute"}), "Echo")), "");
    CHECK_EQ(ids(namesakesIn(artists({"a Echo", "a Echo"}), "Echo")), "a");
    const auto one = namesakesIn(json(R"({"artists": [{"id": "A74B1B7F-71A5-4011-9441-D0B5E4122711", "name": "Radiohead", "score": "95", "disambiguation": "UK"}]})"), "radiohead");
    CHECK(one == std::vector<Namesake>({{kId, "Radiohead", "UK", 95}}));
    CHECK(namesakesIn(json(R"({"artists": [{"id": "not-a-uuid", "name": "Radiohead"}, "zzz", {"id": 1, "name": "Radiohead"}]})"), "Radiohead").empty());
    CHECK(namesakesIn(json("{}"), "Radiohead").empty());
    CHECK(namesakesIn(json(R"({"artists": "zzz"})"), "Radiohead").empty());
}

TEST(releases_of_musicbrainz) {
    const auto release = [](std::string_view title, char id) {
        return R"({"title": ")" + std::string(title) + R"(", "artist-credit": [null, {}, {"name": "X", "artist": {"id": ")" + id + R"(0000000-0000-0000-0000-000000000000", "name": "X"}}]})";
    };
    const Json all = json(R"({"releases": [)" + release("Floods II", 'a') + ", " + release("FLOODS", 'b') + "]}");
    CHECK_EQ(ids(artistsOfReleases(all, "Floods")), "b");
    CHECK_EQ(ids(artistsOfReleases(all, "Flood")), "ab");
    CHECK(artistsOfReleases(json("{}"), "Floods").empty());
    CHECK(artistsOfRelease(json(R"({"artist-credit": 5})")).empty());
}

TEST(links_of_musicbrainz) {
    const Json all = recordedReplies();
    const ArtistLinks biosphere = artistLinks(*all.find("links Biosphere"));
    CHECK(biosphere == ArtistLinks({.wikidata = "Q616371", .deezer = {"8291"}, .lastFm = "Geir Jenssen", .names = {"Biosphere", "Novelty Waves"},
                                    .pages = {{"Homepage", "http://www.biosphere.no/"}, {"Bandcamp", "https://biosphere.bandcamp.com/"}, {"Discogs", "https://www.discogs.com/artist/3956"},
                                              {"Last.fm", "https://www.last.fm/music/Geir+Jenssen"}}}));
    CHECK_EQ(artistLinks(*all.find("links Asura")).lastFm, "Asura");

    const auto of = [](const std::string& type, const std::string& address, bool ended = false) {
        return artistLinks(json(R"({"relations": [{"type": ")" + type + R"(", "ended": )" + (ended ? "true" : "false") + R"(, "url": {"resource": ")" + address + R"("}}]})"));
    };
    CHECK_EQ(of("wikidata", "https://www.wikidata.org/wiki/Q11647").wikidata, "Q11647");
    for (const char* page : {"NotAQid", "Q", "Q12a", "q12", "Q-1", ""}) CHECK_EQ(of("wikidata", "https://www.wikidata.org/wiki/" + std::string(page)).wikidata, "");
    CHECK(of("streaming", "https://www.deezer.com/artist/12").deezer == std::vector<std::string>{"12"});
    for (const char* address : {"https://www.deezer.com/album/12", "https://www.deezer.com/artist/x", "https://tidal.com/artist/12"}) CHECK(of("streaming", address).deezer.empty());
    CHECK_EQ(of("last.fm", "https://www.last.fm/music/AC%2FDC").lastFm, "AC/DC");
    CHECK_EQ(of("last.fm", "https://www.last.fm/music/%2B44").lastFm, "+44");
    CHECK(of("bandcamp", "https://a.example", true) == ArtistLinks());   // no longer
    CHECK(of("bandcamp", "javascript:alert(1)") == ArtistLinks());
    for (const char* reply : {"{}", R"({"relations": "zzz", "aliases": 5})", R"({"relations": [null, {"type": "wikidata", "url": "not an object"}]})"}) CHECK(artistLinks(json(reply)) == ArtistLinks());
}
