//
//  OldOrganizer.cpp
//  foo_plorg
//

#include "plorg/OldOrganizer.h"

#include "common/Text.h"
#include "common/Url.h"
#include "plorg/PathCodec.h"
#include "plorg/PlainSearch.h"

#include <algorithm>
#include <optional>

JL_COMPONENT_BEGIN(plorg)

namespace {

constexpr size_t kLongestMarker = 500;

std::string markerText(ByteView bytes) {
    if (auto utf8 = text::decodeLikeNSString({reinterpret_cast<const char *>(bytes.data()), bytes.size()})) return *std::move(utf8);
    // Windows-1250 is what the old component wrote for Czech names.
    std::string out = text::fromWindows1250(bytes);
    return out.find("\uFFFD") == std::string::npos ? out : text::fromLatin1(bytes);
}

// From this UTF-16 unit on. Half a character counts as one that can't be shown.
std::string fromUnit(std::string_view s, size_t unit) {
    const std::string_view before = text::prefixUtf16(s, unit);
    const std::string_view rest = s.substr(before.size());
    if (text::utf16Length(before) == unit) return std::string(rest);
    return "\uFFFD" + std::string(rest.substr(text::nextCharacter(rest, 0)));
}

std::optional<TreeMarker> parsedMarker(std::string_view line) {
    if (line.starts_with("</F>")) return TreeMarker{TreeMarker::Kind::FolderEnd, false, ""};
    if (line.starts_with("<F>")) {
        if (text::utf16Length(line) < 5) return std::nullopt;
        return TreeMarker{TreeMarker::Kind::Folder, line[3] == 'E', fromUnit(line, 5)};
    }
    const std::string_view playlist = line.substr(3);
    const auto dash = findIn(playlist, "-");
    if (!dash) return std::nullopt;
    return TreeMarker{TreeMarker::Kind::Playlist, false, std::string(afterLast(playlist.substr(*dash + 1), kPathSeparator))};
}

// Escapes each "%" that begins no escape.
std::string withEscapedPercents(std::string_view s) {
    const auto isHex = [&](size_t i) { return i < s.size() && std::string_view("0123456789abcdefABCDEF").find(s[i]) != std::string_view::npos; };
    std::string out;
    for (size_t i = 0; i < s.size(); i++) {
        out += s[i];
        if (s[i] == '%' && !(isHex(i + 1) && isHex(i + 2))) out += "25";
    }
    return out;
}

std::string unescaped(std::string_view path, Log &log) {
    if (auto plain = url::decode(path)) return *std::move(plain);
    auto fixed = url::decode(withEscapedPercents(path));
    if (!fixed) return std::string(path);
    log.line("Fixed malformed percent encoding in path");
    return *std::move(fixed);
}

std::string slashed(std::string_view s) {
    return replaced(s, "\\", "/");
}

// Of a path with a drive or a share, for Windows, where it can be used without a mapping too.
std::string mappedWindowsPath(const std::string &path, const FolderMapping &mapping) {
    static constexpr path::Style kStyle = path::Style::Windows;
    for (const auto &[key, folder] : mapping.folders) {
        const std::string root = key.ends_with(':') ? key + '\\' : key;
        if (folder.empty() || !path::isAbsolute(root, kStyle) || !path::isWithin(path, root, kStyle)) continue;
        std::string out = folder;
        const auto parts = path::components(path, kStyle);
        for (size_t i = path::components(root, kStyle).size(); i < parts.size(); i++) out = path::join(out, parts[i], kStyle);
        return out;
    }
    return text::replaceAll(path, "/", "\\");
}

// Nothing for one that can't be mapped.
std::optional<std::string> mappedPath(std::string path, std::string_view line, const FolderMapping &mapping, path::Style style, Log &log) {
    if (style == path::Style::Windows && path::isAbsolute(path, style)) return mappedWindowsPath(path, mapping);
    if (path.starts_with('/') || path.starts_with("mac-volume://")) return path;

    const std::string_view drive = text::prefixUtf16(path, 2);
    if (drive.size() > 1 && drive.size() < path.size() && drive.ends_with(':') && text::utf16Length(drive) == 2) {
        const auto known = mapping.folders.find(text::upper(drive));
        const std::string &folder = known != mapping.folders.end() && !known->second.empty() ? known->second : mapping.fallback;
        if (!folder.empty()) path = folder + slashed(std::string_view(path).substr(drive.size()));
    } else if (path.starts_with("\\\\")) {
        const std::string share = slashed(path);
        for (const auto &[key, folder] : mapping.folders) {
            const std::string prefix = slashed(key);
            if (!(key.starts_with("\\\\") || key.starts_with("//")) || !share.starts_with(prefix)) continue;
            path = folder + share.substr(prefix.size());
            break;
        }
    } else if (path.starts_with("..\\") || path.starts_with(".\\") || contains(path, "\\")) {
        std::string relative = slashed(path);
        while (relative.starts_with("../")) relative.erase(0, 3);
        while (relative.starts_with("./")) relative.erase(0, 2);
        if (mapping.fallback.empty() || relative.empty()) {
            log.line("Skipping unmappable relative path: " + std::string(line));
            return std::nullopt;
        }
        static constexpr std::string_view kDownloads = "Downloads/";
        if (relative.starts_with(kDownloads)) relative.erase(0, kDownloads.size());
        path = path::join(mapping.fallback, relative, style);
        log.line("Converted relative path to: " + path);
        if (style == path::Style::Windows) return path;
    }
    if (!contains(path, "\\")) return path;
    log.line("Skipping invalid path with backslashes: " + path);
    return std::nullopt;
}

} // namespace

std::vector<TreeMarker> oldTreeMarkers(ByteView theme, Log &log) {
    const std::string_view data(reinterpret_cast<const char *>(theme.data()), theme.size());
    std::vector<TreeMarker> out;
    std::optional<std::string> firstFolder;
    size_t found = 0;
    for (size_t at = data.find('<'); at != std::string_view::npos && at + 4 < data.size();) {
        const std::string_view rest = data.substr(at, kLongestMarker);
        if (!rest.starts_with("<F>") && !rest.starts_with("<P>") && !rest.starts_with("</F>")) {
            at = data.find('<', at + 1);
            continue;
        }
        const size_t length = std::min(rest.find_first_of("\n\r<", 1), rest.size());
        const std::string line = markerText(theme.subspan(at, length));
        if (line.starts_with("<F>E-") || line.starts_with("<F>N-")) {
            const std::string name = line.substr(5);
            if (!firstFolder) {
                firstFolder = name;
                log.line("First folder: " + name);
            } else if (name == *firstFolder) {
                log.line("Found duplicate tree at marker " + std::to_string(found) + ", stopping");
                break;
            }
        }
        found++;
        if (auto marker = parsedMarker(line)) out.push_back(*std::move(marker));
        at = data.find('<', at + length);
    }
    log.line("Found " + std::to_string(found) + " tree markers in theme file");
    log.line("Parsing " + std::to_string(found) + " tree markers");
    return out;
}

std::vector<std::string> oldPlaylistTracks(std::string_view fplite, const FolderMapping &mapping, path::Style style, Log &log) {
    static constexpr std::string_view kFile = "file://";
    std::vector<std::string> out;
    for (const std::string_view raw : splitLines(fplite)) {
        const std::string_view line = text::trim(raw);
        std::string path = line.starts_with(kFile) ? unescaped(line.substr(kFile.size()), log) : std::string(line);
        if (path.empty()) continue;
        if (auto mapped = mappedPath(std::move(path), line, mapping, style, log)) out.push_back(*std::move(mapped));
    }
    return out;
}

JL_COMPONENT_END
