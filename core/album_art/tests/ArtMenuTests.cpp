#include "album_art/ArtMenu.h"
#include "common/tests/Check.h"

using namespace jl::album_art;
using jl::MenuItem;
using What = ArtMenuChoice::What;

namespace {

std::string text(const std::vector<MenuItem>& items) {
    std::string out;
    for (const MenuItem& i : items) {
        if (i.kind == MenuItem::Kind::Separator) { out += "--|"; continue; }
        out += (i.checked ? "*" : "") + i.title + (i.enabled ? "" : " (off)");
        if (i.kind == MenuItem::Kind::Submenu) out += "{" + text(i.children) + "}";
        out += "|";
    }
    return out;
}
const MenuItem& item(const std::vector<MenuItem>& items, std::string_view title) {
    for (const MenuItem& i : items) {
        if (i.title == title && i.kind == MenuItem::Kind::Command) return i;
        for (const MenuItem& c : i.children) if (c.title == title) return c;
    }
    static const MenuItem none;
    return none;
}

}  // namespace

TEST(hero) {
    CHECK_EQ(text(artMenu({.heroTypes = {0, 2}, .heroShown = 2, .slideshow = {true, 20}, .hasTrack = true})),
             "*Hero View|Classic View|--|Front Cover|Back Cover (off)|*Disc|Icon (off)|Artist (off)|--|*Slideshow|"
             "Slideshow Interval{5 Seconds|10 Seconds|*20 Seconds|30 Seconds|}|--|Find Cover...|Automatic Covers...|--|Refresh|--|Album Art Preferences...|");
    CHECK_EQ(text(artMenu({.slideshow = {false, 5}})),
             "*Hero View|Classic View|--|Front Cover (off)|Back Cover (off)|Disc (off)|Icon (off)|Artist (off)|--|Slideshow|"
             "Slideshow Interval{*5 Seconds (off)|10 Seconds (off)|20 Seconds (off)|30 Seconds (off)|}|--|Find Cover... (off)|Automatic Covers...|--|Refresh|--|Album Art Preferences...|");
}

TEST(classic) {
    CHECK_EQ(text(artMenu({.hero = false, .classicType = ArtworkType::Icon, .hasTrack = true, .online = false})),
             "Hero View|*Classic View|--|Front Cover|Back Cover|Disc|*Icon|Artist|--|Find Cover... (Offline) (off)|Automatic Covers...|--|Refresh|--|Album Art Preferences...|");
}

TEST(whatThereIsToSay) {
    const auto part = [](AlbumNote album, bool hero) {
        const std::string all = text(artMenu({.hero = hero, .hasTrack = true, .album = std::move(album)}));
        const auto end = all.find("|--|Refresh");
        return all.substr(all.rfind("--|", end - 1) + 3, end - all.rfind("--|", end - 1) - 3);
    };
    for (const bool hero : {true, false}) {
        CHECK_EQ(part({"No certain match", ""}, hero), "No certain match (off)|Find Cover...|Automatic Covers...");
        CHECK_EQ(part({"Cover saved from TIDAL, 1400 x 1400", "cover.jpg"}, hero), "Cover saved from TIDAL, 1400 x 1400 (off)|Find Cover...|Undo Saved Cover|Automatic Covers...");
        CHECK_EQ(part({"", "back.jpg", false}, hero), "Find Cover...|Undo Saved back.jpg|Automatic Covers...");
    }
}

TEST(selectedAlbumsAtWork) {
    for (const bool hero : {true, false}) {
        const std::string all = text(artMenu({.hero = hero, .selected = "12 of 34, 7 saved"}));   // also without a track
        CHECK(all.find("|Automatic Covers...|--|Selected albums: 12 of 34, 7 saved (off)|Stop Looking for Covers|--|Refresh|") != std::string::npos);
    }
    CHECK(artMenuChoice(item(artMenu({.selected = "0 of 1, 0 saved"}), "Stop Looking for Covers").id) == ArtMenuChoice{What::StopSelected});
}

TEST(choices) {
    const auto hero = artMenu({}), classic = artMenu({.hero = false});
    const auto chosen = [](const auto& menu, std::string_view title) { return artMenuChoice(item(menu, title).id); };
    CHECK(chosen(hero, "Hero View") == (ArtMenuChoice{What::View, static_cast<int>(ViewChoice::Hero)}));
    CHECK(chosen(hero, "Classic View") == (ArtMenuChoice{What::View, static_cast<int>(ViewChoice::Classic)}));
    CHECK(chosen(hero, "Artist") == (ArtMenuChoice{What::HeroType, 4}));
    CHECK(chosen(classic, "Artist") == (ArtMenuChoice{What::ClassicType, 4}));
    CHECK(chosen(hero, "Slideshow") == ArtMenuChoice{What::Slideshow});
    CHECK(chosen(hero, "30 Seconds") == (ArtMenuChoice{What::Interval, 30}));
    CHECK(chosen(hero, "Find Cover...") == ArtMenuChoice{What::FetchMissing});
    CHECK(chosen(hero, "Automatic Covers...") == ArtMenuChoice{What::Automatic});
    CHECK(chosen(artMenu({.album = {"", "cover.jpg"}}), "Undo Saved Cover") == ArtMenuChoice{What::Undo});
    CHECK(chosen(classic, "Refresh") == ArtMenuChoice{What::Refresh});
    CHECK(chosen(classic, "Album Art Preferences...") == ArtMenuChoice{What::Preferences});
    CHECK(artMenuChoice(0) == ArtMenuChoice{});
}
