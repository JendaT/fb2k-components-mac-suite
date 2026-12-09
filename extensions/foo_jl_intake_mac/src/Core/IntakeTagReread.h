//
//  IntakeTagReread.h
//  foo_jl_intake
//
//  Which playlist entries a tag write changed (tag plan Part 1 step 6,
//  "Re-reading the written files"). The CLI keeps each file's mtime to the
//  nanosecond, so neither foobar2000's file monitor nor the Media Library
//  notices a tag write: the flow (Integration/IntakeTagFlow) makes
//  foobar2000 read the written files again (metadb_io_v2::load_info_async
//  with load_info_force). Pure: the SDK side matches and reads.
//
//  Which files (TagRereadTarget):
//   - after exit 0: the `applied[].path` rows, relative to the reply's
//     `release_dir`, each once;
//   - every file of the release (allFiles) after an exit 2 from a library
//     form, a library write that ended without a reply, or a recovery
//     (Finish, or one a write ran first: it may rename files).
//  The release dir is in the CLI's namespace. It is mapped to the Mac side
//  with the library prefix pair (swap_prefix_from to swap_prefix_to; a
//  folder outside a usable pair is used as it is: the CLI may report Mac
//  paths), then each file is `dir + "/" + path`. A relative path that is
//  absolute, empty, or has a "." or ".." segment is dropped (counted in
//  `dropped`): the CLI gives paths relative to the release.
//
//  Keys: every path goes through `key`, the view's match key (IntakeView
//  matchKey: lexical clean, NFC, then the mount alias table). So one key
//  covers both Unicode forms (an SMB share's NFD names), every mount of
//  the share ("/Volumes/music" and "/Volumes/music-1") and a share link
//  (B11): a playlist entry in any spelling (file://, mac-volume:// once
//  converted, a link) whose key matches is one of the written files. With
//  allFiles, an entry matches when its key lies under the folder's key.
//
//  `macFiles` keeps each file as the Mac side spells it (before the alias
//  table), for the forms the flow adds beside the playlist entries, so a
//  file in no playlist is read too: the canonical form
//  (g_get_canonical_path) when the playlists use its volume form, and each
//  share-link form (tagLinkPaths) foobar2000 already has tags for. With
//  allFiles the caller passes the files it knows (the window's tracks);
//  the folder match still covers the rest.
//
//  Thread-safety: pure functions.
//

#pragma once

#include <functional>
#include <string>
#include <string_view>
#include <unordered_set>
#include <vector>

#include "IntakeMountAliases.h"  // MountEntry, MountAliases::LinkEntry
#include "IntakeSwapPlanner.h"   // LibraryPrefix

namespace intake {

// A path's match key; false when it has none (another scheme, relative).
using TagKeyFunction = std::function<bool(std::string_view path, std::string &key)>;

struct TagRereadTarget {
    bool allFiles = false;
    std::string macDir;                 // the release folder on the Mac side
    std::vector<std::string> macFiles;  // each file on the Mac side, each once
    std::string dirKey;                 // the folder's key
    std::unordered_set<std::string> fileKeys;
    size_t dropped = 0;                 // relative paths left out
    std::string why;                    // not usable: why (no release dir, no key)

    bool usable() const { return why.empty() && (allFiles ? !dirKey.empty() : !fileKeys.empty()); }
};

// See the top of this file. `releaseDir` in the CLI's namespace.
TagRereadTarget tagRereadTarget(std::string_view releaseDir, const std::vector<std::string> &relativePaths,
                                bool allFiles, const LibraryPrefix &prefix, const TagKeyFunction &key);

// `entryKey` (a playlist entry's key, built with the same function) is one
// of the written files.
bool tagRereadMatches(const TagRereadTarget &target, std::string_view entryKey);

// The release folder on the Mac side (the prefix pair forward), lexically
// clean; "" when `releaseDir` is not an absolute path.
std::string tagMacReleaseDir(std::string_view releaseDir, const LibraryPrefix &prefix);

// `macFile` as each share link spells it ("file://<link>/..."), each once,
// in both Unicode forms. A link leads to the file when its target is above it,
// under any mount of the file's share (aliasMountPaths, linkFormFor). The
// caller checks which of them foobar2000 knows: the others would be new
// metadb entries.
std::vector<std::string> tagLinkPaths(std::string_view macFile, const std::vector<MountEntry> &mounts,
                                      const std::vector<MountAliases::LinkEntry> &links);

// `path` is a usable path relative to the release: not empty, not
// absolute, no "." or ".." segment, no empty segment.
bool tagRelativePathUsable(std::string_view path);

} // namespace intake
