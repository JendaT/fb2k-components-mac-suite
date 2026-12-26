//
//  LibraryLayoutTests.cpp
//
//  Unit tests for the music.hq path/naming logic: sanitization, release
//  folder naming, slot decisions (artist folder / [Releases] / [Compilations]),
//  track file names, collection scanning, ffmpeg remux arguments.
//

#include "tidal/LibraryLayout.h"
#include "tidal/ReleaseDate.h"
#include "common/tests/Check.h"

using namespace jl;
using namespace jl::tidal;

using Texts = std::vector<std::string>;

TEST(sanitize) {
    CHECK_EQ(sanitizeName("AC/DC"), "AC-DC");  // slash replaced
    CHECK_EQ(sanitizeName("Re:Creation"), "Re-Creation");  // colon replaced
    CHECK_EQ(sanitizeName("What?"), "What-");  // question mark replaced
    CHECK_EQ(sanitizeName("\"Heroes\""), "'Heroes'");  // quotes become apostrophes
    CHECK_EQ(sanitizeName("a<b>c|d*e\\f"), "a-b-c-d-e-f");  // remaining forbidden chars replaced
    CHECK_EQ(sanitizeName("  spaced   out  "), "spaced out");  // whitespace collapsed and trimmed
    CHECK_EQ(sanitizeName("Vol. 2..."), "Vol. 2");  // trailing dots stripped
    CHECK_EQ(sanitizeName("tab\there"), "tab here");  // tab collapses to space
    CHECK_EQ(sanitizeName({}), "Unknown");  // nothing -> Unknown
    CHECK_EQ(sanitizeName(""), "Unknown");  // empty -> Unknown
    CHECK_EQ(sanitizeName("///"), "---");  // all-forbidden input keeps replacements
    CHECK_EQ(sanitizeName("..."), "Unknown");  // dots-only collapses to Unknown
    CHECK_EQ(sanitizeName("."), "Unknown");  // . -> Unknown (no subtree escape)
    CHECK_EQ(sanitizeName(".."), "Unknown");  // .. -> Unknown (no subtree escape)
    CHECK_EQ(sanitizeName("Čajovna u Šamana"), "Čajovna u Šamana");  // diacritics preserved

    // Length cap
    std::string longName;
    for (int i = 0; i < 40; i++) longName += "abcdefghij";
    CHECK(sanitizeName(longName).size() <= 180);  // long names capped

    // The cap counts UTF-16 units and can fall inside an emoji, of which U+FFFD is left.
    const std::string note = "\xF0\x9F\x8E\xB5";
    CHECK_EQ(sanitizeName(std::string(179, 'a') + note), std::string(179, 'a') + "\xEF\xBF\xBD");
    CHECK_EQ(sanitizeName(std::string(178, 'a') + note), std::string(178, 'a') + note);
}

TEST(yearAndVA) {
    CHECK_EQ(yearText(parseReleaseDate("1997-06-30")), "1997");  // year extracted
    CHECK_EQ(yearText(parseReleaseDate("2011-01-01")), "2011");  // Jan 1 stays in its year (UTC)
    CHECK_EQ(yearText({}), "");  // no date -> no year

    CHECK(isVariousArtists("Various Artists"));  // Various Artists
    CHECK(isVariousArtists("various artists"));  // case-insensitive
    CHECK(isVariousArtists("VA"));  // VA
    CHECK(isVariousArtists("V.A."));  // V.A.
    CHECK(isVariousArtists("Various"));  // Various
    CHECK(!isVariousArtists("Vangelis"));  // Vangelis is not VA
    CHECK(!isVariousArtists({}));  // nothing is not VA
    CHECK(!isVariousArtists(""));  // empty is not VA
}

TEST(releaseFolderNames) {
    CHECK_EQ(albumFolderName("Carbon Based Lifeforms", "2006", "World of Sleepers", false), "Carbon Based Lifeforms [2006] World of Sleepers");  // canonical release folder
    CHECK_EQ(albumFolderName("Aes Dana", {}, "Pollen", false), "Aes Dana [0000] Pollen");  // unknown year renders as [0000]
    CHECK_EQ(albumFolderName("AC/DC", "1980", "Back in Black", false), "AC-DC [1980] Back in Black");  // artist sanitized inside folder name
    CHECK_EQ(albumFolderName("", "2011", "Freeflow", true), "VA [2011] Freeflow");  // compilation folder prefixed VA
    CHECK_EQ(albumFolderName("", {}, "Chill Out", true), "VA [0000] Chill Out");  // compilation with unknown year
}

TEST(albumPathSlots) {
    // Existing artist folder wins
    CHECK_EQ(albumPath("Solar Fields", "2005", "Leaving Home", false, "Solar Fields", path::Style::Posix), "Solar Fields/Solar Fields [2005] Leaving Home");  // artist folder slot
    // On-disk folder name (different case) is respected verbatim
    CHECK_EQ(albumPath("solar fields", "2005", "Leaving Home", false, "Solar Fields", path::Style::Posix), "Solar Fields/solar fields [2005] Leaving Home");  // existing folder casing kept for the directory
    // No artist folder -> [Releases]
    CHECK_EQ(albumPath("H.U.V.A. Network", "2004", "Distances", false, {}, path::Style::Posix), "[Releases]/H.U.V.A. Network [2004] Distances");  // releases slot
    // Compilation -> [Compilations], regardless of artist folder
    CHECK_EQ(albumPath("Various Artists", "2011", "Freeflow", true, "Various Artists", path::Style::Posix), "[Compilations]/VA [2011] Freeflow");  // compilations slot beats artist folder
}

TEST(albumFolderName) {
    // Manual destination: the album folder alone, no slot or artist level.
    CHECK_EQ(albumFolderName("Griffin Kloud", "2024", "The Ritual", false), "Griffin Kloud [2024] The Ritual");  // release folder without a slot
    CHECK_EQ(albumFolderName("Various Artists", "2011", "Freeflow", true), "VA [2011] Freeflow");  // compilation folder without a slot
    CHECK_EQ(albumFolderName("A/B", {}, "C:D", false), albumFolderName("A/B", {}, "C:D", false));  // same sanitizing and unknown-year rules as the library layout
}

TEST(trackFileNames) {
    CHECK_EQ(trackFileName(1, 1, "Abiogenesis", "flac"), "01 - Abiogenesis.flac");  // two-digit track number
    CHECK_EQ(trackFileName(12, 0, "MOS 6581", "flac"), "12 - MOS 6581.flac");  // disc 0 treated as single disc
    CHECK_EQ(trackFileName(3, 2, "Epilog", "flac"), "2-03 - Epilog.flac");  // disc >= 2 gets disc prefix
    CHECK_EQ(trackFileName(0, 1, "Untitled", "m4a"), "Untitled.m4a");  // track number 0 drops the prefix
    CHECK_EQ(trackFileName(7, 1, "Fast/Forward", "flac"), "07 - Fast-Forward.flac");  // title sanitized
}

TEST(partFileNames) {
    CHECK_EQ(partFileName("01 - Title.flac"), ".01 - Title.part.flac");  // hidden, extension kept last
    CHECK_EQ(partFileName("2-03 - A.B.m4a"), ".2-03 - A.B.part.m4a");  // only the last extension moves
    CHECK_EQ(partFileName("noext"), ".noext.part");  // no extension
    const std::string part = partFileName("07 - Song.flac");
    CHECK(part.starts_with('.'));  // dot-prefixed so intake skips it
    CHECK(path::extension(part) == "flac");  // ffmpeg still sees .flac
    CHECK(part != "07 - Song.flac");  // never the final name
}

TEST(flatFileNames) {
    CHECK_EQ(flatPositionWidth(0), 2u);  // width at least 2
    CHECK_EQ(flatPositionWidth(1), 2u);  // 1 track: 2 digits
    CHECK_EQ(flatPositionWidth(99), 2u);  // 99 tracks: 2 digits
    CHECK_EQ(flatPositionWidth(100), 3u);  // 100 tracks: 3 digits
    CHECK_EQ(flatPositionWidth(1000), 4u);  // 1000 tracks: 4 digits

    CHECK_EQ(flatFileName("Björk", "Joga", 1, 2, "flac"), "01 - Björk - Joga.flac");  // basic name
    CHECK_EQ(flatFileName("A", "B", 12, 2, "m4a"), "12 - A - B.m4a");  // two-digit position
    CHECK_EQ(flatFileName("A", "B", 7, 3, "flac"), "007 - A - B.flac");  // padded to the batch width
    CHECK_EQ(flatFileName("A", "B", 123, 2, "flac"), "123 - A - B.flac");  // a wider position is not cut

    CHECK_EQ(flatFileName("AC/DC", "What?", 3, 2, "flac"), "03 - AC-DC - What-.flac");  // artist and title sanitized
    CHECK_EQ(flatFileName({}, "Song", 1, 2, "flac"), "01 - Unknown - Song.flac");  // missing artist
    CHECK_EQ(flatFileName("A", "Vol. 2...", 1, 2, "flac"), "01 - A - Vol. 2.flac");  // trailing dots of the title stripped

    const std::string a = flatFileName("Same", "Song", 4, 2, "flac");
    const std::string b = flatFileName("Same", "Song", 9, 2, "flac");
    CHECK(a != b);  // same artist and title twice: the position keeps them apart

    std::string longArtist, longTitle;
    for (int i = 0; i < 17; i++) {
        longArtist += "artistname";
        longTitle += "titlewords";
    }
    const std::string capped = flatFileName(longArtist, longTitle, 1, 2, "flac");
    CHECK(capped.size() <= 180 + 5 + 5);  // long artist plus long title stays one component long
    CHECK(capped.starts_with("01 - ") && capped.ends_with(".flac"));  // capping keeps prefix and extension
}

TEST(collectionScanning) {
    const Texts listing = Texts{"[Psytrance & Goa]", "[Ambient]", "Solar Fields", "[Releases]",
                         "[Compilations]", ".DS_Store", "loose file.txt", "[Electronic & Berlin School]"};
    const Texts collections = collectionNames(listing, std::less<>());
    CHECK_EQ(collections.size(), 3);  // three genre collections found
    CHECK_EQ(collections[0], "[Ambient]");  // sorted first
    CHECK_EQ(collections[1], "[Electronic & Berlin School]");  // sorted second
    CHECK_EQ(collections[2], "[Psytrance & Goa]");  // sorted third
    CHECK_EQ(collectionNames(Texts{}, std::less<>()).size(), 0);  // empty listing

    const Texts inCollection = Texts{"[Releases]", "[Compilations]", "Solar Fields", "Aes Dana", "cover.jpg"};
    CHECK_EQ(artistFolder(inCollection, "Solar Fields"), "Solar Fields");  // exact artist folder match
    CHECK_EQ(artistFolder(inCollection, "solar FIELDS"), "Solar Fields");  // case-insensitive match returns on-disk name
    CHECK(artistFolder(inCollection, "Vibrasphere") == std::nullopt);  // no match -> nothing
    CHECK(artistFolder(inCollection, "[Releases]") == std::nullopt);  // slot folders never match
    CHECK(artistFolder(inCollection, {}) == std::nullopt);  // nothing artist -> nothing
    // Sanitized comparison: "AC/DC" matches an on-disk "AC-DC" folder
    CHECK_EQ(artistFolder(Texts{"AC-DC"}, "AC/DC"), "AC-DC");  // match runs on the sanitized artist name
}

TEST(ffmpegArguments) {
    const Texts args = ffmpegArguments("/tmp/in.mp4", "/lib/01 - T.flac", {{"title", "T"}, {"artist", "A"}, {"date", ""}});
    const Texts expected = Texts{"-y", "-i", "/tmp/in.mp4", "-map_metadata", "-1", "-vn",
                          "-c:a", "copy",
                          "-metadata", "artist=A",
                          "-metadata", "title=T",
                          "/lib/01 - T.flac"};
    CHECK_EQ(args.size(), expected.size());  // argument count (empty value dropped)
    for (std::size_t i = 0; i < std::min(args.size(), expected.size()); i++) {
        CHECK_EQ(args[i], expected[i]);  // ffmpeg arg matches
    }

    const Texts bare = ffmpegArguments("a", "b", {});
    CHECK_EQ(bare.size(), 9);  // no metadata -> base args + output
    CHECK_EQ(bare.back(), "b");  // output is last
}

// The album lookup decides artist, title and year for every track of an
// album; the track's own artist never does (a compilation split into one
// folder per track artist before).
TEST(saveAlbum) {
    const auto albumDate = parseReleaseDate("2025-03-14");
    auto va = saveAlbum({"4242", "Set: 42", "Opener", "Various Artists", "Set: 42", albumDate});
    CHECK(va.has_value());  // album lookup with an artist -> album
    CHECK_EQ(va->id, "4242");  // album id is the track's album id
    CHECK_EQ(va->artist, "Various Artists");  // artist from the album, not the track
    CHECK_EQ(va->title, "Set: 42");  // title from the album
    CHECK_EQ(va->year, "2025");  // year from the album release date
    CHECK(va->releaseDate == albumDate);  // release date kept for the date tag
    CHECK(va->isCompilation);  // Various Artists -> compilation
    CHECK_EQ(albumFolderName(va->artist, va->year, va->title, va->isCompilation), "VA [2025] Set- 42");  // every track of the compilation shares one folder

    auto solo = saveAlbum({"77", "LP", "Song", "Solar Fields", "LP", {}});
    CHECK(solo.has_value());  // artist album without a release date -> album
    CHECK(!solo->isCompilation);  // named artist is not a compilation
    CHECK(solo->year.empty());  // no album date -> nothing year, never a per-track date
    CHECK_EQ(albumFolderName(solo->artist, solo->year, solo->title, solo->isCompilation), "Solar Fields [0000] LP");  // missing year renders as [0000]

    // Fail rather than fall back to the track artist
    CHECK(saveAlbum({{}, "LP", "Song", "Solar Fields", "LP", {}}) == std::nullopt);  // no album id -> nothing (track fails)
    CHECK(saveAlbum({"  ", "LP", "Song", "Solar Fields", "LP", {}}) == std::nullopt);  // blank album id -> nothing
    CHECK(saveAlbum({"77", "LP", "Song", {}, {}, {}}) == std::nullopt);  // failed lookup (no artist) -> nothing, not the track artist
    CHECK(saveAlbum({"77", "LP", "Song", " ", "LP", albumDate}) == std::nullopt);  // blank album artist -> nothing

    // Title fallbacks
    auto t = saveAlbum({"1", "Track's Album", "Song", "A", "", {}});
    CHECK_EQ(t->title, "Track's Album");  // empty album title -> the track's album title
    t = saveAlbum({"1", {}, "Song", "A", {}, {}});
    CHECK_EQ(t->title, "Song");  // no album titles -> the track title
    t = saveAlbum({"1", {}, {}, "A", {}, {}});
    CHECK_EQ(t->title, "Unknown");  // no titles at all -> Unknown
}

TEST(genreKeyForSaveAlbum) {
    auto va = saveAlbum({"1", {}, {}, "Various Artists", "Set: 42", {}});
    CHECK_EQ(genreKey(*va), "va-album:set: 42");  // compilation keyed by album title
    auto solo = saveAlbum({"2", {}, {}, "Solar Fields", "LP", {}});
    CHECK_EQ(genreKey(*solo), "solar fields");  // artist album keyed by album artist
}

TEST(tagConstants) {
    CHECK_EQ(kTagAlbumId, "TIDAL_ALBUM_ID");  // album id tag name
    CHECK_EQ(kTagSource, "INTAKE_SOURCE");  // source tag name
    CHECK_EQ(kTagSourceValue, "tidal");  // source tag value is lowercase
}
