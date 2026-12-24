//
//  MirrorWalk.h
//  foo_plorg_mac
//
//  Lists the files on the mirror SSD for %plorg_mirror_status%. POSIX only (no
//  foobar2000 SDK), so Scripts/run_tests.sh compiles it standalone.
//

#pragma once

#include <sys/mount.h>

#include <atomic>
#include <cstddef>
#include <cstdint>
#include <functional>
#include <string>
#include <vector>

namespace plorg_mirror {

// Network file systems the walk refuses to enter.
bool isNetworkFsType(const char *fstypename);

struct WalkResult {
    bool ok = false;
    bool rootMissing = false;      // root folder does not exist (ENOENT/ENOTDIR)
    std::string error;             // set when !ok
    std::vector<uint64_t> keys;    // sorted, unique
    size_t fileCount = 0;          // regular files counted
};

// Called with the statfs of the opened walk root, once before the walk and
// once after it (to catch a volume that vanished or was swapped). Returns ""
// to accept, or the reason to refuse.
using RootCheck = std::function<std::string(const struct statfs &)>;

// Lists every regular file below root (fts, physical, one device, symlinks not
// followed, exclusions skipped). The root must be on a local, non-network file
// system and pass check. cancel is polled every 1,000 entries. Any unreadable
// directory or fts error fails the whole walk.
WalkResult walkMirrorTree(const std::string &root, const RootCheck &check,
                          const std::atomic<bool> *cancel);

} // namespace plorg_mirror
