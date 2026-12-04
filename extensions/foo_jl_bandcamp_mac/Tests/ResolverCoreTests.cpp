#include "TestHarness.h"
#include "../src/Core/ResolverCore.h"

using namespace bcresolve;

static RemoteSong RS(const char* path, const char* title, int number) {
    RemoteSong s; s.path = path; s.title = title; s.artist = "Armec"; s.number = number; s.duration = 100;
    return s;
}
static RemoteAlbum remoteAlbum() {
    RemoteAlbum r; r.id = "a:1"; r.title = "Replication EP"; r.artist = "Armec"; r.year = "2020"; r.genre = "Techno";
    r.songs = {RS("bandcamp://track/1", "One", 1), RS("bandcamp://track/2", "Two", 2), RS("bandcamp://track/3", "Three", 3)};
    return r;
}
static LocalSong LS(const char* path, const char* title, int number, int subsong = 0) {
    LocalSong s; s.path = path; s.subsong = subsong; s.song.title = title; s.song.number = number; s.song.duration = 100;
    return s;
}
static LocalAlbum localAlbum(std::vector<LocalSong> songs, const char* artist = "armec") {
    LocalAlbum l; l.title = "Replication"; l.artist = artist; l.year = "2019"; l.songs = std::move(songs);
    return l;
}

int main() {
    g_context = "isLocalPath";
    CHECK(isLocalPath("/Users/a/b.flac"), "plain path");
    CHECK(isLocalPath("file:///Users/a/b.flac"), "file scheme");
    CHECK(isLocalPath("mac-volume://abc/b.flac"), "mac-volume scheme");
    CHECK(!isLocalPath("bandcamp://track/1"), "bandcamp");
    CHECK(!isLocalPath("http://x/y.mp3"), "http");
    CHECK(!isLocalPath("cdda://1"), "cdda");

    g_context = "nothing local";
    {
        auto out = resolve({remoteAlbum()}, {});
        CHECK_EQ(out.size(), 1, "one album");
        CHECK(!out[0].matched, "not matched");
        CHECK_EQ(out[0].tracks.size(), 3, "three tracks");
        CHECK(out[0].title == "Replication EP" && out[0].artist == "Armec" && out[0].year == "2020", "bandcamp values");
        CHECK(out[0].genre == "Techno" && out[0].id == "a:1", "genre and id");
        for (const Track& t : out[0].tracks) CHECK(!t.local && t.path.rfind("bandcamp://", 0) == 0, "streamed");
    }

    g_context = "everything local";
    {
        auto out = resolve({remoteAlbum()}, {localAlbum({LS("/m/1.flac", "One", 1), LS("/m/2.flac", "Two", 2), LS("/m/3.flac", "Three", 3)})});
        CHECK(out[0].matched, "matched");
        CHECK(out[0].tracks[0].local && out[0].tracks[0].path == "/m/1.flac", "song 1 local path");
        CHECK(out[0].tracks[1].local && out[0].tracks[1].path == "/m/2.flac", "song 2 local path");
        CHECK(out[0].tracks[2].local && out[0].tracks[2].path == "/m/3.flac", "song 3 local path");
        CHECK(out[0].tracks[0].title == "One", "remote title kept");
    }

    g_context = "some local";
    {
        auto out = resolve({remoteAlbum()}, {localAlbum({LS("/m/1.flac", "One", 1), LS("/m/9.flac", "Other", 9)})});
        CHECK(out[0].matched, "matched");
        CHECK(out[0].tracks[0].local, "song 1 local");
        CHECK(!out[0].tracks[1].local && out[0].tracks[1].path == "bandcamp://track/2", "song 2 streamed");
        CHECK(!out[0].tracks[2].local, "song 3 streamed");
    }

    g_context = "local names";
    {
        auto out = resolve({remoteAlbum()}, {localAlbum({LS("/m/1.flac", "One", 1), LS("/m/2.flac", "Two", 2)}, "Various Artists")});
        CHECK(out[0].matched, "matched");
        CHECK(out[0].title == "Replication", "local title");
        CHECK(out[0].artist == "Various Artists", "local artist");
        CHECK(out[0].year == "2019", "local year");
        CHECK(out[0].genre == "Techno", "genre stays");
    }

    g_context = "subsong";
    {
        auto out = resolve({remoteAlbum()}, {localAlbum({LS("/m/all.cue", "One", 1, 2), LS("/m/2.flac", "Two", 2)})});
        CHECK(out[0].matched, "album still matched");
        CHECK(!out[0].tracks[0].local && out[0].tracks[0].path == "bandcamp://track/1", "subsong counts as no match");
        CHECK(out[0].tracks[1].local, "other song local");
    }

    g_context = "order";
    {
        RemoteAlbum other = remoteAlbum(); other.id = "a:2"; other.title = "Else";
        auto out = resolve({other, remoteAlbum()}, {localAlbum({LS("/m/1.flac", "One", 1)})});
        CHECK_EQ(out.size(), 2, "two albums");
        CHECK(out[0].id == "a:2" && !out[0].matched, "first unmatched");
        CHECK(out[1].id == "a:1" && out[1].matched, "second matched");
    }

    g_context = "one local album, two claims";
    {
        auto mk = [](const char* id, const char* title, const char* p1, const char* p2) {
            RemoteAlbum r; r.id = id; r.title = title; r.artist = "Armec"; r.year = "2020";
            r.songs = {RS(p1, "One", 1), RS(p2, "Two", 2)};
            return r;
        };
        auto loc = [](const char* title, const char* p1, const char* p2) {
            LocalAlbum l; l.title = title; l.artist = "Armec"; l.year = "2019";
            l.songs = {LS(p1, "One", 1), LS(p2, "Two", 2)};
            return l;
        };
        RemoteAlbum x = mk("a:x", "X", "bandcamp://track/1", "bandcamp://track/2");
        RemoteAlbum xep = mk("a:xep", "X EP", "bandcamp://track/3", "bandcamp://track/4");
        for (int order = 0; order < 2; order++) {
            std::vector<RemoteAlbum> remotes = order == 0 ? std::vector<RemoteAlbum>{x, xep} : std::vector<RemoteAlbum>{xep, x};
            auto out = resolve(remotes, {loc("X", "/m/1.flac", "/m/2.flac")});
            const Published& px = out[order == 0 ? 0 : 1];
            const Published& pe = out[order == 0 ? 1 : 0];
            CHECK(px.id == "a:x" && px.matched && px.tracks[0].local, "X wins the local album");
            CHECK(pe.id == "a:xep" && !pe.matched, "X EP unmatched");
            CHECK(pe.title == "X EP" && pe.year == "2020", "X EP keeps its own values");
            CHECK(!pe.tracks[0].local && pe.tracks[0].path == "bandcamp://track/3", "X EP streams");
        }
        {
            auto out = resolve({x, xep}, {loc("X", "/m/1.flac", "/m/2.flac"), loc("X EP", "/m/3.flac", "/m/4.flac")});
            CHECK(out[0].matched && out[0].tracks[0].path == "/m/1.flac", "X gets its own");
            CHECK(out[1].matched && out[1].tracks[0].path == "/m/3.flac", "X EP gets its own");
            // the same with the local albums in the other order
            auto rev = resolve({x, xep}, {loc("X EP", "/m/3.flac", "/m/4.flac"), loc("X", "/m/1.flac", "/m/2.flac")});
            CHECK(rev[0].tracks[0].path == "/m/1.flac" && rev[1].tracks[0].path == "/m/3.flac", "local order irrelevant");
        }
        {
            auto out = resolve({xep, x}, {loc("X", "/m/1.flac", "/m/2.flac")});
            std::vector<std::string> seen;
            bool dup = false;
            for (const Published& p : out) for (const Track& t : p.tracks) if (t.local) {
                for (const std::string& q : seen) if (q == t.path) dup = true;
                seen.push_back(t.path);
            }
            CHECK(!dup, "no local path in two albums");
        }
    }
    g_context = "library order";
    {
        auto edition = [](const char* p1, const char* p2, const char* year) {
            LocalAlbum l; l.title = "Replication"; l.artist = "armec"; l.year = year;
            l.songs = {LS(p1, "One", 1), LS(p2, "Two", 2)};
            return l;
        };
        LocalAlbum a = edition("/m/a/1.flac", "/m/a/2.flac", "2019");
        LocalAlbum b = edition("/m/b/1.flac", "/m/b/2.flac", "2021");
        auto ab = resolve({remoteAlbum()}, {a, b});
        auto ba = resolve({remoteAlbum()}, {b, a});
        CHECK(ab[0].tracks[0].path == ba[0].tracks[0].path, "same path in both orders");
        CHECK(ab[0].tracks[1].path == ba[0].tracks[1].path, "same second path in both orders");
        CHECK(ab[0].year == ba[0].year, "same year in both orders");

        LocalAlbum twin = localAlbum({LS("/m/z.flac", "One", 1), LS("/m/y.flac", "One", 1)});
        LocalAlbum twinRev = localAlbum({LS("/m/y.flac", "One", 1), LS("/m/z.flac", "One", 1)});
        auto t1 = resolve({remoteAlbum()}, {twin});
        auto t2 = resolve({remoteAlbum()}, {twinRev});
        CHECK(t1[0].tracks[0].path == t2[0].tracks[0].path, "same title twice: same path in both orders");
        CHECK(t1[0].tracks[0].path == "/m/y.flac", "the lower path wins");
    }
    g_context = "merge duplicates";
    {
        auto album = [](const char* id, const char* title, const char* artist, int corrections, int songs) {
            RemoteAlbum r; r.id = id; r.title = title; r.artist = artist; r.corrections = corrections;
            for (int i = 0; i < songs; i++) { RemoteSong s; s.path = std::string(id) + "/" + std::to_string(i); s.duration = 100 + i * 10; r.songs.push_back(s); }
            return r;
        };
        auto two = mergeDuplicates({album("a:9", "Disc", "Zorbo", 2, 4), album("a:3", "Other title", "ZORBO", 2, 4)});
        CHECK(two.size() == 1 && two[0].id == "a:3", "tie: lowest id");
        two = mergeDuplicates({album("a:9", "Disc", "Zorbo", 0, 4), album("a:3", "Disc", "Zorbo", 2, 4)});
        CHECK(two.size() == 1 && two[0].id == "a:9", "fewer corrections wins");
        two = mergeDuplicates({album("a:1", "Disc", "Zorbo", 0, 4), album("a:2", "Disc", "Zorbo", 0, 5)});
        CHECK(two.size() == 2, "different song counts");
        RemoteAlbum shifted = album("a:2", "Disc", "Zorbo", 0, 4); shifted.songs[2].duration += 3;
        CHECK(mergeDuplicates({album("a:1", "Disc", "Zorbo", 0, 4), shifted}).size() == 2, "lengths differ");
        shifted.songs[2].duration -= 2;
        CHECK(mergeDuplicates({album("a:1", "Disc", "Zorbo", 0, 4), shifted}).size() == 1, "lengths within 2 s");
        CHECK(mergeDuplicates({album("a:1", "Disc", "Zorbo", 0, 2), album("a:2", "Else", "Zorbo", 0, 2)}).size() == 2, "short: titles differ");
        CHECK(mergeDuplicates({album("a:1", "Disc EP", "Zorbo", 0, 2), album("a:2", "Disc", "Zorbo", 0, 2)}).size() == 1, "short: EP ignored");
        CHECK(mergeDuplicates({album("a:1", "Disc", "Zorbo", 0, 4), album("a:2", "Disc", "Pim", 0, 4)}).size() == 2, "other artist");
        CHECK(mergeDuplicates({album("a:1", "Disc", "Zorbo", 0, 0), album("a:2", "Disc", "Zorbo", 0, 0)}).size() == 2, "empty albums stay");
    }
    g_context = "seller links";
    {
        CHECK(sellerUrlOf("https://foo.bandcamp.com/album/x") == "https://foo.bandcamp.com", "seller url");
        CHECK(sellerUrlOf("https://music.example.org/album/x?y=1") == "https://music.example.org", "custom domain");
        CHECK(sellerUrlOf("").empty() && sellerUrlOf("nonsense").empty(), "unknown");
        RemoteAlbum a = remoteAlbum(); a.url = "https://foo.bandcamp.com/album/x"; a.seller = "Foo";
        std::vector<Published> p = publish({a}, {}, {});
        CHECK(p[0].url == a.url && p[0].seller == "Foo" && p[0].sellerUrl == "https://foo.bandcamp.com", "published carries links");
        RemoteAlbum k = remoteAlbum(); k.id = "a:1"; k.songs = {RS("p1", "T", 1)};
        RemoteAlbum h = k; h.id = "a:2"; h.url = "https://h.bandcamp.com/album/y"; h.seller = "H";
        auto m = mergeDuplicates({k, h});
        CHECK(m.size() == 1 && m[0].id == "a:1" && m[0].url == h.url && m[0].seller == "H", "kept copy borrows missing links");
        k.url = "https://k.bandcamp.com/album/z"; k.seller = "K";
        m = mergeDuplicates({k, h});
        CHECK(m[0].url == k.url && m[0].seller == "K", "kept copy keeps its own");
        h.corrections = 0; k.corrections = 3;
        m = mergeDuplicates({k, h});
        CHECK(m[0].id == "a:2" && m[0].url == h.url, "winner from the other copy");
    }
    TEST_MAIN_END();
}
