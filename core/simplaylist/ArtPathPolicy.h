//
//  ArtPathPolicy.h
//  foo_simplaylist_mac
//
//  The path rules of album art lookup: which file a track's path names, which cover names to
//  try beside it, and whether a source the host reports belongs to the track. No I/O and no SDK.
//  The style says whose paths they are; Windows ones have two separators, drives and shares.
//
//  The SDK's extract_native_path takes file:// off and decodes nothing, so a % in such a path is
//  normally a literal one. Decoding stays for a path that really is encoded. See trackDirectory.
//

#pragma once

#include "common/Base.h"
#include "common/Path.h"

#include <cstddef>
#include <iterator>
#include <string>
#include <utility>
#include <vector>

JL_COMPONENT_BEGIN(simplaylist)
namespace art {

namespace detail {

inline int hexDigit(char c) {
    if (c >= '0' && c <= '9') return c - '0';
    if (c >= 'a' && c <= 'f') return c - 'a' + 10;
    if (c >= 'A' && c <= 'F') return c - 'A' + 10;
    return -1;
}

// The Unicode standard's table 3-7: no overlong forms, no surrogates, nothing past U+10FFFF.
inline bool isValidUtf8(const std::string &text) {
    const auto continues = [&text](size_t i, unsigned low = 0x80, unsigned high = 0xBF) {
        if (i >= text.size()) return false;
        const unsigned byte = (unsigned char)text[i];
        return byte >= low && byte <= high;
    };
    for (size_t i = 0; i < text.size();) {
        const unsigned lead = (unsigned char)text[i];
        if (lead < 0x80) {
            i += 1;
        } else if (lead >= 0xC2 && lead <= 0xDF) {
            if (!continues(i + 1)) return false;
            i += 2;
        } else if (lead >= 0xE0 && lead <= 0xEF) {
            const unsigned low = lead == 0xE0 ? 0xA0 : 0x80;
            const unsigned high = lead == 0xED ? 0x9F : 0xBF;
            if (!continues(i + 1, low, high) || !continues(i + 2)) return false;
            i += 3;
        } else if (lead >= 0xF0 && lead <= 0xF4) {
            const unsigned low = lead == 0xF0 ? 0x90 : 0x80;
            const unsigned high = lead == 0xF4 ? 0x8F : 0xBF;
            if (!continues(i + 1, low, high) || !continues(i + 2) || !continues(i + 3)) return false;
            i += 4;
        } else {
            return false;
        }
    }
    return true;
}

// Decoded once, if the whole path reads as encoded: every % starts an escape, and the result is
// UTF-8 with no NUL. Anything else was never encoded, so its % are literal and it comes back as it
// is. stringByRemovingPercentEncoding returned nil for those.
inline std::string percentDecoded(const std::string &path) {
    if (path.find('%') == std::string::npos) return path;
    std::string decoded;
    decoded.reserve(path.size());
    for (size_t i = 0; i < path.size(); i++) {
        if (path[i] != '%') {
            decoded += path[i];
            continue;
        }
        if (i + 2 >= path.size()) return path;
        const int high = hexDigit(path[i + 1]);
        const int low = hexDigit(path[i + 2]);
        if (high < 0 || low < 0) return path;
        const char byte = (char)(high * 16 + low);
        if (byte == 0) return path;
        decoded += byte;
        i += 2;
    }
    return isValidUtf8(decoded) ? decoded : path;
}

inline bool hasFileScheme(const std::string &path) {
    return path.rfind("file://", 0) == 0;
}

// The test the SDK's extract_native_path makes: any :// means a scheme.
inline bool hasOtherScheme(const std::string &path) {
    return !hasFileScheme(path) && path.find("://") != std::string::npos;
}

inline std::string withoutFileScheme(const std::string &path) {
    return hasFileScheme(path) ? path.substr(7) : path;
}

// Up to the last slash: "/" for a path at the root, and "" for one with no slash at all.
// A Windows root keeps its separator, as "C:" alone is the drive's current directory.
inline std::string directoryPart(const std::string &path, jl::path::Style style) {
    if (style == jl::path::Style::Windows) return jl::path::parent(path, style);
    const size_t slash = path.rfind('/');
    if (slash == std::string::npos) return "";
    return slash == 0 ? std::string("/") : path.substr(0, slash);
}

// Whether art's path starts with the directory of track's, slash included. A track path with no
// slash has no directory to compare, and passes. Windows paths compare by their names instead: the
// host may write either separator, and a drive or share in either case. That resolves "..", too.
inline bool sharesTrackDirectory(const std::string &art, const std::string &track, jl::path::Style style) {
    if (style == jl::path::Style::Windows) {
        const std::string directory = directoryPart(track, style);
        return directory.empty() || jl::path::isWithin(directoryPart(art, style), directory, style);
    }
    const size_t slash = track.rfind('/');
    return slash == std::string::npos || art.compare(0, slash + 1, track, 0, slash + 1) == 0;
}

// Whether Windows can have a file of that name: no separator, no ":", which would name a stream of
// another file, no wildcard, and not a device such as CON.jpg.
inline bool isWindowsFileName(const std::string &name) {
    return jl::path::safeFileName(name, {'_', name.size(), true}) == name;
}

}  // namespace detail

// A track's path read as encoded: a file:// path without its scheme and percent-decoded once, and a
// bare path as it is, since it isn't a URL. "" for any other scheme, such as mac-volume://, whose
// UUIDs match nothing macOS reports: only the host can read those.
inline std::string normalizePath(const std::string &fb2kPath) {
    if (detail::hasOtherScheme(fb2kPath)) return "";
    return detail::hasFileScheme(fb2kPath) ? detail::percentDecoded(fb2kPath.substr(7)) : fb2kPath;
}

// The directory to look for a track's cover files in, or "" if there's none to look in. The path as
// it is first, since that's how the host reads it, so a directory really named a%20b is the track's
// and a b is somewhere else. Only if that isn't there is the path read as encoded. directoryExists
// says if a directory is on the disk: the only I/O here, and what it's given may need its ~ expanding.
template <typename DirectoryExists>
inline std::string trackDirectory(const std::string &fb2kPath, DirectoryExists directoryExists,
                                  jl::path::Style style = jl::path::kNative) {
    if (detail::hasOtherScheme(fb2kPath)) return "";
    const std::string literal = detail::directoryPart(detail::withoutFileScheme(fb2kPath), style);
    if (!literal.empty() && directoryExists(literal)) return literal;
    const std::string decoded = detail::directoryPart(normalizePath(fb2kPath), style);
    return !decoded.empty() && decoded != literal && directoryExists(decoded) ? decoded : "";
}

// The cover file names to try in a track's directory, best first: named after the album, then the
// artist and album, then the conventional ones. A name from a tag is far less likely to be a false
// match in a flat directory full of unrelated files. A tag with a "/" in it, or that is just "." or
// "..", could never name a file in the directory, only leave it, so such a name is left out. Dots
// anywhere else are a name's own: ...And Justice for All.jpg is in the directory. On Windows the names
// it can't have are left out as well. Empty tags count as missing.
inline std::vector<std::string> candidateNames(const std::string &album, const std::string &artist,
                                               jl::path::Style style = jl::path::kNative) {
    static const char *const kExtensions[] = {"jpg", "png", "jpeg"};
    static const char *const kConventional[] = {
        "cover.jpg",  "cover.png",
        "folder.jpg", "folder.png",
        "front.jpg",  "front.png",
        "album.jpg",  "album.png",
        "Cover.jpg",  "Cover.png",
        "Folder.jpg", "Folder.png",
    };

    std::vector<std::string> names;
    const bool windows = style == jl::path::Style::Windows;
    const auto addFromTags = [&names, windows](std::string stem) {
        // Trailing slashes go, as stringByAppendingPathExtension: always took them off.
        while (!stem.empty() && (stem.back() == '/' || (windows && stem.back() == '\\'))) stem.pop_back();
        if (stem.empty() || stem == "." || stem == ".." || stem.find('/') != std::string::npos) return;
        for (const char *extension : kExtensions) {
            const std::string name = stem + "." + extension;
            if (!windows || detail::isWindowsFileName(name)) names.push_back(name);
        }
    };

    if (!album.empty()) {
        addFromTags(album);
        if (!artist.empty()) addFromTags(artist + " - " + album);
    }
    names.insert(names.end(), std::begin(kConventional), std::end(kConventional));
    return names;
}

// The bleed-through guard: album_art_manager_v2 can fall back to library-wide stubs, so a source
// only counts if it's in the track's directory or under it. Subdirectories are deliberate: art in
// scans/cover.jpg has always been accepted. The host may report a file:// track's art as a bare
// path, so the scheme doesn't count.
//
// As they are first, which is what the host hands out and accepts all it ever did. Then decoded,
// for one side encoded and the other not. mac-volume:// paths are consistent between the two host
// calls, so those only compare as they are.
inline bool isInsideDirectory(const std::string &artPath, const std::string &trackPath,
                              jl::path::Style style = jl::path::kNative) {
    const std::string art = detail::withoutFileScheme(artPath);
    const std::string track = detail::withoutFileScheme(trackPath);
    if (detail::sharesTrackDirectory(art, track, style)) return true;
    if (detail::hasOtherScheme(artPath) || detail::hasOtherScheme(trackPath)) return false;
    return detail::sharesTrackDirectory(detail::percentDecoded(art), detail::percentDecoded(track), style);
}

}  // namespace art
JL_COMPONENT_END
