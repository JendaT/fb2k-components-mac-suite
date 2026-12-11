//
//  CompilationGroupKey.h
//  foo_simplaylist_mac
//
//  The group key of a track tagged as part of a compilation (TCMP / COMPILATION = 1), when a group pattern is in
//  effect. SDK-free so it is unit-tested standalone; GroupDetectionService.mm formats the texts and calls it.
//
//  A group pattern (P9-D10) joins neighbouring tracks whose key text is the same, and names the group from its first
//  track's header. For a compilation whose tracks have different artists that shows every track under the first
//  one's artist. A track flagged as a compilation therefore keeps the header's text in its key, as groups did before
//  the group pattern: neighbours with the same header text still form one group, and ones with a different artist
//  start their own. The separator is U+001F, which a pattern's text can't be told from but a key never needs to be
//  read back, and which keeps a flagged track from sharing a key with an unflagged one.
//

#pragma once

#include <string>

namespace simplaylist {

// What a title-format script returns for a track that is tagged as a compilation: "1", or "" for any other.
// Compiled once per job, next to the group pattern. Either field name is read, as taggers write either.
inline constexpr const char *kCompilationFlagScript = "$if($or($strcmp(%compilation%,1),$strcmp(%tcmp%,1)),1,)";

inline constexpr char kCompilationKeySeparator = '\x1f';

// The key a track has: the group pattern's text, or for a compilation that text and its header's.
inline std::string groupKeyFor(const char *groupText, bool compilation, const char *header) {
    std::string key = groupText;
    if (compilation) {
        key += kCompilationKeySeparator;
        key += header;
    }
    return key;
}

}  // namespace simplaylist
