#include "TestHarness.h"
#include "../src/Core/MatchCore.h"

using namespace bcmatch;

static Song S(const char* title, int number = 0, double dur = 0, const char* artist = "") {
    Song s; s.title = title; s.artist = artist; s.number = number; s.duration = dur;
    return s;
}
static Album A(const char* title, const char* artist, std::vector<Song> songs) {
    Album a; a.title = title; a.artist = artist; a.songs = std::move(songs);
    return a;
}

int main() {
    g_context = "fold";
    CHECK(fold("Jaguar Vizions") == fold("JaguarVizions"), "spaces ignored");
    CHECK(fold("★") != fold("☆"), "symbols stay distinct");
    CHECK(fold("Ætna") == fold("ætna"), "case folded");
    CHECK(fold("東京") != fold("大阪"), "scripts stay distinct");
    CHECK(!fold("  ★ ").empty(), "non-empty fold for symbols");
    CHECK(fold("   ").empty(), "blank stays blank");

    g_context = "albumKey";
    CHECK(albumKey("Replication EP") == albumKey("Replication"), "trailing EP");
    CHECK(albumKey("Sanathana [ EP ]") == albumKey("Sanathana"), "bracketed EP");
    CHECK(albumKey("EP") == fold("EP"), "EP alone is kept");
    CHECK(albumKey("Deep") != albumKey("De"), "EP only as a whole word");
    CHECK(albumKey("Sleep") == fold("Sleep"), "word ending in ep");
    CHECK(albumKey("ep") == fold("ep"), "lowercase alone");
    CHECK(albumKey("Replication (ep)") == albumKey("Replication"), "lowercase in parens");

    g_context = "songKey";
    CHECK(songKey("01 - Armec - Sozin", "Armec") == songKey("Sozin", "Armec"), "number and artist prefix");
    CHECK(songKey("1999", "Prince") == fold("1999"), "numeric title kept");
    CHECK(songKey("7 Rings", "Ariana") == fold("7 Rings"), "number word kept");
    CHECK(songKey("02. Sozin", "Armec") == songKey("Sozin", "Armec"), "dot number");
    CHECK(songKey("Armec - Sozin", "Other") == fold("Armec - Sozin"), "other artist prefix kept");

    g_context = "matchAlbum";
    {
        Album remote = A("Replication EP", "Armec", {S("One", 1), S("Two", 2), S("Three", 3), S("Four", 4), S("Five", 5)});
        Album local = A("Replication", "armec", {S("01 - Armec - One", 1), S("Three", 3), S("Five", 5), S("Other", 9)});
        AlbumMatch m = matchAlbum(remote, {local});
        CHECK_EQ(m.localAlbum, 0, "album found");
        CHECK_EQ(m.songs.size(), 5, "one entry per remote song");
        if (m.songs.size() == 5) {
            CHECK_EQ(m.songs[0], 0, "song 1");
            CHECK_EQ(m.songs[1], -1, "song 2 missing");
            CHECK_EQ(m.songs[2], 1, "song 3");
            CHECK_EQ(m.songs[3], -1, "song 4 missing");
            CHECK_EQ(m.songs[4], 2, "song 5");
        }
    }
    {
        Album remote = A("Replication", "Armec", {S("One", 1), S("Two", 2)});
        Album local = A("Replication", "Armec", {S("Alpha", 7, 10), S("Beta", 8, 20)});
        AlbumMatch m = matchAlbum(remote, {local});
        CHECK_EQ(m.localAlbum, -1, "same album, no matching song");
        CHECK_EQ(m.songs.size(), 2, "songs sized");
    }
    {
        Album remote = A("Compilation", "Various", {S("A"), S("B"), S("C"), S("D")});
        Album two = A("Compilation", "Someone", {S("A"), S("B"), S("X")});
        Album one = A("Compilation", "Someone", {S("A"), S("Y")});
        CHECK_EQ(matchAlbum(remote, {two}).localAlbum, 0, "different artist, 2 of 4");
        CHECK_EQ(matchAlbum(remote, {one}).localAlbum, -1, "different artist, 1 of 4");
    }
    {
        Album remote = A("Compilation", "Various", {S("A"), S("B"), S("C"), S("D")});
        Album other = A("Another Album", "Various", {S("A"), S("B"), S("C"), S("D")});
        CHECK_EQ(matchAlbum(remote, {other}).localAlbum, -1, "different titles never match");
        Album sameArtist = A("Different", "X", {S("A"), S("B")});
        Album r2 = A("Original", "X", {S("A"), S("B")});
        CHECK_EQ(matchAlbum(r2, {sameArtist}).localAlbum, -1, "different titles, same artist, all songs");
    }
    {
        Album remote = A("T", "X", {S("Remote name", 3, 200.0)});
        Album close = A("T", "X", {S("Local name", 3, 201.9)});
        Album far = A("T", "X", {S("Local name", 3, 202.5)});
        CHECK_EQ(matchAlbum(remote, {close}).localAlbum, 0, "number and length within 2 s");
        CHECK_EQ(matchAlbum(remote, {far}).localAlbum, -1, "length differs by 2.5 s");
    }
    {
        Album remote = A("T", "X", {S("Same"), S("Same")});
        Album local = A("T", "X", {S("Same")});
        AlbumMatch m = matchAlbum(remote, {local});
        CHECK_EQ(m.localAlbum, 0, "duplicate titles still match");
        if (m.songs.size() == 2) CHECK(m.songs[0] == 0 && m.songs[1] == -1, "a local song is used once");
    }
    {
        Album remote = A("T", "X", {S("A"), S("B"), S("C")});
        Album e1 = A("T", "X", {S("A")});
        Album e2 = A("T", "X", {S("A"), S("B"), S("C")});
        CHECK_EQ(matchAlbum(remote, {e1, e2}).localAlbum, 1, "edition with more matches wins");
        CHECK_EQ(matchAlbum(remote, {}).localAlbum, -1, "no locals");
    }

    TEST_MAIN_END();
}
