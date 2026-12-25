//
//  IntakeSetupFiles.h
//  foo_jl_intake
//
//  The disk's part of the setup sheet (IntakeSetupSpec): what is at a path,
//  the folders of a library, and the spec files.
//
//  A spec file is written new (O_EXCL, 0600; the folder 0700 when it has to
//  be made). sweepSetupSpecFiles deletes only those whose pid is not alive
//  (kill(pid, 0) gives ESRCH), so another foobar2000 running at the same
//  time keeps its files.
//
//  Thread-safety: reentrant; no shared state. Call them on a utility queue:
//  a stat on a mounted share can stall.
//

#pragma once

#include <cstddef>
#include <string>

#include "IntakeNames.h"
#include "intake/IntakeSetupSpec.h"

namespace intake JL_HIDDEN {

// One stat (following symlinks), for diskFactFor.
DiskKind diskKindOf(const std::string &path);

// One readdir of `root`: the folders in it, without those that
// isTopLevelNameSkipped names. d_type is trusted; only DT_UNKNOWN entries
// are lstat'ed. Symlinks are not folders.
TopLevelListing listTopLevelFolders(const std::string &root);

// Creates `dir` (0700) when missing, then `dir`/`name` new (O_EXCL,
// O_NOFOLLOW, 0600) with `json`. False with `error` set when it cannot; a
// file it started is removed again.
bool writeSetupSpecFile(const std::string &dir, const std::string &name, const std::string &json,
                        std::string &error);

// Deletes `dir`/`name` when it is a setup spec file name (anything else is
// left). True when a file was removed.
bool removeSetupSpecFile(const std::string &dir, const std::string &name);

// Deletes the setup spec files in `dir` whose pid is not alive and not this
// process's (regular files only). Returns how many it deleted.
size_t sweepSetupSpecFiles(const std::string &dir);

} // namespace intake
