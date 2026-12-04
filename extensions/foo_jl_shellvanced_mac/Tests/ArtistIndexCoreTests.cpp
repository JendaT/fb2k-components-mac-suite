#include "../../../shared/Tests/TestHarness.h"
#include "../src/Artists/ArtistIndexCore.h"
#include "../src/Artists/LabelCore.h"

using namespace artistindex;

int main() {
    g_context = "buildIndex";
    std::vector<TrackRow> rows = {
        {"Radice & Uyak", "", "X", "2020", 0},
        {"", "Armec", "Replication EP", "2019", 1},
        {"Various Artists", "Fele", "Comp", "2021", 2},
    };
    auto idx = buildIndex(rows);
    CHECK_EQ(idx.size(), 4, "four artists");
    if (idx.size() == 4) {
        CHECK(idx[0].name == "Armec", "sorted: Armec first");
        CHECK(idx[1].name == "Fele", "Fele second");
        CHECK(idx[2].name == "Radice", "Radice third");
        CHECK(idx[3].name == "Uyak", "Uyak fourth");
        CHECK(idx[0].ownedAlbums == std::vector<std::string>{"Replication EP"}, "Armec owned");
        CHECK(idx[1].ownedAlbums.empty(), "Fele owns nothing");
        CHECK(idx[1].appearsOnAlbums == std::vector<std::string>{"Comp"}, "Fele appears on Comp");
        CHECK(idx[2].ownedAlbums == std::vector<std::string>{"X"}, "Radice owned");
        CHECK(idx[3].ownedAlbums == std::vector<std::string>{"X"}, "Uyak owned");
        CHECK(idx[1].newestAlbum == "Comp", "appears-on newest fallback");
        CHECK(idx[2].trackIndices == std::vector<size_t>{0}, "Radice tracks");
    }
    for (auto& e : idx) CHECK(e.name != "Various Artists", "no VA entry");

    g_context = "labels";
    {
        labelcore::Lookup l;
        l.add("Quiet Label", "https://quiet.bandcamp.com", {"/m/a.mp3"});
        l.add("Mira Vale", "https://miravale.bandcamp.com", {});
        CHECK(l.labelFor("/m/a.mp3", "", "", "") == "Quiet Label", "a song of the lists");
        CHECK(l.labelFor("/m/b.mp3", "See http://x.org. Visit https://Quiet.bandcamp.com", "", "") == "Quiet Label", "a link in the comment");
        CHECK(l.labelFor("/m/b.mp3", "", "", "QUIET LABEL") == "Quiet Label", "a publisher tag, the list's spelling");
        CHECK(l.labelFor("/m/b.mp3", "https://other.bandcamp.com", "Big Corp Records", "").empty(), "a tag alone makes no label");
        CHECK(labelcore::hostIn("no link").empty(), "no link");

        auto idx = buildIndex({
            {"Jon Doe", "Jon Doe", "First", "2020", 0, false, "Quiet Label"},
            {"Various Artists", "Solo Act", "Comp", "2022", 1, false, "Quiet Label"},
            {"Mira Vale", "Mira Vale", "Own", "2021", 2, false, "Mira Vale"},
        });
        for (auto& e : idx) {
            if (e.name == "Quiet Label") {
                CHECK(e.ownedAlbums == (std::vector<std::string>{"First", "Comp"}), "everything the label released");
                CHECK(e.trackIndices == (std::vector<size_t>{0, 1}), "and its songs");
            }
            if (e.name == "Mira Vale") CHECK_EQ(e.trackIndices.size(), 1, "an artist selling their own music counts once");
        }
        CHECK_EQ(idx.size(), 4, "Jon Doe, Solo Act, Mira Vale and the label");
    }

    g_context = "newest";
    std::vector<TrackRow> r2 = {
        {"A", "A", "Old", "2001", 0}, {"A", "A", "New", "2010", 1},
        {"A", "A", "Tie", "2010", 2}, {"A", "A", "Old", "2001", 3},
    };
    auto i2 = buildIndex(r2);
    CHECK_EQ(i2.size(), 1, "one artist");
    if (!i2.empty()) {
        CHECK(i2[0].newestAlbum == "New", "max date, ties first seen");
        CHECK_EQ(i2[0].ownedAlbums.size(), 3, "albums deduped");
        CHECK_EQ(i2[0].trackIndices.size(), 4, "all tracks");
    }

    g_context = "appears-on";
    std::vector<TrackRow> r3 = {{"Boss", "Boss feat. Guest", "Album", "2015", 0}};
    auto i3 = buildIndex(r3);
    CHECK_EQ(i3.size(), 2, "owner plus guest");
    if (i3.size() == 2) {
        CHECK(i3[0].name == "Boss" && i3[0].appearsOnAlbums.empty(), "owner not appears-on");
        CHECK(i3[1].name == "Guest" && i3[1].appearsOnAlbums.size() == 1, "guest appears on");
    }

    g_context = "display name";
    const std::string upper = "KiLL\xCE\x94TK", lower = "Kill\xCE\xB4tk";
    std::vector<TrackRow> r4 = {
        {"", lower, "A", "2020", 0}, {"", lower, "B", "2020", 1}, {"", lower, "C", "2020", 2},
        {upper, upper, "D", "2021", 3},
    };
    auto i4 = buildIndex(r4);
    CHECK_EQ(i4.size(), 1, "case variants merge");
    if (i4.size() == 1) CHECK(i4[0].name == upper, "album-artist spelling wins");

    std::vector<TrackRow> r5 = {
        {"", upper, "A", "2020", 0}, {"", lower, "B", "2020", 1}, {"", lower, "C", "2020", 2},
    };
    auto i5 = buildIndex(r5);
    CHECK_EQ(i5.size(), 1, "merge without album artist");
    if (i5.size() == 1) CHECK(i5[0].name == lower, "most frequent spelling wins");
    g_context = "coArtists";
    {
        std::vector<TrackRow> r = {
            {"Maramba", "Kaikkialla", "Maramba - Various Tracks", "2018", 0},
            {"", "Kaikkialla Meets Yaminahua", "Solo", "2019", 1},
            {"", "Kaikkialla VS Maramba", "X", "2020", 2},
            {"Various Artists", "Kaikkialla", "Comp", "2021", 3},
            {"Popol Vuh Records", "Kaikkialla & Yaminahua", "Label", "2022", 4},
            {"Dub Selects", "Kaikkialla", "Comp", "2023", 5},
            {"Dub Selects", "T1", "Comp", "2023", 6}, {"Dub Selects", "T2", "Comp", "2023", 7},
            {"Dub Selects", "T3", "Comp", "2023", 8},
            {"Small Duo", "Kaikkialla", "Duo", "2024", 9},
        };
        auto co = buildCoArtists(r);
        const auto& k = co["kaikkialla"];
        CHECK(k.keys.count("maramba") && k.keys.count("yaminahua") && k.keys.count("smallduo"), "Kaikkialla co-artists");
        CHECK(!k.keys.count("popolvuhrecords"), "label by name not a co-artist");
        CHECK(!k.keys.count("dubselects"), "comp album artist over >= 4 track artists not a co-artist");
        CHECK(k.keys.count("maramba"), "collab tag kept");
        CHECK(!k.keys.count("kaikkialla") && !k.keys.count("variousartists"), "no self, no VA");
        CHECK(k.collabStrings.count("Kaikkialla VS Maramba") && k.collabStrings.count("Kaikkialla & Yaminahua"), "collab strings");
        CHECK(isLabelLikeName("Popol-Vuh Records") && isLabelLikeName("Unknown Artist") && !isLabelLikeName("Maramba"), "label-like names");
        CHECK(co["maramba"].keys.count("kaikkialla"), "symmetric");
        CHECK(co.find("nala") == co.end(), "stranger has none");
    }
    g_context = "coverProbeOrder";
    {
        std::vector<CoverProbeRow> p = {
            {"Old", "2010", 0}, {"New", "2022", 1}, {"New", "2022", 2}, {"Mid", "2015", 3}, {"", "2023", 4}, {"", "2009", 5},
        };
        auto o = coverProbeOrder(p, 6);
        CHECK(o == (std::vector<size_t>{4, 1, 3, 0, 5, 2}), "newest first, one per album, extras last");
        CHECK(coverProbeOrder(p, 2) == (std::vector<size_t>{4, 1}), "capped");
        CHECK(coverProbeOrder({}, 6).empty(), "empty");
    }
    g_context = "remote rows";
    {
        // Library tracks first (0, 1), then the streamed-only tracks of two albums (2..4): one album also
        // owned locally (a matched purchase), one only on Bandcamp.
        std::vector<TrackRow> r = {
            {"Armec", "Armec", "Replication EP", "2019", 0}, {"Armec", "Armec", "Replication EP", "2019", 1},
            {"Armec", "Armec", "Replication EP", "2019", 2},
            {"Armec", "Armec", "Streamed Only", "2021", 3}, {"Fele", "Fele", "Fele Solo", "2022", 4},
        };
        auto idx = buildIndex(r);
        CHECK_EQ(idx.size(), 2, "streamed-only artist appears");
        if (idx.size() == 2) {
            CHECK(idx[0].name == "Armec" && idx[1].name == "Fele", "Armec and Fele");
            CHECK_EQ(idx[0].ownedAlbums.size(), 2, "matched album is not counted twice");
            CHECK(idx[0].trackIndices == (std::vector<size_t>{0, 1, 2, 3}), "local and streamed tracks, no repeats");
            CHECK(idx[0].newestAlbum == "Streamed Only", "newest album can be streamed");
            CHECK(idx[1].ownedAlbums == std::vector<std::string>{"Fele Solo"}, "Fele owns the streamed album");
        }
    }
    g_context = "streamed spelling";
    {
        // Bandcamp spells the artist differently: only the library's spelling counts when there is one.
        TrackRow local{"JaguarVizions", "", "A", "2020", 0};
        TrackRow streamed{"Jaguar Vizions", "", "B", "2021", 1};
        streamed.streamed = true;
        auto a = buildIndex({local, streamed});
        CHECK_EQ(a.size(), 1, "one artist");
        if (a.size() == 1) CHECK(a[0].name == "JaguarVizions", "library spelling wins");
        auto b = buildIndex({streamed, local});
        CHECK_EQ(b.size(), 1, "one artist, streamed row first");
        if (b.size() == 1) CHECK(b[0].name == "JaguarVizions", "library spelling wins whatever the order");
        // Several streamed rows must not outvote one library row.
        TrackRow s2 = streamed; s2.trackIndex = 2;
        TrackRow s3 = streamed; s3.trackIndex = 3;
        auto c = buildIndex({streamed, s2, s3, local});
        if (c.size() == 1) CHECK(c[0].name == "JaguarVizions", "more streamed rows do not outvote the library");
        auto d = buildIndex({streamed, s2});
        CHECK_EQ(d.size(), 1, "streamed-only artist");
        if (d.size() == 1) CHECK(d[0].name == "Jaguar Vizions", "streamed spelling when no local song");
        if (a.size() == 1) CHECK(a[0].trackIndices == (std::vector<size_t>{0, 1}), "streamed songs still count");
    }

    g_context = "artistSongOrder";
    {
        // Album "B" is partly streamed: its songs must stay together, between the other albums.
        std::vector<SongOrderRow> r = {
            {"2021", "C", 1, 1},   // 0
            {"2019", "A", 1, 2},   // 1
            {"2020", "B", 1, 3},   // 2 local
            {"2020", "B", 1, 1},   // 3 streamed
            {"2019", "A", 1, 1},   // 4 streamed
            {"2020", "B", 1, 2},   // 5 streamed
        };
        auto o = artistSongOrder(r);
        CHECK((o == std::vector<size_t>{4, 1, 3, 5, 2, 0}), "albums stay in one piece, by date then track");
        std::vector<SongOrderRow> d = {{"2020", "B", 2, 1}, {"2020", "B", 1, 5}, {"2020", "b", 1, 2}};
        auto od = artistSongOrder(d);
        CHECK((od == std::vector<size_t>{2, 1, 0}), "album names compare without case; disc before track");
        CHECK(artistSongOrder({}).empty(), "empty");
        // Streamed songs have no disc (0), library songs usually disc 1: one album, track order.
        std::vector<SongOrderRow> m = {{"2020", "B", 1, 3}, {"2020", "B", 0, 1}, {"2020", "B", 1, 2}, {"2020", "B", 0, 4}};
        CHECK((artistSongOrder(m) == std::vector<size_t>{1, 2, 0, 3}), "missing disc counts as disc 1");
    }
    g_context = "label sellers";
    {
        using labelcore::SellerAlbum;
        CHECK(labelcore::hasLabelWord("Quiet Records") && labelcore::hasLabelWord("Moss Recs.") && labelcore::hasLabelWord("tape-label"), "label words");
        CHECK(labelcore::hasLabelWord("RECORDINGS of Dusk") && labelcore::hasLabelWord("Rec"), "label words: case, rec");
        CHECK(!labelcore::hasLabelWord("Recorder Quartet") && !labelcore::hasLabelWord("Labelle") && !labelcore::hasLabelWord("Prec"), "whole words only");
        std::vector<SellerAlbum> a = {
            {"Dune Solo", "Dune Solo", {"Dune Solo"}, false},                         // own page
            {"Sectio Official Music", "Sectio", {"Sectio"}, false},                   // own page, longer name
            {"Mosswood", "Pia Lane", {"Pia Lane", "Ode"}, false},                     // sells others: b
            {"Flag Marked", "Zed", {"Zed"}, true},                                    // marked: a
            {"Tiny Recs.", "Tiny Recs.", {"Tiny Recs."}, false},                      // name: c
            {"Various Artists", "Zed", {"Zed"}, false},                               // never a label
            {"", "Ghost", {"Ghost"}, false},                                          // no seller
            {"Bare Page", "", {}, false},                                             // nothing to compare
            {"Mosswood", "Pia Lane", {"Pia Lane"}, false},                            // again
            {"A Page", "Q", {"Q"}, false},                                            // "q" is not part of "apage"
        };
        auto l = labelcore::labelSellers(a);
        CHECK((l.names == std::vector<std::string>{"Mosswood", "Flag Marked", "Tiny Recs.", "A Page"}), "labels, first seen first");
        CHECK(l.keys.count("mosswood") && l.keys.count("flagmarked") && l.keys.count("tinyrecs") && !l.keys.count("dunesolo"), "label keys");
        CHECK(!l.keys.count("sectioofficialmusic") && !l.keys.count("barepage"), "own page and unknown are not labels");
        std::vector<SellerAlbum> mixed = {
            {"Dune Solo", "Dune Solo", {"Dune Solo"}, false},
            {"Dune Solo", "Comp", {"Other One"}, false},   // one album of others is enough
        };
        CHECK(labelcore::labelSellers(mixed).keys.count("dunesolo") == 1, "any album of others makes a label");
        std::vector<SellerAlbum> joint = {{"Pia Lane", "Pia Lane & Ode", {"Ode"}, false}};
        CHECK(labelcore::labelSellers(joint).names.empty(), "a joint credit names the seller");
        CHECK(labelcore::labelSellers({}).names.empty(), "no albums");

        labelcore::Labels lab = labelcore::labelSellers({
            {"Mosswood", "Pia Lane", {"Pia Lane"}, false}, {"Zed Tapes", "Zed", {"Zed"}, true}, {"Far Label", "X", {"X"}, true}});
        std::vector<std::string> names = {"Ada", "Mosswood", "Pia Lane", "Zed Tapes"};
        auto sec = labelcore::sidebarSections(names, lab, {"zedtapes", "ada"});
        CHECK((sec.artists == std::vector<std::string>{"Ada", "Pia Lane", "Zed Tapes"}), "a credited label is an artist too");
        CHECK((sec.labels == std::vector<std::string>{"Far Label", "Mosswood", "Zed Tapes"}), "labels sorted, missing ones added");
        auto none = labelcore::sidebarSections(names, labelcore::Labels{}, {});
        CHECK(none.artists == names && none.labels.empty(), "no labels: everyone is an artist");
    }
    TEST_MAIN_END();
}
