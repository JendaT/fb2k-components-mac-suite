//
//  MirrorWalk.h
//  foo_plorg_mac
//
//  Lists the files on the mirror SSD for %plorg_mirror_status%. POSIX only (no
//  foobar2000 SDK), so Scripts/run_tests.sh compiles it standalone.
//

#pragma once

#include <sys/mount.h>

#include <functional>
#include <string>

#include "PlorgCore.h"
#include "plorg/MirrorController.h"

namespace plorg_mirror {

// Network file systems the walk refuses to enter.
bool isNetworkFsType(const char *fstypename);

// Called with the statfs of the opened walk root, once before the walk and
// once after it (to catch a volume that vanished or was swapped). Returns ""
// to accept, or the reason to refuse.
using RootCheck = std::function<std::string(const struct statfs &)>;

// Lists every regular file below root (fts, physical, one device, symlinks not
// followed, exclusions skipped). The root must be on a local, non-network file
// system and pass check. cancel is polled every 1,000 entries. Any unreadable
// directory or fts error fails the whole walk.
JL_HIDDEN WalkResult walkMirrorTree(const std::string &root, const RootCheck &check,
                                    const jl::CancelToken *cancel);

} // namespace plorg_mirror
