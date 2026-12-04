//
//  WishlistCoreTests.cpp
//  foo_jl_shellvanced_mac
//
//  Unit tests for WishlistCore (which names the wishlist knows, the label shown next to an artist,
//  the artist page subtitle) and the sidebar's pinned rows in ShellCore. Pure C++.
//

#include "../src/Core/WishlistCore.h"
#include "../src/Core/ShellCore.h"
#include "TestHarness.h"

#include <string>
#include <vector>

using namespace wishlistcore;

static Entry entry(const char* artist, const char* seller, std::vector<std::string> trackArtists = {}, bool matched = false) {
    return {artist, seller, std::move(trackArtists), matched};
}

static void testCountFor() {
    g_context = "countFor";
    const std::vector<Entry> list = {
        entry("Mira Vale", "Quiet Label"),
        entry("Other Band", "Quiet Label"),
        entry("Mira Vale & Friend", "Mira Vale"),
        entry("Various Artists", "Quiet Label", {"Solo Act", "Mira Vale"}),
        entry("Mira Vale", "Quiet Label", {}, true),   // already on this Mac
    };
    CHECK_EQ(countFor("Mira Vale", list), 3, "artist, joint artist and track artist; the matched one is left out");
    CHECK_EQ(countFor("quiet label", list), 3, "label by seller, case does not matter");
    CHECK_EQ(countFor("Solo Act", list), 1, "track artist");
    CHECK_EQ(countFor("Nobody", list), 0, "unknown name");
    CHECK_EQ(countFor("", list), 0, "empty name");
    CHECK_EQ(countFor("Mira Vale", {}), 0, "empty wishlist");
}

static void testKnownNameFor() {
    g_context = "knownNameFor";
    const std::vector<Entry> list = {
        entry("Café Tacvba Jr", "Sello Uno"),
        entry("Mira Vale feat. Jon Doe", "Quiet Label", {"Jon Doe"}),
    };
    CHECK(knownNameFor("sello uno", list) == "Sello Uno", "seller spelling of the wishlist");
    CHECK(knownNameFor("MIRA VALE", list) == "Mira Vale", "first artist of a joint credit");
    CHECK(knownNameFor("jon doe", list) == "Jon Doe", "second artist of a joint credit");
    CHECK(knownNameFor("Nobody", list).empty(), "unknown");
    CHECK(knownNameFor("", list).empty(), "empty");
    const std::vector<Entry> onMac = {entry("Mira Vale", "Quiet Label", {}, true)};
    CHECK(knownNameFor("Mira Vale", onMac).empty(), "an album already on this Mac gives no wishlist name");
}

static void testArtistsOnlyInWishlist() {
    g_context = "artistsOnlyInWishlist";
    const std::vector<Entry> list = {
        entry("Mira Vale", "Quiet Records", {"Mira Vale", "Mira Vale"}),
        entry("Jon Doe & MIRA VALE (Live in Oslo & Bergen)", "Jon Doe", {"Jon Doe & MIRA VALE (Live in Oslo & Bergen)"}),
        entry("Various Artists", "Quiet Records", {"Solo Act"}),
        entry("Compiled by Ann Lee", "Quiet Records", {"Solo Act", "Other Act"}),
        entry("Quiet Records", "Quiet Records", {"Quiet Records"}),
        entry("Owned Artist", "Quiet Records", {"Owned Artist"}),
        entry("On This Mac", "Quiet Records", {"On This Mac"}, true),
    };
    const std::vector<std::string> names = artistsOnlyInWishlist(list, {artistnames::artistKey("owned artist")});
    CHECK(names == (std::vector<std::string>{"Mira Vale", "Quiet Records", "Jon Doe"}),
          "album artists credited on a song and sellers, once each: no compilers, bracketed text, library artists or local albums");
    CHECK(artistsOnlyInWishlist({}, {}).empty(), "empty wishlist");
    CHECK(albumsBy("mira vale", list) == (std::vector<size_t>{0, 1}), "albums credited to the artist");
    CHECK_EQ(albumsBy("quiet records", {entry("Mira Vale", "Quiet Records"), entry("Jon Doe", "Quiet Records")}).size(), 2, "a label: what it sells");
    CHECK(albumsBy("On This Mac", list).empty(), "not the albums on this Mac");
}

static void testLabelToShow() {
    g_context = "labelToShow";
    CHECK(labelToShow("Mira Vale", "Quiet Label") == "Quiet Label", "a label that differs");
    CHECK(labelToShow("Mira Vale", "").empty(), "no seller");
    CHECK(labelToShow("Mira Vale", "   ").empty(), "blank seller");
    CHECK(labelToShow("Mira Vale", "mira vale").empty(), "seller is the artist");
    CHECK(labelToShow("Mira Vale & Jon Doe", "Jon Doe").empty(), "seller is one of the artists");
    CHECK(labelToShow("", "Quiet Label") == "Quiet Label", "no artist");
    CHECK(labelToShow("Various Artists", "Quiet Label") == "Quiet Label", "compilation");
    CHECK(labelToShow("Mira Vale", "  Quiet Label ") == "Quiet Label", "trimmed");
}

static void testSubtitle() {
    g_context = "artistSubtitle";
    CHECK(artistSubtitle(3, 40, 0) == "3 albums \xC2\xB7 40 tracks", "library only");
    CHECK(artistSubtitle(1, 1, 0) == "1 album \xC2\xB7 1 track", "singular");
    CHECK(artistSubtitle(3, 40, 2) == "3 albums \xC2\xB7 40 tracks \xC2\xB7 2 in your wishlist", "library and wishlist");
    CHECK(artistSubtitle(0, 0, 3) == "3 albums in your wishlist", "wishlist only");
    CHECK(artistSubtitle(0, 0, 1) == "1 album in your wishlist", "wishlist only, one");
    CHECK(artistSubtitle(0, 0, 0) == "Nothing in your wishlist", "nothing at all");
    CHECK(artistSubtitle(0, 5, 0) == "0 albums \xC2\xB7 5 tracks", "songs without a whole album stay as they were");
}

static void testHomeRows() {
    using namespace shellcore;
    g_context = "homeRows";
    CHECK(homeRows(false, false) == std::vector<DestKind>({DestKind::Albums}), "albums only");
    CHECK(homeRows(true, false) == std::vector<DestKind>({DestKind::Albums, DestKind::Bandcamp}), "with Bandcamp");
    CHECK(homeRows(true, true) == std::vector<DestKind>({DestKind::Albums, DestKind::Bandcamp, DestKind::Wishlist}), "with wishlist");
    CHECK(homeRows(false, true) == std::vector<DestKind>({DestKind::Albums, DestKind::Wishlist}), "wishlist without Bandcamp rows");
    const auto rows = homeRows(true, true);
    CHECK_EQ(homeRowIndex(rows, DestKind::Wishlist), 2, "wishlist is third");
    CHECK_EQ(homeRowIndex(rows, DestKind::Albums), 0, "albums is first");
    CHECK_EQ(homeRowIndex(homeRows(true, false), DestKind::Wishlist), -1, "no wishlist row");
    CHECK_EQ(homeRowIndex(rows, DestKind::Artist), -1, "not a pinned kind");
    CHECK(std::string(homeRowKey(DestKind::Albums)) == "1", "cmd 1");
    CHECK(std::string(homeRowKey(DestKind::Bandcamp)) == "2", "cmd 2");
    CHECK(std::string(homeRowKey(DestKind::Wishlist)) == "3", "cmd 3");
    CHECK_EQ(static_cast<int>(DestKind::Bandcamp), 6, "persisted value of Bandcamp");
    CHECK_EQ(static_cast<int>(DestKind::Wishlist), 7, "persisted value of Wishlist");
}

int main() {
    testCountFor();
    testKnownNameFor();
    testArtistsOnlyInWishlist();
    testLabelToShow();
    testSubtitle();
    testHomeRows();
    TEST_MAIN_END();
}
