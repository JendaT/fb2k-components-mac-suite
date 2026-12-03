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
    TEST_MAIN_END();
}
