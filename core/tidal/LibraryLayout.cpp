//
//  LibraryLayout.cpp
//

#include "tidal/LibraryLayout.h"

#include "common/Text.h"
#include "tidal/CharacterSets.h"
#include "tidal/ReleaseDate.h"
#include "tidal/TextRules.h"
#include <algorithm>

JL_COMPONENT_BEGIN(tidal)

// Max length of a single path component. Well under the 255-byte limit on
// APFS/ext4/btrfs to leave room for extensions and NAS encodings.
static constexpr std::size_t kMaxNameLength = 180;

static std::string padded(std::int64_t number, std::size_t width) {
    std::string digits = std::to_string(number);
    if (digits.size() < width) digits.insert(0, width - digits.size(), '0');
    return digits;
}

std::optional<SaveAlbum> saveAlbum(const SaveAlbumSources &sources) {
    const std::string_view id = text::trim(sources.trackAlbumId);
    const std::string_view artist = text::trim(sources.lookupArtist);
    if (id.empty() || artist.empty()) return std::nullopt;

    std::string_view title = "Unknown";
    for (const std::string_view candidate : {sources.lookupTitle, sources.trackAlbumTitle, sources.trackTitle}) {
        const std::string_view trimmed = text::trim(candidate);
        if (trimmed.empty()) continue;
        title = trimmed;
        break;
    }
    return SaveAlbum{std::string(id),           std::string(artist),
                     std::string(title),        sources.lookupReleaseDate,
                     yearText(sources.lookupReleaseDate), isVariousArtists(artist)};
}

std::string genreKey(const SaveAlbum &album) {
    return album.isCompilation ? "va-album:" + text::lower(album.title) : text::lower(album.artist);
}

static bool isForbidden(char32_t c) {
    if (c < 0x80 && std::string_view("/:\\*?\"<>|").find(static_cast<char>(c)) != std::string_view::npos) return true;
    // Whitespace-like controls (tab, newline) collapse to spaces instead of
    // being replaced
    return isControl(c) && !text::isWhitespace(c, text::TrimSet::WhitespaceAndNewlines);
}

std::string sanitizeName(std::string_view name) {
    std::string replaced;
    for (std::size_t at = 0; at < name.size();) {
        const std::size_t end = text::nextCharacter(name, at);
        const std::string_view character = name.substr(at, end - at);
        std::size_t next = at;
        const char32_t c = readCharacter(name, next);
        // Only a character of one code point below U+10000
        if (next == end && c < 0x10000 && isForbidden(c)) replaced += c == '"' ? '\'' : '-';
        else replaced += character;
        at = end;
    }

    std::string result = collapseSpaces(replaced);
    // Trailing dots break SMB/Windows interop
    while (result.ends_with('.')) result.pop_back();
    result = text::trim(result, text::TrimSet::Whitespace);
    if (text::utf16Length(result) > kMaxNameLength) {
        result = std::string(text::trim(cutUtf16(result, kMaxNameLength), text::TrimSet::Whitespace));
    }
    // "." and ".." as path components escape the library subtree
    if (result.empty() || result == "." || result == "..") return "Unknown";
    return result;
}

std::string yearText(std::optional<WallTime> date) {
    return date ? padded(calendarYear(*date), 4) : std::string();
}

bool isVariousArtists(std::string_view albumArtist) {
    const std::string lower = text::lower(albumArtist);
    const std::string_view name = text::trim(lower, text::TrimSet::Whitespace);
    return name == "various artists" || name == "various" || name == "va" || name == "v.a.";
}

std::string albumFolderName(std::string_view artist, std::string_view year, std::string_view title, bool isCompilation) {
    std::string name = isCompilation ? "VA" : sanitizeName(artist);
    name += " [";
    name += year.empty() ? "0000" : year;
    return name + "] " + sanitizeName(title);
}

std::string albumPath(std::string_view artist, std::string_view year, std::string_view title, bool isCompilation,
                      std::string_view artistFolder, path::Style style) {
    const std::string_view parent = isCompilation          ? kCompilationsSlot
                                    : artistFolder.empty() ? kReleasesSlot
                                                           : artistFolder;
    return path::join(parent, albumFolderName(artist, year, title, isCompilation), style);
}

std::string trackFileName(std::int64_t track, std::int64_t disc, std::string_view title, std::string_view extension) {
    std::string name;
    if (track > 0) {
        if (disc >= 2) name = std::to_string(disc) + "-";
        name += padded(track, 2) + " - ";
    }
    return name + sanitizeName(title) + "." + std::string(extension);
}

std::size_t flatPositionWidth(std::size_t count) {
    return std::max<std::size_t>(std::to_string(count).size(), 2);
}

std::string flatFileName(std::string_view artist, std::string_view title, std::size_t position, std::size_t width,
                         std::string_view extension) {
    std::string body = sanitizeName(artist) + " - " + sanitizeName(title);
    // Each part is capped on its own; together they could still exceed one
    // component's limit.
    if (text::utf16Length(body) > kMaxNameLength) body = sanitizeName(body);
    return padded(static_cast<std::int64_t>(position), width) + " - " + body + "." + std::string(extension);
}

std::string partFileName(std::string_view fileName) {
    const std::string extension(path::extension(fileName, path::Style::Posix));
    if (extension.empty()) return "." + std::string(fileName) + ".part";
    while (fileName.ends_with('/')) fileName.remove_suffix(1);
    fileName.remove_suffix(extension.size() + 1);
    return "." + std::string(fileName) + ".part." + extension;
}

std::vector<std::string> collectionNames(std::span<const std::string> listing, const NameOrder &comesBefore) {
    std::vector<std::string> names;
    for (const std::string &name : listing) {
        if (text::utf16Length(name) < 3 || !beginsWith(name, "[") || !name.ends_with(']')) continue;
        if (name != kReleasesSlot && name != kCompilationsSlot) names.push_back(name);
    }
    std::stable_sort(names.begin(), names.end(), comesBefore);
    return names;
}

std::optional<std::string> artistFolder(std::span<const std::string> listing, std::string_view artist) {
    if (artist.empty()) return std::nullopt;
    const std::string wanted = text::lower(sanitizeName(artist));
    for (const std::string &name : listing) {
        if (beginsWith(name, "[")) continue;  // slot folders never match
        if (text::lower(name) == wanted) return name;
    }
    return std::nullopt;
}

// Replace newlines/control characters in a metadata value with spaces —
// they would otherwise confuse ffmpeg's -metadata key=value parsing.
static std::string withoutControls(std::string_view value) {
    std::string out;
    bool partEnded = false;
    for (std::size_t at = 0; at < value.size();) {
        const std::size_t start = at;
        if (isControl(readCharacter(value, at))) {
            partEnded = !out.empty();
            continue;
        }
        if (partEnded) out += ' ';
        partEnded = false;
        out += value.substr(start, at - start);
    }
    return out;
}

std::vector<std::string> ffmpegArguments(std::string_view input, std::string_view output, Metadata metadata) {
    std::vector<std::string> arguments = {
        "-y", "-i", std::string(input), "-map_metadata", "-1", "-vn", "-c:a", "copy"};
    // An accented letter comes right after its base letter.
    std::ranges::stable_sort(metadata, {}, [](const auto &entry) {
        return text::normalize(entry.first, text::Form::Decomposed);
    });
    for (const auto &[key, raw] : metadata) {
        const std::string value = withoutControls(raw);
        if (value.empty()) continue;
        arguments.push_back("-metadata");
        arguments.push_back(key + "=" + value);
    }
    arguments.push_back(std::string(output));
    return arguments;
}

JL_COMPONENT_END
