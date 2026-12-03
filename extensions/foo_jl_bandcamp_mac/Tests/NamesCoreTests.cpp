#include "TestHarness.h"
#include "../src/Core/NamesCore.h"

using namespace bcnames;

static SongIn S(const char* title, const char* artist, int n) { SongIn s; s.title = title; s.artist = artist; s.number = n; return s; }

int main() {
    g_context = "track numbers";
    {
        AlbumOut o = cleanNames("Disc", "Zorbo", "", {S("Alpha", "1.Zorbo", 1), S("Beta", "10. Zorbo", 10),
                                                      S("01 - Gamma", "Zorbo", 1), S("03.Delta", "Zorbo", 3)});
        CHECK(o.songs[0].artist == "Zorbo" && o.songs[1].artist == "Zorbo", "artist numbers removed");
        CHECK(o.songs[2].title == "Gamma" && o.songs[3].title == "Delta", "title numbers removed");
        AlbumOut k = cleanNames("Disc", "Zorbo", "", {S("808 State", "2 Unlimited", 2), S("2.Other", "Zorbo", 5)});
        CHECK(k.songs[0].title == "808 State" && k.songs[0].artist == "2 Unlimited", "real names survive");
        CHECK(k.songs[1].title == "2.Other", "other number stays");
    }

    g_context = "title split";
    {
        AlbumOut o = cleanNames("Disc", "Zorbo", "", {S("Zorbo - Song", "Zorbo", 1)});
        CHECK(o.songs[0].title == "Song" && o.songs[0].artist == "Zorbo", "album artist prefix");
        o = cleanNames("Disc", "Zorbo", "", {S("Zorbo & Pim - Song", "Zorbo", 1)});
        CHECK(o.songs[0].title == "Song" && o.songs[0].artist == "Zorbo & Pim", "collaboration");
        o = cleanNames("Disc", "Zorbo", "", {S("Pim - Song", "Zorbo", 1), S("Other", "Zorbo", 2)});
        CHECK(o.songs[0].title == "Pim - Song", "plain album does not split");
        o = cleanNames("Disc", "Zorbo", "", {S("Pim - One", "Zorbo", 1), S("Quu - Two", "Zorbo", 2), S("Rax - Three", "Zorbo", 3)});
        CHECK(o.songs[1].artist == "Quu" && o.songs[1].title == "Two", "3 songs, 2 different X");
        o = cleanNames("Disc", "Zorbo", "", {S("Pim - One", "Zorbo", 1), S("Pim - Two", "Zorbo", 2), S("Pim - Three", "Zorbo", 3)});
        CHECK(o.songs[1].title == "Pim - Two", "one X is no compilation");
        o = cleanNames("Disc", "Zorbo", "", {S("Pim - One", "Zorbo", 1), S("Quu - Two", "Zorbo", 2), S("Intro: Three - Four", "Zorbo", 3)});
        CHECK(o.songs[0].title == "Pim - One", "colon X blocks compilation");
        o = cleanNames("Disc", "Foo Records", "", {S("Pim - One", "Foo Records", 1), S("Bonus track - Two", "Foo Records", 2),
                                                  S("Quu - Full Mix", "Foo Records", 3)});
        CHECK(o.songs[0].artist == "Pim" && o.songs[0].title == "One", "label word is a compilation");
        CHECK(o.songs[1].title == "Bonus track - Two" && o.songs[2].title == "Quu - Full Mix", "never split cases");
        o = cleanNames("Disc", "Foo Crew", "", {S("Pim - One", "Pim", 1)});
        CHECK(o.songs[0].title == "Pim - One", "own artist is not a repeat");
    }

    g_context = "various";
    {
        const char* vas[] = {"V.A", "VA", "V/A", "Various", "Various Artists", "Various Artists / Compiled by Nux",
                             "Compiled by Nux", "Complied by Nux", "by Nux Clan"};
        for (const char* v : vas) {
            CHECK(isVaLike(v), v);
            CHECK(cleanNames("D", v, "Foo Label", {}).artist == "Foo Label", "label shown");
            CHECK(cleanNames("D", v, "", {}).artist == "Various Artists", "no label");
            CHECK(cleanNames("D", v, "V.A", {}).artist == "Various Artists", "VA-like label");
        }
        CHECK(!isVaLike("Zorbo") && !isVaLike("Byrd") && !isVaLike("Variousness"), "ordinary names");
        AlbumOut o = cleanNames("D", "V.A", "Foo Label", {S("Pim - One", "V.A", 1), S("Quu - Two", "V.A", 2), S("Plain", "V.A", 3)});
        CHECK(o.songs[0].artist == "Pim" && o.songs[0].title == "One", "VA split");
        CHECK(o.songs[2].artist == "Foo Label", "repeating VA artist becomes the label");
        o = cleanNames("D", "by Nux Clan", "", {S("Plain", "by Nux Clan", 1)});
        CHECK(o.songs[0].artist == "Various Artists", "by-artist song");
    }

    g_context = "spelling";
    {
        AlbumOut o = cleanNames("D", "V.A", "", {S("One", "Marbela", 1), S("Two", "Marbella", 2), S("Three", "Marbella & Pim", 3), S("Four", "Marbela feat. Pim", 4), S("Five", "Marbella", 5)});
        CHECK(o.songs[0].artist == "Marbella" && o.songs[3].artist == "Marbella feat. Pim", "frequent spelling wins");
        o = cleanNames("D", "Marbela", "", {S("One", "Marbella", 1), S("Two", "Marbela", 2)});
        CHECK(o.artist == "Marbela" && o.songs[0].artist == "Marbela", "tie: album artist");
        o = cleanNames("D", "Complied by Marbella & Pim", "", {S("One", "Marbela, Quu", 1), S("Two", "Marbella & Pim", 2)});
        CHECK(o.songs[0].artist == "Marbella, Quu", "tie: credited compiler wins");
        o = cleanNames("D", "V.A", "", {S("One", "Moon", 1), S("Two", "Mon", 2)});
        CHECK(o.songs[0].artist == "Moon" && o.songs[1].artist == "Mon", "short names untouched");
    }

    g_context = "album title";
    {
        CHECK(cleanNames("Zorbo - Disc", "Zorbo", "", {}).title == "Disc", "artist prefix removed");
        CHECK(cleanNames("Pim - Disc", "Zorbo", "", {}).title == "Pim - Disc", "other prefix kept");
    }
    {
        // One title typed "X -Y" must not stop the whole compilation from being split.
        const auto a = bcnames::cleanNames("Night Sampler", "Host", "", {
            {"Amber - One", "Host", 1}, {"Birch -Two", "Host", 2}, {"Cedar - Three", "Host", 3}});
        CHECK(a.songs[1].artist == "Birch" && a.songs[1].title == "Two", "missing space after the dash");
        CHECK(a.songs[2].artist == "Cedar" && a.songs[2].title == "Three", "the others are split too");
        const auto b = bcnames::cleanNames("Solo", "Host", "", {{"Lo-Fi Morning", "Host", 1}});
        CHECK(b.songs[0].title == "Lo-Fi Morning", "a hyphen inside a word stays");
    }

    TEST_MAIN_END();
}
