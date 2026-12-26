#include "biography/PanelMenu.h"
#include "common/tests/Check.h"
using namespace jl;
using namespace jl::biography;

namespace {
// "Refresh | Text From(off) > (Last.fm*, Wikipedia) | -": "*" checked, "(off)" disabled.
std::string line(const std::vector<MenuItem>& items, const char* between = " | ") {
    std::string out;
    for (const MenuItem& i : items) {
        out += (out.empty() ? "" : between) + (i.kind == MenuItem::Kind::Separator ? "-" : i.title) + (i.checked ? "*" : "") + (i.enabled ? "" : "(off)");
        if (!i.children.empty()) out += " > (" + line(i.children, ", ") + ")";
    }
    return out;
}
const std::string kEnd = " | - | Biography Preferences...";
ArtistPage page() {
    return {.who = {.name = "Echo"},
            .texts = {{.source = BiographySource::Wikipedia, .text = "w", .credit = {.pageUrl = "https://w"}}, {.source = BiographySource::LastFm, .text = "l"}},
            .canCorrect = true,
            .lastFmUrl = "https://www.last.fm/music/Echo",
            .links = {{"Wikipedia (hu)", "https://w"}, {"MusicBrainz", "https://m"}, {"Homepage", "https://h"}, {"Bandcamp", "https://b"}, {"SoundCloud", "file:///x"}, {"Discogs", "https://d"}}};
}
}

TEST(before_anything_is_known) {
    CHECK_EQ(line(panelMenu({})), "Refresh(off) | Stay on This Artist(off) | Choose Artist...(off) | - | Text From(off) | Open(off) | Copy Text(off)" + kEnd);
    CHECK_EQ(line(panelMenu({.artists = {"Echo"}, .hasArtist = true, .canChoose = true})),
             "Refresh | Stay on This Artist | Choose Artist... | - | Text From(off) | Open(off) | Copy Text(off)" + kEnd);
    // One can always let go.
    CHECK_EQ(line(panelMenu({.stays = true})), "Refresh(off) | Stay on This Artist* | Choose Artist...(off) | - | Text From(off) | Open(off) | Copy Text(off)" + kEnd);
}

TEST(of_a_page) {
    CHECK_EQ(line(panelMenu({.page = page(), .artists = {"Echo", "Guest"}, .hasArtist = true, .stays = true, .canChoose = true})),
             "Refresh | Stay on This Artist* | Choose Artist... | Artists on This Track > (Echo*, Guest) | - | Text From > (Last.fm, Wikipedia*) | "
             "Open > (Wikipedia (hu), Last.fm, MusicBrainz, Discogs, Bandcamp, Homepage) | Copy Text" + kEnd);
    MenuFacts facts{.page = page(), .artists = {"Echo", "Guest"}, .artist = 2, .back = "Echo", .hasArtist = true};
    facts.page.hasHidden = true;
    const std::string away = line(panelMenu(facts));
    CHECK(away.starts_with("Back to Echo | - | Refresh | "));
    CHECK(away.find("(Echo, Guest)") != std::string::npos);        // it shows neither
    CHECK(away.ends_with("Copy Text | Show Hidden Pictures" + kEnd));
}

TEST(each_item_has_its_number) {
    const std::vector<MenuItem> items = panelMenu({.page = page(), .artists = {"Echo", "Guest"}, .hasArtist = true});
    CHECK_EQ(items[3].children[1].id, kMenuArtist + 1);
    CHECK_EQ(items[5].children[0].id, kMenuText + static_cast<int>(BiographySource::LastFm));
    CHECK_EQ(items[6].children[1].id, kMenuLink + 1);
    CHECK_EQ(pageLinks(page()).at(1).url, "https://www.last.fm/music/Echo");
    ArtistPage linked = page();
    linked.links.push_back({"Last.fm", "https://www.last.fm/music/Other"});
    CHECK_EQ(pageLinks(linked).size(), 6u);                        // once
    CHECK_EQ(pageLinks(linked).at(1).url, "https://www.last.fm/music/Other");
}

TEST(of_a_picture) {
    const ArtistImage image{.url = "https://f/1", .credit = {.pageUrl = "https://f"}};
    ArtistPage on = page();
    CHECK_EQ(line(imageMenu(image, on, false)),
             "View Full Screen | - | Use as Main Picture | Hide This Picture | Show Hidden Pictures(off) | - | Copy Picture | Open Source Page");
    on.hasHidden = true;
    CHECK_EQ(line(imageMenu({.url = "https://f/1"}, on, true)),
             "View Full Screen | - | Use as Main Picture* | Hide This Picture | Show Hidden Pictures | - | Copy Picture | Open Source Page(off)");
    on.canCorrect = on.hasHidden = false;
    CHECK_EQ(line(imageMenu(image, on, false)),
             "View Full Screen | - | Use as Main Picture(off) | Hide This Picture(off) | Show Hidden Pictures(off) | - | Copy Picture | Open Source Page");
}
