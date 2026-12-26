#include "biography/CreditText.h"
#include "biography/WikimediaReply.h"
#include "common/tests/Check.h"
using namespace jl::biography;

namespace {
const std::string kBySa = "https://creativecommons.org/licenses/by-sa/4.0/", kMusic = "https://www.last.fm/music/Echo";
constexpr std::string_view kPowered = "powered by AudioScrobbler and Last.fm";

// "Text: [Wikipedia]https://w": what has a link stands in brackets, what opens the menu in braces.
std::string marked(const std::vector<LinkRun>& runs) {
    std::string out;
    for (const LinkRun& r : runs) out += r.opensTexts ? "{" + r.text + "}" : r.url.empty() ? r.text : "[" + r.text + "]" + r.url;
    return out;
}
ArtistText wikipedia() { return {.source = BiographySource::Wikipedia, .text = "x", .credit = wikipediaCredit("https://en.wikipedia.org/wiki/Echo")}; }
ArtistText lastFm() { return {.source = BiographySource::LastFm, .text = "y", .credit = {.pageUrl = kMusic}}; }
ArtistText audioDb() { return {.source = BiographySource::AudioDb, .text = "z", .credit = {.pageUrl = "https://www.theaudiodb.com/artist/7"}}; }
ArtistImage photo(Credit credit) { return {.url = "https://c/1.jpg", .source = BiographySource::WikimediaCommons, .credit = std::move(credit)}; }
}

TEST(of_a_text) {
    CHECK_EQ(marked(textCredit(wikipedia())), "Text: [Wikipedia]https://en.wikipedia.org/wiki/Echo \u00B7 [CC BY-SA 4.0]" + kBySa + " \u00B7 [introduction]https://en.wikipedia.org/wiki/Echo");
    CHECK_EQ(plain(textCredit(wikipedia())), "Text: Wikipedia \u00B7 CC BY-SA 4.0 \u00B7 introduction");
    CHECK_EQ(marked(textCredit(lastFm())), "Text: [Last.fm]" + kMusic + " \u00B7 [" + std::string(kPowered) + "]" + kMusic);
    CHECK_EQ(marked(textCredit(audioDb())), "Text: [TheAudioDB]https://www.theaudiodb.com/artist/7");
    CHECK_EQ(marked(textCredit({.source = BiographySource::AudioDb})), "Text: TheAudioDB");
    CHECK(textCredit({}).empty());
}

TEST(of_a_page) {
    ArtistPage page{.texts = {wikipedia()}};
    CHECK(pageCredit(page) == textCredit(wikipedia()));
    page.tags = {"ambient"};
    page.lastFmUrl = kMusic;
    CHECK_EQ(marked(pageCredit(page)), marked(textCredit(wikipedia())) + " \u00B7 Tags [" + std::string(kPowered) + "]" + kMusic);
    page.texts.clear();                                            // the tags alone
    CHECK_EQ(marked(pageCredit(page)), "Tags [" + std::string(kPowered) + "]" + kMusic);
    page.similar = {{.name = "Tide"}};
    CHECK_EQ(plain(pageCredit(page)), "Tags and similar artists " + std::string(kPowered));
    page.tags.clear();
    CHECK_EQ(plain(pageCredit(page)), "Similar artists " + std::string(kPowered));
    page.texts = {wikipedia()};
    CHECK_EQ(marked(pageCredit(page)), marked(textCredit(wikipedia())) + " \u00B7 Similar artists [" + std::string(kPowered) + "]" + kMusic);
    page.texts = {lastFm()};                                       // once is enough
    CHECK(pageCredit(page) == textCredit(lastFm()));
    page.texts = {lastFm(), wikipedia()};
    CHECK_EQ(marked(pageCredit(page)), "Text: {Last.fm} \u00B7 [" + std::string(kPowered) + "]" + kMusic);
    CHECK(pageCredit({}).empty());
}

TEST(menu_of_the_texts) {
    CHECK(textMenu({}).empty());
    const auto line = [](const std::vector<jl::MenuItem>& items) {
        std::string out;
        for (const jl::MenuItem& i : items) out += i.kind == jl::MenuItem::Kind::Separator ? "- " : std::to_string(i.id) + i.title + (i.checked ? "* " : i.enabled ? " " : "(off) ");
        return out;
    };
    CHECK_EQ(line(textMenu({.texts = {wikipedia(), lastFm(), audioDb()}})), "1Last.fm 3TheAudioDB 2Wikipedia* - -1Open Source Page ");
    ArtistText nowhere = lastFm();
    nowhere.credit.pageUrl.clear();
    CHECK_EQ(line(textMenu({.texts = {nowhere, wikipedia()}})), "1Last.fm* 2Wikipedia - -1Open Source Page(off) ");
}

TEST(of_a_picture) {
    const ArtistImage whole = photo({.author = "Itokyl", .licence = "CC BY-SA 4.0", .licenceUrl = kBySa, .pageUrl = "https://commons.wikimedia.org/wiki/File:1.jpg"});
    CHECK_EQ(marked(imageCredit(whole)), "Photo: Itokyl \u00B7 [CC BY-SA 4.0]" + kBySa + " \u00B7 [Wikimedia Commons]https://commons.wikimedia.org/wiki/File:1.jpg");
    CHECK_EQ(tileCredit(whole), "Itokyl \u00B7 CC BY-SA 4.0");
    CHECK_EQ(spokenCredit(whole, 2, 12), "Picture 3 of 12, photo by Itokyl, CC BY-SA 4.0, Wikimedia Commons");

    const ArtistImage bare = photo({.licence = "Public domain"});
    CHECK_EQ(marked(imageCredit(bare)), "Photo: Unknown author \u00B7 Public domain \u00B7 Wikimedia Commons");
    CHECK_EQ(tileCredit(bare), "Unknown author \u00B7 Public domain");
    CHECK_EQ(spokenCredit(bare, 0, 1), "Picture 1 of 1, unknown author, Public domain, Wikimedia Commons");

    ArtistImage other{.url = "https://f", .source = BiographySource::FanartTv, .credit = {.pageUrl = "https://fanart.tv/artist/a/"}};
    CHECK_EQ(marked(imageCredit(other)), "Photo: [Fanart.tv]https://fanart.tv/artist/a/");
    CHECK_EQ(tileCredit(other), "Fanart.tv");
    CHECK_EQ(spokenCredit(other, 0, 2), "Picture 1 of 2, Fanart.tv");
    other.type = ArtistImageType::Logo;
    CHECK_EQ(plain(imageCredit(other)), "Logo: Fanart.tv");
    other.type = ArtistImageType::Banner;
    CHECK_EQ(plain(imageCredit(other)), "Banner: Fanart.tv");
    CHECK(imageCredit({}).empty() && tileCredit({}).empty());
}

TEST(only_links_of_the_web) {
    CHECK_EQ(webUrl("http://creativecommons.org/a b"), "http://creativecommons.org/a%20b");
    for (const char* url : {"file:///etc/hosts", "javascript:alert(1)", "//creativecommons.org/", "https:", "", "x"}) {
        CHECK_EQ(webUrl(url), "");
        CHECK_EQ(marked(imageCredit(photo({.author = "A", .licence = "CC0", .licenceUrl = url, .pageUrl = url}))), "Photo: A \u00B7 CC0 \u00B7 Wikimedia Commons");
    }
}
