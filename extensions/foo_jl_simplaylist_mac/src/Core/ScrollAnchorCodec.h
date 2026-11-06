//
//  ScrollAnchorCodec.h
//  foo_simplaylist_mac
//
//  A saved scroll position as it's stored: {"index":N,"offset":x}, one config row per playlist,
//  keyed by the playlist's GUID. 1.6.x wrote the same JSON under the sanitized playlist name, and
//  those rows stay as they are until 2.0, so a downgrade still finds its positions.
//
//  v1 keys can't land among the new ones: the sanitizer keeps letters, digits, '_' and '-' and
//  never a '.', so no playlist name, however it's spelled, makes a key under scroll_anchor.g.
//
//  Keys are without "foo_simplaylist_mac.", as ConfigHelper.h takes them. No SDK here. Tested by
//  Tests/ScrollAnchorCodecTests.mm.
//

#pragma once

#include "PlaylistRef.h"

#include <cstddef>
#include <optional>
#include <string>

namespace simplaylist {

// A position in a playlist: a track, and how far the viewport's top is below that track's row.
// Negative when a header or padding sits above the track, inside the viewport.
struct ScrollAnchor {
    size_t index = 0;
    double offset = 0;
};

// The offset goes to one decimal, as 1.6.x wrote it, and doesn't depend on the process's locale.
std::string encodeScrollAnchor(const ScrollAnchor &anchor);

// Null for anything but an object with a whole, non-negative index. An offset that's missing or
// isn't a usable number is 0, since the index alone still finds the track.
std::optional<ScrollAnchor> decodeScrollAnchor(const std::string &json);

// "scroll_anchor.g.<GUID>"
std::string scrollAnchorKey(const PlaylistRef &ref);

// Whose row a key is. Null for anything but scroll_anchor.g.<GUID>, so v1 rows have no answer,
// including one whose playlist is named like a GUID.
std::optional<PlaylistRef> refOfScrollAnchorKey(const std::string &key);

// 1.6.x's key part for a playlist name: anything but letters, digits, '_' and '-' becomes '_',
// byte by byte, cut at 64 bytes. These keys exist in people's profiles, so this can't change.
std::string v1PlaylistKeyPart(const char *playlistName);

// "scroll_anchor.<sanitized name>"
std::string v1ScrollAnchorKey(const char *playlistName);

}  // namespace simplaylist
