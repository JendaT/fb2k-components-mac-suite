//
//  IntakeTagReread.h
//  foo_jl_intake
//
//  Which playlist entries a tag write changed (tag plan Part 1 step 6,
//  "Re-reading the written files"). The CLI keeps each file's mtime to the
//  nanosecond, so neither foobar2000's file monitor nor the Media Library
//  notices a tag write: the flow (fb2k/IntakeTagFlow) makes
//  foobar2000 read the written files again (metadb_io_v2::load_info_async
//  with load_info_force). Pure: the SDK side matches and reads.
//
//  Which files (TagRereadTarget):
//   - after exit 0: the `applied[].path` rows, relative to the reply's
//     `release_dir`, each once;
//   - every file of the release (allFiles) after an exit 2 from a library
//     form, a library write that ended without a reply, or a recovery
//     (Finish, or one a write ran first: it may rename files).
//  The CLI runs on this computer, so the release dir is a path here; each
//  file is `path` in it. A relative path that is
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
//  `files` keeps each file as the release dir spells it (before the alias
//  table; NFC in the Posix style), for the forms the flow adds beside the playlist entries, so a
//  file in no playlist is read too: the canonical form
//  (g_get_canonical_path) when the playlists use its volume form, and each
//  share-link form (tagLinkPaths) foobar2000 already has tags for. With
//  allFiles the caller passes the files it knows (the window's tracks);
//  the folder match still covers the rest.
//
//  Thread-safety: pure functions.
//

#pragma once

#include "common/Base.h"
#include "common/Path.h"

#include <functional>
#include <string>
#include <string_view>
#include <unordered_set>
#include <vector>

#include "intake/IntakeMountAliases.h"  // MountEntry, MountAliases::LinkEntry

JL_COMPONENT_BEGIN(intake)

// A path's match key; false when it has none (another scheme, relative).
using TagKeyFunction = std::function<bool(std::string_view path, std::string &key)>;

struct TagRereadTarget {
    bool allFiles = false;
    std::string dir;                 // the release folder, lexically clean
    std::vector<std::string> files;  // each file in it, each once
    std::string dirKey;                 // the folder's key
    std::unordered_set<std::string> fileKeys;
    size_t dropped = 0;                 // relative paths left out
    std::string why;                    // not usable: why (no release dir, no key)

    bool usable() const { return why.empty() && (allFiles ? !dirKey.empty() : !fileKeys.empty()); }
};

// See the top of this file.
TagRereadTarget tagRereadTarget(std::string_view releaseDir, const std::vector<std::string> &relativePaths,
                                bool allFiles, const TagKeyFunction &key, path::Style style);

// `entryKey` (a playlist entry's key, built with the same function) is one
// of the written files.
bool tagRereadMatches(const TagRereadTarget &target, std::string_view entryKey);

// The release folder, lexically clean; "" when `releaseDir` is not an
// absolute path. NFC in the Posix style. Windows opens a name only by its own
// bytes, so there they stay.
std::string tagCleanReleaseDir(std::string_view releaseDir, path::Style style);

// `file` in the other Unicode form, "" when there is none: the CLI may not
// spell it as the disk does. Always "" in the Posix style. As with the link
// forms, the caller uses it only when foobar2000 knows it.
std::string tagOtherSpelling(std::string_view file, path::Style style);

// `file` as each share link spells it ("file://<link>/..."), each once,
// in both Unicode forms. A link leads to the file when its target is above it,
// under any mount of the file's share (aliasMountPaths, linkFormFor). The
// caller checks which of them foobar2000 knows: the others would be new
// metadb entries.
std::vector<std::string> tagLinkPaths(std::string_view file, const std::vector<MountEntry> &mounts,
                                      const std::vector<MountAliases::LinkEntry> &links, path::Style style);

// `path` is a usable path relative to the release: not empty, not
// absolute, no "." or ".." segment, no empty segment. On Windows '\'
// separates segments too, and a ':' (a drive or a stream) is refused.
bool tagRelativePathUsable(std::string_view path, path::Style style = path::kNative);

JL_COMPONENT_END
