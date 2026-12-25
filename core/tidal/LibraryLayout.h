//
//  LibraryLayout.h
//
//  Paths and names of the personal "save to library" feature, in the music.hq
//  layout:
//
//    [Genre Collection]/Artist/Artist [YYYY] Title/01 - Track Title.flac
//    [Genre Collection]/[Releases]/Artist [YYYY] Title/...
//    [Genre Collection]/[Compilations]/VA [YYYY] Title/...
//
//  All naming decisions live here; the saver does I/O. A missing name is an
//  empty string.
//

#pragma once

#include "common/DateTime.h"
#include "common/Path.h"

JL_COMPONENT_BEGIN(tidal)

/// Slot names inside a genre collection.
inline constexpr std::string_view kReleasesSlot = "[Releases]";
inline constexpr std::string_view kCompilationsSlot = "[Compilations]";

/// Tags every download carries besides the standard ones, for intake. The
/// names live only here: FLAC gets them through ffmpeg, .m4a through
/// foobar2000's tag writer.
inline constexpr std::string_view kTagAlbumId = "TIDAL_ALBUM_ID";
inline constexpr std::string_view kTagSource = "INTAKE_SOURCE";
inline constexpr std::string_view kTagSourceValue = "tidal";

/// The album a downloaded track is filed and tagged under, built from the
/// album lookup by saveAlbum() below.
struct SaveAlbum {
    std::string id;
    /// The album's artist ("Various Artists" for a compilation).
    std::string artist;
    std::string title;
    std::optional<WallTime> releaseDate;
    /// "2025" from releaseDate; empty without one.
    std::string year;
    /// The artist is "Various Artists" or a spelling of it.
    bool isCompilation = false;
};

struct SaveAlbumSources {
    std::string_view trackAlbumId, trackAlbumTitle, trackTitle, lookupArtist, lookupTitle;
    std::optional<WallTime> lookupReleaseDate;
};

/// What a downloaded track is filed and tagged under: its album's artist,
/// title and year, all from the album lookup, so every track of an album
/// lands in one folder. Nothing when the track has no album ID or the lookup
/// gave no artist (failed, or answered without one): the track must then
/// fail. It never falls back to the track artist, which would split a
/// compilation into one folder per track artist.
/// The title falls back to the track's album title, then the track title.
/// The year comes from the album's release date only: without one it is empty
/// ("[0000]") for every track alike, never a per-track date.
std::optional<SaveAlbum> saveAlbum(const SaveAlbumSources &sources);

/// The genre map's key for an album: "va-album:<title>" for a compilation,
/// otherwise the album artist, lowercased.
std::string genreKey(const SaveAlbum &album);

/// File-system-safe path component: replaces / : \ * ? " < > | and control
/// characters, collapses whitespace runs, trims leading/trailing whitespace
/// and trailing dots, caps length. Empty input yields "Unknown".
std::string sanitizeName(std::string_view name);

/// "1997" from a release date (UTC), or empty without a date.
std::string yearText(std::optional<WallTime> date);

/// True for "Various Artists" / "VA" / "V.A." / "Various" (case-insensitive).
bool isVariousArtists(std::string_view albumArtist);

/// The album folder's own name, with no slot or artist level above it:
/// "Artist [YYYY] Title", or "VA [YYYY] Title" for a compilation. An unknown
/// year renders as "[0000]" so the canonical shape (and sort order) is
/// preserved. Label/cat# are omitted: the Tidal API does not expose them.
std::string albumFolderName(std::string_view artist, std::string_view year, std::string_view title, bool isCompilation);

/// Relative album path below a genre-collection folder, per the slot rules:
///   compilation        -> "[Compilations]/VA [YYYY] Title"
///   with artistFolder  -> "<artistFolder>/Artist [YYYY] Title"
///   otherwise          -> "[Releases]/Artist [YYYY] Title"
/// artistFolder is the existing on-disk folder name (may differ in case
/// from the sanitized artist); promotion to a named artist folder is a
/// manual curation act, so this never invents one.
std::string albumPath(std::string_view artist, std::string_view year, std::string_view title, bool isCompilation,
                      std::string_view artistFolder, path::Style style = path::kNative);

/// "01 - Title.flac"; disc numbers >= 2 prefix the disc: "2-01 - Title.flac".
/// track <= 0 drops the numeric prefix entirely.
std::string trackFileName(std::int64_t track, std::int64_t disc, std::string_view title, std::string_view extension);

/// Digits of the position prefix in a flat batch of `count` tracks: at
/// least 2, more for 100 tracks and up.
std::size_t flatPositionWidth(std::size_t count);

/// "NN - Artist - Title.ext" for "Save to folder..." without album folders.
/// NN is the 1-based position in the batch, zero-padded to `width`, which
/// also keeps two tracks with the same artist and title apart. Artist and
/// title are sanitized like every other component, and the whole name is
/// capped like one.
std::string flatFileName(std::string_view artist, std::string_view title, std::size_t position, std::size_t width,
                         std::string_view extension);

/// The hidden name a file is written under until it is complete:
/// "01 - Title.flac" -> ".01 - Title.part.flac". The leading dot keeps
/// Finder, intake (which skips dot-prefixed names) and folder watchers away
/// from a half-written file; the real extension stays last so ffmpeg still
/// picks its muxer from it. A name without an extension gets ".part".
std::string partFileName(std::string_view fileName);

/// Whether the user's language puts one name before another.
using NameOrder = std::function<bool(const std::string &, const std::string &)>;

/// Genre-collection folder names ("[Ambient]", ...) from a root directory
/// listing: bracket-wrapped names excluding the slot folders, sorted.
std::vector<std::string> collectionNames(std::span<const std::string> listing, const NameOrder &comesBefore);

/// Case-insensitive match of the (sanitized) artist against a collection
/// listing. Returns the actual on-disk folder name, or nothing. Slot folders
/// ("[...]") never match.
std::optional<std::string> artistFolder(std::span<const std::string> listing, std::string_view artist);

/// Names and values for ffmpeg's -metadata.
using Metadata = std::vector<std::pair<std::string, std::string>>;

/// ffmpeg's arguments (excluding the executable) for a lossless stream-copy
/// remux with tags: -y -i <in> -map_metadata -1 -vn -c:a copy -metadata k=v ... <out>.
/// Metadata keys are emitted in sorted order; entries with empty values are
/// dropped.
std::vector<std::string> ffmpegArguments(std::string_view input, std::string_view output, Metadata metadata);

JL_COMPONENT_END
