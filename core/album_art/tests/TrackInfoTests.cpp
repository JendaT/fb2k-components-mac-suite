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
    // mac-volume:// is how foobar2000 stores files on external and network volumes
    for (const char* location : {"", "file://", "relative/path.mp3", "file://relative.mp3", "http://example.com/stream", "mms://example.com/radio",
                                 "mac-volume://ABC/x.mp3", "file-relative://x.mp3", "file:/Music/x.mp3", "://x", "/Music/a://b.mp3",
                                 "unpack://zip|5|file:///a.zip|x.mp3", " file:///Music/x.mp3", "file://C:\\Music\\x.mp3", "C:\\Music\\x.mp3"}) {
        const TrackInfo info = completed({}, location, Style::Posix);
        CHECK(!info.file);
        CHECK(!info.folder);
    }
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
    CHECK(!read({{"ALBUM ARTIST", "Artist"}, {"ALBUM", "Album"}}).searchable());   // an album artist alone won't do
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
