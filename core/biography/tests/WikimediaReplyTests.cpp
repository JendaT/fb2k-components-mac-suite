#include "biography/WikimediaReply.h"
#include "Recorded.h"
#include <algorithm>
using namespace jl;
using namespace jl::biography;

namespace {
const Json& reply(const std::string& name) {
    static const Json all = recordedReplies();
    const Json* found = all.find(name);
    CHECK(found);
    return found ? *found : all;
}
WikidataEntry entry(const std::string& artist) { return wikidataEntry(reply("wikidata " + artist), "Q1").value_or(WikidataEntry()); }

std::vector<std::string> names(const std::vector<ArtistImage>& images) {
    std::vector<std::string> out;
    for (const ArtistImage& i : images) out.push_back(i.credit.pageUrl.substr(i.credit.pageUrl.rfind(':') + 1));
    return out;
}

// A file with these fields of extmetadata.
std::vector<CommonsFile> file(const std::string& metadata, const std::string& rest = R"("width": 640, "height": 480, "mime": "image/jpeg")") {
    return commonsFiles(json(R"({"query": {"pages": [{"title": "File:A.jpg", "imageinfo": [{"url": "https://c.example/a/A.jpg?utm_source=x", )" + rest + R"(, "extmetadata": {)" + metadata + "}}]}]}}"));
}
const std::string kFree = R"("LicenseShortName": {"value": "CC BY 4.0"})";
}

// ---- Wikidata

TEST(entries) {
    const WikidataEntry asura = entry("Asura");
    CHECK_EQ(asura.id, "Q4811904");
    CHECK_EQ(asura.image, "");
    CHECK_EQ(asura.category, "Asura (band)");
    CHECK(asura.articles == (std::map<std::string, std::string>{{"hu", "Asura (zenei projekt)"}, {"pl", "Asura (zesp\xC3\xB3\xC5\x82 muzyczny)"}, {"ro", "Asura (proiect muzical)"}}));
    CHECK_EQ(entry("Murcof").image, "Murcof.jpg");
    CHECK_EQ(entry("Aes Dana").articles.at("de"), "Aes Dana (Ambient)");
    CHECK_EQ(entry("Aes Dana").articles.count("en"), 0);
    CHECK_EQ(articleUrl("pl", asura.articles.at("pl")), "https://pl.wikipedia.org/wiki/Asura_(zesp%C3%B3%C5%82_muzyczny)");
    CHECK_EQ(articleUrl("en", "What? & AC/DC"), "https://en.wikipedia.org/wiki/What%3F_&_AC/DC");
}

TEST(odd_entries) {
    const auto of = [](const std::string& fields) { return wikidataEntry(json(R"({"entities": {"Q1": {)" + fields + "}}}"), "Q1"); };
    const auto odd = of(R"("sitelinks": {"zh_yuewiki": {"title": "A"}, "commonswiki": {"title": "A gallery"}, "dewikiquote": {"title": "A"}, "specieswiki": {"title": "A"}, "evil.example/wiki": {"title": "A"},
                           "frwiki": {"title": ""}, "wiki": {"title": "A"}}, "claims": {"P18": [null, {"rank": "deprecated", "mainsnak": {"datavalue": {"value": "Old.jpg"}}},
                           {"rank": "normal", "mainsnak": {"datavalue": {"value": "B.jpg"}}}, {"rank": "preferred", "mainsnak": {"datavalue": {"value": "C.jpg"}}}], "P373": "zzz"})");
    CHECK(odd == WikidataEntry({.id = "Q1", .articles = {{"zh-yue", "A"}}, .image = "C.jpg"}));
    CHECK(of("") == WikidataEntry({.id = "Q1"}));
    CHECK(of(R"("id": "Q2")") == WikidataEntry({.id = "Q2"}));
    CHECK(!of(R"("missing": "")"));
    for (const char* none : {"{}", R"({"entities": "zzz"})", R"({"entities": {}})", R"({"error": {"code": "no-such-entity"}})"}) CHECK(!wikidataEntry(json(none), "Q1"));
}

// ---- Wikipedia

TEST(introductions) {
    const auto murcof = introduction(reply("wikipedia Murcof en"), "en", "Q642930");
    CHECK(murcof && murcof->text.starts_with("Murcof is the performing") && murcof->text.ends_with("Barcelona, Spain."));
    CHECK(murcof && murcof->language == "en" && murcof->source == BiographySource::Wikipedia);
    CHECK(murcof && murcof->credit == Credit({.licence = "CC BY-SA 4.0", .licenceUrl = "https://creativecommons.org/licenses/by-sa/4.0/", .pageUrl = "https://en.wikipedia.org/wiki/Murcof", .shortened = true}));
    CHECK(introduction(reply("wikipedia Aes Dana de"), "de", "Q381814"));
    CHECK(!introduction(reply("wikipedia Aes Dana en"), "en", "Q4033484"));   // a list of meanings, although the entry is right
    CHECK(!introduction(reply("wikipedia Sync24 en"), "en", "Q94635178"));    // leads to DIN sync
    CHECK(introduction(reply("wikipedia Sync24 en"), "en", "Q1128575"));
    const auto of = [](const std::string& extract) { return introduction(json(R"({"query": {"pages": [{"extract": )" + extract + R"(, "pageprops": {"wikibase_item": "Q1"}}]}})"), "en", "Q1"); };
    CHECK(of("\"x\""));
    CHECK(!of("\" \\n\""));
    CHECK(!of("5"));
    const auto text = [&](const std::string& extract) { const auto t = of("\"" + extract + "\""); return t ? t->text : std::string("nothing"); };
    CHECK_EQ(text("Echo is a British   musician"), "Echo is a British musician");
    CHECK_EQ(text("Echo  (, EK-oh, Danish: [eko] ; born 1965) sings"), "Echo (EK-oh, Danish: [eko]; born 1965) sings");
    CHECK_EQ(text("Echo (; born 1965) and () others ( ) end"), "Echo (born 1965) and others end");
    CHECK_EQ(text("Un mot ; un autre (1965).\\n\\nDeux, trois [1] (a)"), "Un mot ; un autre (1965).\n\nDeux, trois [1] (a)");
    CHECK_EQ(text("()"), "nothing");
    for (const char* none : {"{}", R"({"query": {"pages": []}})", R"({"query": {"pages": [{"missing": true}]}})"}) CHECK(!introduction(json(none), "en", ""));
}

// ---- Wikimedia Commons

TEST(photos_of_a_category) {
    const auto photos = chosenPhotos(commonsFiles(reply("commons Asura")), "");
    CHECK(names(photos) == std::vector<std::string>({"Asura-2021-09-25-0006.jpg", "Asura-2021-09-25-0010.jpg", "Asura-2021-09-25-0013.jpg", "Asura-2021-09-25-0018.jpg", "Asura-2021-09-25-0025.jpg",
                                                     "Asura-2021-09-25-0031.jpg", "Asura-2021-09-25-0037.jpg", "Asura-2021-09-25-0043.jpg"}));   // out of twenty
    const std::string base = "https://thumb.wikimedia.org/wikipedia/commons/thumb/9/94/Asura-2021-09-25-0006.jpg/";
    CHECK(photos.at(0) == ArtistImage({.url = base + "1920px-Asura-2021-09-25-0006.jpg", .thumbnailUrl = base + "500px-Asura-2021-09-25-0006.jpg", .type = ArtistImageType::Thumbnail,
                                       .source = BiographySource::WikimediaCommons, .originalSize = {4742, 3163},
                                       .credit = {.author = "Itokyl", .licence = "CC BY-SA 4.0", .licenceUrl = "https://creativecommons.org/licenses/by-sa/4.0",
                                                  .pageUrl = "https://commons.wikimedia.org/wiki/File:Asura-2021-09-25-0006.jpg"}}));
}

TEST(covers_and_logos) {
    const auto files = commonsFiles(reply("commons Aphex Twin"));
    std::vector<std::string> left;
    for (const CommonsFile& f : files) if (f.isJpeg && f.image.originalSize.h >= 500 && f.image.originalSize.w >= 500) left.push_back(f.title.substr(5));
    std::ranges::sort(left);
    CHECK(left == std::vector<std::string>({"Aphex Twin Live Perfume 02.jpg", "Aphex Twin Live Perfume 03.jpg", "Aphex Twin, 2008.jpg", "Aphex Twin- Syro (15742088107).jpg", "Aphex twin coachella.jpg",
                                            "Aphextwin1.jpg", "Field Day Victoria Park29 (35054619116).jpg", "Sticker art Sydney - 2024 -z0115.jpg", "Syro street art.jpg"}));
    const auto photos = names(chosenPhotos(files, "Aphex Twin 2.jpg"));   // 640 x 480: behind the others
    CHECK_EQ(photos.size(), 8);
    CHECK_EQ(photos.back(), "Aphex_Twin_2.jpg");
    CHECK_EQ(names(chosenPhotos(files, "Aphex Twin, 2008.jpg")).front(), "Aphex_Twin,_2008.jpg");
}

TEST(an_image_of_its_own) {
    const auto murcof = chosenPhotos(commonsFiles(reply("commons Murcof")), "Murcof.jpg");   // 359 x 302
    CHECK_EQ(murcof.size(), 1);
    CHECK_EQ(murcof.at(0).url, "https://upload.wikimedia.org/wikipedia/commons/5/5b/Murcof.jpg");
    CHECK(murcof.at(0).thumbnailUrl == murcof.at(0).url);
    CHECK_EQ(murcof.at(0).credit.author, "Mrfang at en.wikipedia");  // the attribution goes before the author
    CHECK(chosenPhotos(commonsFiles(reply("commons Murcof")), "").empty());
    const auto solarFields = chosenPhotos(commonsFiles(reply("commons Solar Fields")), "Solar_Fields.jpg");
    CHECK(solarFields.at(0).credit == Credit({.author = "Magnus Birgersson", .licence = "FAL", .licenceUrl = "http://artlibre.org/licence/lal/en",
                                              .pageUrl = "https://commons.wikimedia.org/wiki/File:Solar_Fields.jpg"}));
    CHECK_EQ(solarFields.at(0).url, "https://upload.wikimedia.org/wikipedia/commons/e/e4/Solar_Fields.jpg");   // 532 wide: no larger one

    const auto own = [](const std::string& size, const std::string& mime) { return chosenPhotos(file(kFree, size + R"(, "mime": "image/)" + mime + "\""), "A.jpg").size(); };
    CHECK_EQ(own(R"("width": 250, "height": 900)", "png"), 1);
    CHECK_EQ(own(R"("width": 249, "height": 900)", "png"), 0);
    CHECK_EQ(own(R"("width": 900, "height": 900)", "svg+xml"), 0);
}

TEST(licences) {
    CHECK_EQ(file(kFree).size(), 1);
    CHECK_EQ(file(kFree).at(0).image.credit.author, "");
    CHECK(file("").empty());
    CHECK(file(R"("LicenseShortName": {"value": " "})").empty());
    const auto free = file(R"("LicenseShortName": {"value": "Public domain"}, "Artist": {"value": "J&#246;rg &#x2013; <i>Somebody</i>&#160;<br>Else"}, "Attribution": {"value": ""})");
    CHECK(free.at(0).image.credit == Credit({.author = "J\xC3\xB6rg \xE2\x80\x93 Somebody Else", .licence = "Public domain"}));
    for (const char* category : {"Text logos", "PD textlogo", "PD ineligible", "PD shape", "With trademark", "Album covers", "Covers of music albums", "Single covers of the United Kingdom", "text LOGOS"})
        CHECK(file(kFree + R"(, "Categories": {"value": "Musicians|)" + category + "\"}").empty());
    CHECK_EQ(file(kFree + R"(, "Categories": {"value": "Recovers of old|Live"})").size(), 1);
}

TEST(plain_lines) {
    const std::pair<const char*, const char*> cases[] = {
        {"a&#160;b", "a b"}, {"&#x2013;&#X41;&#66;", "\xE2\x80\x93" "AB"}, {"&#128512;", "\xF0\x9F\x98\x80"}, {"&amp;#65;", "A"}, {"&#;&#x;&#0;&#55296;&#1114112;&#12a;&#65", "&#;&#x;&#0;&#55296;&#1114112;&#12a;&#65"},
        {" <p>a</p>\n<p>b</p> ", "a b"}, {"R&amp;D &#60;x", "R&D <x"}, {"", ""}};
    for (const auto& [html, plain] : cases) CHECK_EQ(plainLine(html), plain);
}
