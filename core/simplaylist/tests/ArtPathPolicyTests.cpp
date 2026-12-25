//
//  ArtPathPolicyTests.cpp
//  foo_simplaylist_mac
//
//  The path rules of album art lookup, as tables. They stood inline in an operation block that no
//  test could link, and art resolution kept regressing there.
//

#include "TestHarness.h"
#include "simplaylist/ArtPathPolicy.h"

#include <set>

using namespace jl::simplaylist;

using namespace jl::simplaylist::art;
using jl::path::Style;

namespace {

struct PathRow {
    const char *path;
    const char *expected;
    const char *what;
};

const PathRow kNormalizeRows[] = {
    {"file:///Users/a/Music/x.mp3", "/Users/a/Music/x.mp3", "file:// comes off"},
    {"/Volumes/Disk/a/x.flac", "/Volumes/Disk/a/x.flac", "a bare path stays"},
    {"/a%20b/x.mp3", "/a%20b/x.mp3", "a bare path isn't a URL, so nothing in it is an escape"},
    {"file://~/Music/x.mp3", "~/Music/x.mp3", "the host's compact home stays for the caller to expand"},
    {"file:///a/b://c/x.mp3", "/a/b://c/x.mp3", "only the front of a file:// path is the scheme"},
    {"", "", "nothing"},

    {"mac-volume://4FA6D2C1/music/x.flac", "", "mac-volume has no POSIX path here"},
    {"mac-volume://4FA6D2C1/music%20x/x.flac", "", "mac-volume, with an escape"},
    {"http://host/x.mp3", "", "http"},
    {"unpack://zip|5|file:///a/b.zip|x.flac", "", "inside an archive"},
    {"tidal://track/1", "", "another component's scheme"},
    {"/a/b://c/x.mp3", "", "any :// in a bare path is a scheme, as the SDK has it"},

    // Encoded, decoded once.
    {"file:///a%20b/x.mp3", "/a b/x.mp3", "an escape"},
    {"file:///a/caf%C3%A9/x.mp3", "/a/caf\xC3\xA9/x.mp3", "a two-byte character"},
    {"file:///a/%F0%9F%8E%B5/x.mp3", "/a/\xF0\x9F\x8E\xB5/x.mp3", "a four-byte character"},
    {"file:///a/100%25/x.mp3", "/a/100%/x.mp3", "an encoded percent"},
    {"file:///a/100%2525/x.mp3", "/a/100%25/x.mp3", "only once"},
    {"file:///a%2fb/x.mp3", "/a/b/x.mp3", "lower-case hex"},

    // The defect: a literal % made the decode return nil, and the cover files were never looked at.
    {"file:///a/100% Hits/x.mp3", "/a/100% Hits/x.mp3", "a % and a space"},
    {"file:///a/50%/x.mp3", "/a/50%/x.mp3", "a % and a slash"},
    {"file:///a/x50%", "/a/x50%", "a % at the end"},
    {"file:///a/x5%e", "/a/x5%e", "half an escape at the end"},
    {"file:///a/%zz/x.mp3", "/a/%zz/x.mp3", "not hex"},
    {"file:///a%20b/100% Hits/x.mp3", "/a%20b/100% Hits/x.mp3", "one literal % means none of it was encoded"},
    {"file:///a/100%Best/x.mp3", "/a/100%Best/x.mp3", "hex, but it decodes to a lone continuation byte"},
    {"file:///a/%FF/x.mp3", "/a/%FF/x.mp3", "a byte UTF-8 never uses"},
    {"file:///a/%C3/x.mp3", "/a/%C3/x.mp3", "a character cut short"},
    {"file:///a/%C0%AF/x.mp3", "/a/%C0%AF/x.mp3", "an overlong form"},
    {"file:///a/%ED%A0%80/x.mp3", "/a/%ED%A0%80/x.mp3", "a surrogate"},
    {"file:///a/%F4%90%80%80/x.mp3", "/a/%F4%90%80%80/x.mp3", "past U+10FFFF"},
    {"file:///a/%00/x.mp3", "/a/%00/x.mp3", "a NUL would cut the path short"},

    // Bytes stay as they are: names on SMB are NFD, and nothing here may normalize them.
    {"file:///a/cafe\xCC\x81/x.mp3", "/a/cafe\xCC\x81/x.mp3", "NFD"},
    {"file:///a/caf\xC3\xA9/x.mp3", "/a/caf\xC3\xA9/x.mp3", "NFC"},
    {"file:///a/\xFF/x.mp3", "/a/\xFF/x.mp3", "bad bytes with no % aren't this function's to judge"},
};

struct DirectoryRow {
    const char *path;
    std::set<std::string> there;  // The directories on the disk.
    const char *expected;
    std::vector<std::string> asked;  // What it looks at, in that order.
    const char *what;
};

const std::vector<DirectoryRow> kDirectoryRows = {
    // The defect: a real directory named a%20b sent the search to a b, and a cover from the wrong folder got stored.
    {"file:///m/a%20b/x.mp3", {"/m/a%20b", "/m/a b"}, "/m/a%20b", {"/m/a%20b"}, "both there: the literal one, as the SDK reads the path"},
    {"file:///m/a%20b/x.mp3", {"/m/a%20b"}, "/m/a%20b", {"/m/a%20b"}, "only the literal one"},
    {"file:///m/a%20b/x.mp3", {"/m/a b"}, "/m/a b", {"/m/a%20b", "/m/a b"}, "only the decoded one: a path that really is encoded"},
    {"file:///m/a%20b/x.mp3", {}, "", {"/m/a%20b", "/m/a b"}, "neither"},
    {"file:///m/a%2fb/x.mp3", {"/m/a/b"}, "/m/a/b", {"/m/a%2fb", "/m/a/b"}, "an encoded slash, decoded as ever"},
    {"file:///m/album/a%20b.mp3", {"/m/album"}, "/m/album", {"/m/album"}, "an escape in the file's name only"},
    {"file:///m/album/a%20b.mp3", {}, "", {"/m/album"}, "which decodes to the same directory, so that's one look"},
    {"file:///m/album/x.mp3", {"/m/album"}, "/m/album", {"/m/album"}, "no escape"},
    {"file:///m/album/x.mp3", {}, "", {"/m/album"}, "no escape, and it isn't there"},

    // A literal %, which never decodes: only one look.
    {"file:///m/100% Hits/x.mp3", {"/m/100% Hits"}, "/m/100% Hits", {"/m/100% Hits"}, "a literal %"},
    {"file:///m/100% Hits/x.mp3", {}, "", {"/m/100% Hits"}, "a literal %, and it isn't there"},
    {"file:///m/a%20b/100% Hits/x.mp3", {"/m/a b/100% Hits"}, "", {"/m/a%20b/100% Hits"}, "one literal % means none of it was encoded"},

    // A bare path isn't a URL.
    {"/m/a%20b/x.mp3", {"/m/a%20b", "/m/a b"}, "/m/a%20b", {"/m/a%20b"}, "bare, both there"},
    {"/m/a%20b/x.mp3", {"/m/a b"}, "", {"/m/a%20b"}, "bare, and only what it would decode to"},

    {"mac-volume://U/m/a%20b/x.flac", {"/m/a%20b", "m/a b"}, "", {}, "mac-volume has no POSIX path here"},
    {"http://host/x.mp3", {"/"}, "", {}, "nor has http"},

    {"file:///x.mp3", {"/"}, "/", {"/"}, "at the root"},
    {"/x.mp3", {"/"}, "/", {"/"}, "bare, at the root"},
    {"x.mp3", {""}, "", {}, "no directory to look at"},
    {"file://x.mp3", {""}, "", {}, "the same with the scheme"},
    {"", {""}, "", {}, "nothing"},
    {"file://~/Music/x.mp3", {"~/Music"}, "~/Music", {"~/Music"}, "the host's compact home stays for the caller to expand"},
};

struct InsideRow {
    const char *art;
    const char *track;
    bool expected;
    const char *what;
};

const InsideRow kInsideRows[] = {
    {"/m/Album/cover.jpg", "file:///m/Album/x.mp3", true, "bare art, file:// track"},
    {"file:///m/Album/cover.jpg", "file:///m/Album/x.mp3", true, "both file://"},
    {"file:///m/Album/cover.jpg", "/m/Album/x.mp3", true, "file:// art, bare track"},
    {"/m/Album/cover.jpg", "/m/Album/x.mp3", true, "both bare"},
    {"mac-volume://U/m/Album/cover.jpg", "mac-volume://U/m/Album/x.flac", true, "both mac-volume"},

    // Pinned: the prefix test also accepts subdirectories, and art may rely on that.
    {"/m/Album/scans/cover.jpg", "file:///m/Album/x.mp3", true, "a subdirectory"},
    {"/m/Album/CD1/scans/cover.jpg", "file:///m/Album/x.mp3", true, "two levels down"},
    {"mac-volume://U/m/Album/scans/cover.jpg", "mac-volume://U/m/Album/x.flac", true, "a subdirectory, mac-volume"},
    // Pinned too: nobody ever resolved "..".
    {"/m/Album/../Other/cover.jpg", "file:///m/Album/x.mp3", true, "the guard doesn't resolve .."},

    {"/m/Other/cover.jpg", "file:///m/Album/x.mp3", false, "a library-wide stub"},
    {"/m/cover.jpg", "file:///m/Album/x.mp3", false, "the parent directory"},
    {"/m/Album 2/cover.jpg", "file:///m/Album/x.mp3", false, "a name that only starts the same"},
    {"/m/Album", "file:///m/Album/x.mp3", false, "the directory's own name"},
    {"/m/album/cover.jpg", "file:///m/Album/x.mp3", false, "case counts"},
    {"", "file:///m/Album/x.mp3", false, "no path"},
    {"mac-volume://V/m/Album/cover.jpg", "mac-volume://U/m/Album/x.flac", false, "another volume"},
    {"/m/Album/cover.jpg", "mac-volume://U/m/Album/x.flac", false, "a bare path against mac-volume"},
    {"mac-volume://U/m/Album/cover.jpg", "file:///m/Album/x.mp3", false, "mac-volume against a file"},

    {"/anything/cover.jpg", "x.mp3", true, "a track path with no directory has nothing to compare"},
    {"/anything/cover.jpg", "file://x.mp3", true, "the same with file://"},
    {"/anything/cover.jpg", "/x.mp3", true, "a track at the root"},

    // Consistent %: the decode and the guard read a path the same way.
    {"/m/100% Hits/cover.jpg", "file:///m/100% Hits/x.mp3", true, "a literal % on both sides"},
    {"/m/a%20b/cover.jpg", "file:///m/a%20b/x.mp3", true, "an escape on both sides"},
    {"/m/a b/cover.jpg", "file:///m/a%20b/x.mp3", true, "encoded track, plain art"},
    {"/m/a%20b/cover.jpg", "file:///m/a b/x.mp3", true, "plain track, encoded art"},
    {"/m/a%20b/cover.jpg", "/m/a b/x.mp3", true, "bare track, bare art, one encoded"},
    {"/m/a%20b/100% cover.jpg", "file:///m/a%20b/x.mp3", true, "a literal % only in the art's name"},
    {"/m/a%20c/cover.jpg", "file:///m/a%20b/x.mp3", false, "two different directories, encoded"},
    {"/m/a c/cover.jpg", "file:///m/a%20b/x.mp3", false, "two different directories, one encoded"},
    {"mac-volume://U/m/a%20b/cover.jpg", "mac-volume://U/m/a%20b/x.flac", true, "mac-volume, as it is"},
    {"mac-volume://U/m/a b/cover.jpg", "mac-volume://U/m/a%20b/x.flac", false, "mac-volume doesn't decode"},
};

const std::vector<std::string> kConventionalNames = {
    "cover.jpg",  "cover.png",  "folder.jpg", "folder.png", "front.jpg", "front.png",
    "album.jpg",  "album.png",  "Cover.jpg",  "Cover.png",  "Folder.jpg", "Folder.png",
};

std::vector<std::string> withConventional(std::vector<std::string> names) {
    names.insert(names.end(), kConventionalNames.begin(), kConventionalNames.end());
    return names;
}

struct CandidateRow {
    const char *album;
    const char *artist;
    std::vector<std::string> expected;
    const char *what;
};

const std::vector<CandidateRow> kCandidateRows = {
    {"", "", withConventional({}), "no tags"},
    {"", "Sigur Ros", withConventional({}), "an artist alone names nothing"},
    {"Revolver", "", withConventional({"Revolver.jpg", "Revolver.png", "Revolver.jpeg"}), "an album"},
    {"()", "Sigur Ros",
     withConventional({"().jpg", "().png", "().jpeg", "Sigur Ros - ().jpg", "Sigur Ros - ().png", "Sigur Ros - ().jpeg"}),
     "an album and an artist, in that order"},
    {"AC/DC", "", withConventional({}), "a slash in the album"},
    {"AC/DC", "Someone", withConventional({}), "a slash in the album takes both forms"},
    {"Back", "AC/DC", withConventional({"Back.jpg", "Back.png", "Back.jpeg"}), "a slash in the artist takes one"},
    {"..", "", withConventional({}), "a name that is the parent"},
    {".", "", withConventional({}), "a name that is the directory"},
    {"..", "Someone", withConventional({"Someone - ...jpg", "Someone - ...png", "Someone - ...jpeg"}),
     "and the artist form is a name like any other"},
    {"...And Justice for All", "Metallica",
     withConventional({"...And Justice for All.jpg", "...And Justice for All.png", "...And Justice for All.jpeg",
                       "Metallica - ...And Justice for All.jpg", "Metallica - ...And Justice for All.png",
                       "Metallica - ...And Justice for All.jpeg"}),
     "the defect: a legal name from a tag, dots and all"},
    {"Wait...", "", withConventional({"Wait....jpg", "Wait....png", "Wait....jpeg"}), "dots at the end"},
    {"Wait", "A..B",
     withConventional({"Wait.jpg", "Wait.png", "Wait.jpeg", "A..B - Wait.jpg", "A..B - Wait.png", "A..B - Wait.jpeg"}),
     "dots in the artist"},
    {"Foo.", "", withConventional({"Foo..jpg", "Foo..png", "Foo..jpeg"}), "a dot that the extension's dot makes two"},
    {"../..", "", withConventional({}), "a way out has a slash in it"},
    {"/", "", withConventional({}), "nothing left without the slash"},
    {"/", "Someone", withConventional({"Someone - .jpg", "Someone - .png", "Someone - .jpeg"}),
     "and the artist form's trailing slash comes off"},
    {"Foo/", "", withConventional({"Foo.jpg", "Foo.png", "Foo.jpeg"}), "a trailing slash came off in the old code too"},
    {"Foo/", "Bar",
     withConventional({"Foo.jpg", "Foo.png", "Foo.jpeg", "Bar - Foo.jpg", "Bar - Foo.png", "Bar - Foo.jpeg"}),
     "and off the whole of the artist form"},
    {"Foo", "Bar/", withConventional({"Foo.jpg", "Foo.png", "Foo.jpeg"}), "a slash inside the artist form stays one"},
    {"Cafe\xCC\x81", "", withConventional({"Cafe\xCC\x81.jpg", "Cafe\xCC\x81.png", "Cafe\xCC\x81.jpeg"}), "bytes stay"},
    {"A.B", "", withConventional({"A.B.jpg", "A.B.png", "A.B.jpeg"}), "a dot alone is fine"},
    {R"(AC\DC)", "", withConventional({R"(AC\DC.jpg)", R"(AC\DC.png)", R"(AC\DC.jpeg)"}), "a backslash is a character like any other"},
};

// --- Windows paths ---

const std::vector<DirectoryRow> kWindowsDirectoryRows = {
    {R"(file://C:\Music\Album\01.flac)", {R"(C:\Music\Album)"}, R"(C:\Music\Album)", {R"(C:\Music\Album)"}, "a drive"},
    {R"(C:\Music\Album\01.flac)", {R"(C:\Music\Album)"}, R"(C:\Music\Album)", {R"(C:\Music\Album)"}, "bare"},
    {"file://C:/Music/Album/01.flac", {R"(C:\Music\Album)"}, R"(C:\Music\Album)", {R"(C:\Music\Album)"}, "slashes"},
    {R"(file://C:\01.flac)", {R"(C:\)"}, R"(C:\)", {R"(C:\)"}, "a drive's root keeps its separator"},
    {R"(file://\\nas\music\Album\01.flac)", {R"(\\nas\music\Album)"}, R"(\\nas\music\Album)", {R"(\\nas\music\Album)"}, "a share"},
    {R"(file://\\nas\music\01.flac)", {R"(\\nas\music\)"}, R"(\\nas\music\)", {R"(\\nas\music\)"}, "a share's root"},
    {R"(file://\\?\C:\Music\01.flac)", {R"(\\?\C:\Music)"}, R"(\\?\C:\Music)", {R"(\\?\C:\Music)"}, "a long path"},
    {R"(file://C:\a%20b\01.flac)", {R"(C:\a b)"}, R"(C:\a b)", {R"(C:\a%20b)", R"(C:\a b)"}, "a path that really is encoded"},
    {R"(file://C:\Music\Album\01.flac)", {}, "", {R"(C:\Music\Album)"}, "not there"},
    {"01.flac", {""}, "", {}, "no directory to look at"},
    {R"(unpack://zip|5|file://C:\a.zip|01.flac)", {R"(C:\)"}, "", {}, "inside an archive"},
};

const InsideRow kWindowsInsideRows[] = {
    {R"(C:\Music\Album\cover.jpg)", R"(file://C:\Music\Album\01.flac)", true, "the track's directory"},
    {R"(C:\Music\Album\scans\cover.jpg)", R"(C:\Music\Album\01.flac)", true, "a subdirectory"},
    {"C:/Music/Album/cover.jpg", R"(C:\Music\Album\01.flac)", true, "the other separator"},
    {R"(c:\Music\Album\cover.jpg)", R"(C:\Music\Album\01.flac)", true, "the drive in the other case"},
    {R"(C:\cover.jpg)", R"(C:\01.flac)", true, "a drive's root"},
    {R"(\\nas\music\Album\cover.jpg)", R"(file://\\nas\music\Album\01.flac)", true, "a share"},
    {R"(\\NAS\Music\cover.jpg)", R"(\\nas\music\01.flac)", true, "a share in the other case"},
    {R"(C:\a b\cover.jpg)", R"(file://C:\a%20b\01.flac)", true, "encoded track, plain art"},
    {R"(C:\anything\cover.jpg)", "01.flac", true, "a track path with no directory has nothing to compare"},

    {R"(C:\Other\stub.jpg)", R"(C:\Music\Album\01.flac)", false, "a library-wide stub"},
    {R"(C:\Music\cover.jpg)", R"(C:\Music\Album\01.flac)", false, "the parent directory"},
    {R"(C:\Music\Album 2\cover.jpg)", R"(C:\Music\Album\01.flac)", false, "a name that only starts the same"},
    {R"(C:\Music\Album)", R"(C:\Music\Album\01.flac)", false, "the directory's own name"},
    {R"(D:\Music\Album\cover.jpg)", R"(C:\Music\Album\01.flac)", false, "another drive"},
    {R"(\\nas\other\cover.jpg)", R"(\\nas\music\01.flac)", false, "another share"},
    {R"(C:\Music\album\cover.jpg)", R"(C:\Music\Album\01.flac)", false, "case counts in names"},
    {R"(C:\Music\Album\..\Other\cover.jpg)", R"(C:\Music\Album\01.flac)", false, "a way out through .."},
    {"", R"(C:\Music\Album\01.flac)", false, "no path"},
};

const std::vector<CandidateRow> kWindowsCandidateRows = {
    {"Revolver", "", withConventional({"Revolver.jpg", "Revolver.png", "Revolver.jpeg"}), "an album"},
    {R"(AC\DC)", "", withConventional({}), "a backslash in the album"},
    {"AC/DC", "", withConventional({}), "a slash"},
    {"Back", R"(AC\DC)", withConventional({"Back.jpg", "Back.png", "Back.jpeg"}), "a backslash in the artist takes one form"},
    {R"(..\..)", "", withConventional({}), "a way out"},
    {R"(Foo\)", "", withConventional({"Foo.jpg", "Foo.png", "Foo.jpeg"}), "a trailing separator comes off"},
    {"C:Foo", "", withConventional({}), "a drive, or a stream of another file"},
    {"What?", "", withConventional({}), "a wildcard"},
    {"NUL", "", withConventional({}), "a device, with any extension"},
    {"Nullarbor", "", withConventional({"Nullarbor.jpg", "Nullarbor.png", "Nullarbor.jpeg"}), "which only starts like one"},
    {"Wait...", "", withConventional({"Wait....jpg", "Wait....png", "Wait....jpeg"}), "dots before the extension are fine"},
};

}  // namespace

int main() {
    {
        g_context = "normalizePath";
        for (const PathRow &row : kNormalizeRows) {
            CHECK(normalizePath(row.path) == row.expected, row.what);
        }
    }

    {
        g_context = "trackDirectory";
        for (const DirectoryRow &row : kDirectoryRows) {
            std::vector<std::string> asked;
            const std::string found = trackDirectory(row.path, [&](const std::string &directory) {
                asked.push_back(directory);
                return row.there.count(directory) > 0;
            }, Style::Posix);
            CHECK(found == row.expected, row.what);
            CHECK(asked == row.asked, row.what);
        }
    }

    {
        g_context = "isInsideDirectory";
        for (const InsideRow &row : kInsideRows) {
            CHECK(isInsideDirectory(row.art, row.track, Style::Posix) == row.expected, row.what);
        }
    }

    {
        g_context = "candidateNames";
        for (const CandidateRow &row : kCandidateRows) {
            CHECK(candidateNames(row.album, row.artist, Style::Posix) == row.expected, row.what);
        }
    }

    {
        g_context = "candidateNames, no name leaves the directory";
        const std::string pieces[] = {"", "/", "..", ".", "a", "../..", "a/b", "/a", "a/", "~", " "};
        for (const std::string &album : pieces) {
            for (const std::string &artist : pieces) {
                for (const std::string &name : candidateNames(album, artist, Style::Posix)) {
                    CHECK(name.find('/') == std::string::npos, "no slash");
                    CHECK(name != "." && name != "..", "and not one of the two names that mean a directory");
                }
            }
        }
    }

    {
        g_context = "Windows paths";
        for (const DirectoryRow &row : kWindowsDirectoryRows) {
            std::vector<std::string> asked;
            const std::string found = trackDirectory(row.path, [&](const std::string &directory) {
                asked.push_back(directory);
                return row.there.count(directory) > 0;
            }, Style::Windows);
            CHECK(found == row.expected, row.what);
            CHECK(asked == row.asked, row.what);
        }
        for (const InsideRow &row : kWindowsInsideRows) {
            CHECK(isInsideDirectory(row.art, row.track, Style::Windows) == row.expected, row.what);
        }
        for (const CandidateRow &row : kWindowsCandidateRows) {
            CHECK(candidateNames(row.album, row.artist, Style::Windows) == row.expected, row.what);
        }
    }

    {
        g_context = "the style of this system";
        const bool windows = jl::path::kNative == Style::Windows;
        CHECK((candidateNames(R"(AC\DC)", "") == withConventional({})) == windows, "candidateNames");
        CHECK(isInsideDirectory(R"(C:\Other\stub.jpg)", R"(C:\Music\01.flac)") != windows, "isInsideDirectory");
        const std::string found = trackDirectory(R"(C:\Music\01.flac)", [](const std::string &) { return true; });
        CHECK(found == (windows ? R"(C:\Music)" : ""), "trackDirectory");
    }

    TEST_MAIN_END();
}
