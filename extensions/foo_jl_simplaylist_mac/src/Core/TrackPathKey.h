//
//  TrackPathKey.h
//  foo_simplaylist_mac
//
//  One file, two tracks: foobar2000 keys a track by its path string, so a file reached through two Unicode forms of
//  one path is two tracks. An SMB share lists names decomposed (NFD), so the Media Library holds "Tu\u0308rkie" while
//  a playlist filled from elsewhere holds the composed "T\u00fcrkie" for the same file, and search showed both.
//
//  The search corpus dedupes by handle first; a path with a non-ASCII byte is also keyed by its NFC form and subsong
//  here, so the second form of a path already seen is left out. An ASCII path has one form only: its handle is the key.
//
//  No SDK. Any thread.
//

#pragma once

#include "common/Text.h"
#include "simplaylist/HostText.h"
#include "CoreNames.h"

#include <cstdint>
#include <optional>
#include <string>

namespace simplaylist {

// True when every byte is below 0x80: such a path has no other Unicode form.
inline bool isAsciiPath(const char *path) {
    return !path || isAsciiText(path);
}

// The path in NFC, then '\n' and the subsong. A path that isn't valid UTF-8 is kept as its bytes, so it only ever
// matches itself.
inline std::string nfcPathKey(const char *path, uint32_t subsong) {
    std::string key;
    if (path) {
        const std::optional<std::string> text = readHostText(path);
        key = text ? jl::text::normalize(*text, jl::text::Form::Composed) : path;
    }
    key += '\n';
    key += std::to_string(subsong);
    return key;
}

}  // namespace simplaylist
