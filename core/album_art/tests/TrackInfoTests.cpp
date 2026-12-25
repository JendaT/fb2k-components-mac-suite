#include "album_art/TrackInfo.h"
#include "common/tests/Check.h"

#include <map>

using namespace jl::album_art;
using jl::path::Style;

namespace {

using Text = std::optional<std::string>;
using Tags = std::map<std::string, std::string>;

TrackInfo read(const Tags& tags, const char* location = nullptr, Style style = Style::Posix) {
    return readTrackInfo([&](const char* field) { const auto it = tags.find(field); return it == tags.end() ? nullptr : it->second.c_str(); },
                         location, style);
}

TEST(macLocations) {
    const struct { const char *location, *file, *folder; } cases[] = {
        {"file:///Users/me/Music/My Album/01 - A Song.mp3", "/Users/me/Music/My Album/01 - A Song.mp3", "/Users/me/Music/My Album"},
        {"file:///Music/100% Hits/track.flac", "/Music/100% Hits/track.flac", "/Music/100% Hits"},
        {"FILE:///Music/x.WaV", "/Music/x.WaV", "/Music"},
        {"/Music/x.mp3", "/Music/x.mp3", "/Music"},
        {"/x.mp3", "/x.mp3", "/"},
        {"file:///Music/a#b?c.wav", "/Music/a#b?c.wav", "/Music"},
        {"file:///Music/../a/x.wav", "/Music/../a/x.wav", "/Music/../a"},
        {"file:///Music/\xC3\xA9/x.mp3", "/Music/\xC3\xA9/x.mp3", "/Music/\xC3\xA9"},
    };
    for (const auto& c : cases) {
        const TrackInfo info = completed({}, c.location, Style::Posix);
        CHECK_EQ(info.file.value_or("none"), c.file);
        CHECK_EQ(info.folder.value_or("none"), c.folder);
    }
    // mac-volume:// is how foobar2000 stores files on external and network volumes. Only the host knows where they are
    for (const char* location : {"", "file://", "relative/path.mp3", "file://relative.mp3", "http://example.com/stream", "mms://example.com/radio",
                                 "mac-volume://ABC/x.mp3", "file-relative://x.mp3", "file:/Music/x.mp3", "://x", "/Music/a://b.mp3",
                                 "unpack://zip|5|file:///a.zip|x.mp3", " file:///Music/x.mp3", "file://C:\\Music\\x.mp3", "C:\\Music\\x.mp3"}) {
        const TrackInfo info = completed({}, location, Style::Posix);
        CHECK(!info.file);
        CHECK(!info.folder);
    }
}

// What the host makes of a location that doesn't tell the file
TEST(nativePaths) {
    const TrackInfo info = completed({}, "mac-volume://ABC/Album/x.mp3", Style::Posix, "/Volumes/music/Album/x.mp3");
    CHECK(info.file == Text("/Volumes/music/Album/x.mp3"));
    CHECK(info.folder == Text("/Volumes/music/Album"));
    CHECK_EQ(info.location, "mac-volume://ABC/Album/x.mp3");

    // Its bytes stay, composed or not, and count more than the location's
    const std::string folder = "/Volumes/music/Cafe\xCC\x81 100% #1";
    const TrackInfo decomposed = completed({}, "file:///Volumes/music/Caf\xC3\xA9 100% #1/x.mp3", Style::Posix, folder + "/x.mp3");
    CHECK(decomposed.file == folder + "/x.mp3");
    CHECK(decomposed.folder == folder);
    const TrackInfo tagged = readTrackInfo([](const char*) { return nullptr; }, "mac-volume://ABC/x.mp3", Style::Posix, folder + "/x.mp3");
    CHECK(tagged.folder == folder);
    CHECK_EQ(tagged.location, "mac-volume://ABC/x.mp3");

    // Without a file it gives the location back
    for (const char* location : {"unpack://zip|5|file:///a.zip|x.mp3", "http://example.com/stream", "mac-volume://ABC/x.mp3"}) {
        CHECK(!completed({}, location, Style::Posix, location).file);
        CHECK(!completed({}, location, Style::Posix, location).folder);
    }
    CHECK(!completed({}, "mac-volume://ABC/x.mp3", Style::Posix, "/Volumes/caf\xE9/x.mp3").file);
    CHECK(completed({}, "file:///Music/x.mp3", Style::Posix, "x.mp3").file == Text("/Music/x.mp3"));
    CHECK(completed({}, "file://C:\\Music\\x.mp3", Style::Windows, "D:\\x.mp3").folder == Text("D:\\"));
}

TEST(windowsLocations) {
    const struct { const char *location, *file, *folder; } cases[] = {
        {"file://C:\\Music\\My Album\\x.mp3", "C:\\Music\\My Album\\x.mp3", "C:\\Music\\My Album"},
        {"file://\\\\server\\share\\a\\x.mp3", "\\\\server\\share\\a\\x.mp3", "\\\\server\\share\\a"},
        {"C:\\x.mp3", "C:\\x.mp3", "C:\\"},
    };
    for (const auto& c : cases) {
        const TrackInfo info = completed({}, c.location, Style::Windows);
        CHECK_EQ(info.file.value_or("none"), c.file);
        CHECK_EQ(info.folder.value_or("none"), c.folder);
    }
    for (const char* location : {"file://C:x.mp3", "file://x.mp3", "file:///Music/x.mp3", "http://example.com/stream"})
        CHECK(!localFile(location, Style::Windows));
}

TEST(searchable) {
    CHECK(read({{"ARTIST", "Artist"}, {"ALBUM", "Album"}}).searchable());
    CHECK(!read({{"ALBUM", "Album"}}).searchable());
    CHECK(!read({{"ARTIST", "Artist"}}).searchable());
    CHECK(read({{"ALBUM ARTIST", "Artist"}, {"ALBUM", "Album"}}).searchable());
    CHECK(!read({{"ALBUM ARTIST", "Artist"}}).searchable());
    CHECK(!read({}).searchable());
}

TEST(albumArtist) {
    CHECK_EQ(read({{"ARTIST", "Artist"}}).albumArtist, "Artist");
    CHECK_EQ(read({{"ARTIST", "Artist"}, {"ALBUM ARTIST", "Various"}}).albumArtist, "Various");
    CHECK_EQ(read({{"ARTIST", "Artist"}, {"ALBUMARTIST", "Various"}}).albumArtist, "Various");
    CHECK_EQ(read({{"ALBUM ARTIST", "One"}, {"ALBUMARTIST", "Two"}}).albumArtist, "One");
    CHECK_EQ(read({{"ALBUM ARTIST", ""}, {"ALBUMARTIST", "Two"}}).albumArtist, "Two");
    // Unreadable text ends the search among the names
    CHECK_EQ(read({{"ARTIST", "Artist"}, {"ALBUM ARTIST", "\xFF"}, {"ALBUMARTIST", "Two"}}).albumArtist, "Artist");
}

TEST(fields) {
    const TrackInfo info = read({{"ARTIST", "A"}, {"ALBUM", "B"}, {"TITLE", "C"}, {"DISCOGSID", "7"}}, "file:///Music/x.mp3");
    CHECK_EQ(info.artist, "A");
    CHECK_EQ(info.album, "B");
    CHECK_EQ(info.title, "C");
    CHECK(info.discogsReleaseId == Text("7"));
    CHECK(info.file == Text("/Music/x.mp3"));
    CHECK_EQ(info.location, "file:///Music/x.mp3");
    CHECK(!info.releaseId && !info.releaseGroupId);
    CHECK(!info.hasMusicBrainzIds());

    // The names of the ids, in the order they are looked for
    const std::vector<std::string> release = {"MUSICBRAINZ_RELEASEID", "MUSICBRAINZ RELEASE ID", "MUSICBRAINZ_ALBUMID", "MUSICBRAINZ ALBUM ID"};
    const std::vector<std::string> group = {"MUSICBRAINZ_RELEASEGROUPID", "MUSICBRAINZ RELEASE GROUP ID", "MUSICBRAINZ_ALBUMGROUPID"};
    const std::vector<std::string> discogs = {"DISCOGS_RELEASE_ID", "DISCOGS RELEASE ID", "DISCOGSID"};
    const auto inOrder = [](const std::vector<std::string>& names, Text TrackInfo::* field) {
        Tags tags;
        for (auto name = names.rbegin(); name != names.rend(); ++name) {
            tags[*name] = "id of " + *name;
            CHECK(read(tags).*field == Text("id of " + *name));
        }
    };
    inOrder(release, &TrackInfo::releaseId);
    inOrder(group, &TrackInfo::releaseGroupId);
    inOrder(discogs, &TrackInfo::discogsReleaseId);
    CHECK(read({{"MUSICBRAINZ_ALBUMID", "x"}}).hasMusicBrainzIds());
    CHECK(read({{"MUSICBRAINZ_ALBUMGROUPID", "x"}}).hasMusicBrainzIds());
    CHECK(!read({{"DISCOGSID", "x"}}).hasMusicBrainzIds());
}

TEST(unreadableText) {
    const TrackInfo info = read({{"ARTIST", "caf\xE9"}, {"ALBUM", "\xEF\xBB\xBF" "Album"}, {"TITLE", "\xA9 2001"}, {"MUSICBRAINZ_ALBUMID", "\xFF"}},
                                "file:///Music/caf\xE9.mp3");
    CHECK_EQ(info.artist, "");
    CHECK_EQ(info.album, "Album");
    CHECK_EQ(info.title, "\xEF\xBF\xBD 2001");
    CHECK(!info.releaseId);
    CHECK(!info.file);
    CHECK_EQ(info.location, "file:///Music/caf\xE9.mp3");          // the host knows it by these bytes
}

}  // namespace
