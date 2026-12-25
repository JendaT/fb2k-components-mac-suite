//
//  VolumeLocality.h
//  foo_simplaylist_mac
//
//  What core/simplaylist/VolumeLocality.h asks of the Mac: the mount table, an existence check that stays on the local
//  volumes, and a file's stats against the host's.
//
//  No foobar2000 SDK. Unit tested in Tests/VolumeLocalityTests.cpp.
//

#pragma once

#include "simplaylist/VolumeLocality.h"
#include "CoreNames.h"

#include <sys/param.h>
#include <sys/mount.h>
#include <sys/stat.h>
#include <errno.h>
#include <fcntl.h>

#include <cstdint>
#include <vector>

namespace simplaylist {

// The mount table as the kernel holds it. MNT_NOWAIT asks no filesystem, so a share that isn't
// answering can't hold this up. Make it once per job, not per path.
inline std::vector<MountedVolume> mountedVolumes() {
    std::vector<MountedVolume> volumes;
    const int expected = getfsstat(nullptr, 0, MNT_NOWAIT);
    if (expected <= 0) return volumes;
    // Room for what mounts between the two calls. One that doesn't fit is left out, as if it came later.
    std::vector<struct statfs> entries((size_t)expected + 8);
    const int count = getfsstat(entries.data(), (int)(entries.size() * sizeof(struct statfs)), MNT_NOWAIT);
    for (int i = 0; i < count; i++) {
        volumes.push_back({entries[(size_t)i].f_mntonname, (entries[(size_t)i].f_flags & MNT_LOCAL) != 0});
    }
    return volumes;
}

// Only what says the file isn't there makes it missing. Anything else says nothing about the file: a folder that
// can't be searched, an I/O error, a name too long, and what the check itself can't do, a symlink on the way and a
// kernel without its flag.
inline LocalFile localFileStateForError(int error) {
    return error == ENOENT || error == ENOTDIR ? LocalFile::missing : LocalFile::noAnswer;
}

// What can be told without leaving the local volumes. A symlink may lead anywhere, so none is followed, and
// one on the way or as the file itself is no answer. So is a kernel without that flag. It has to be a stat:
// faccessat with this flag says yes to a symlink as the file, which looks like a file that's there.
inline LocalFile localFileState(const char *path) {
    struct stat info;
    if (fstatat(AT_FDCWD, path, &info, AT_SYMLINK_NOFOLLOW_ANY) == 0) {
        return S_ISLNK(info.st_mode) ? LocalFile::noAnswer : LocalFile::there;
    }
    return localFileStateForError(errno);
}

// Writing a file URL to a pasteboard makes AppKit stat it on the caller's thread, and that stat follows every
// symlink, so a URL only goes as it is when the checks find nothing else behind it.
inline DragOffer dragOffer(const char *path, const std::vector<MountedVolume> &volumes) {
    return isOnLocalVolume(path, volumes) ? dragOfferFor(localFileState(path)) : DragOffer::promise;
}

// What a drag start does with a track, by the path the host has and the POSIX path that gave. A mac-volume path's text
// can be out of date, and may then name another disk's file or a mount that's gone, so nothing is checked on it: it's
// always promised, and asks the resolver when it's read.
inline DragOffer dragOfferForTrack(const char *hostPath, const char *path, const std::vector<MountedVolume> &volumes) {
    return isMacVolumePath(hostPath) ? DragOffer::promise : dragOffer(path, volumes);
}

// fileMatchesHostStats for the file at a path, by one stat that follows symlinks, as AppKit's of a file URL does: on a share
// that isn't answering it waits as that one would. No stat, or something other than a file there, is no match. With no stats
// from the host there's nothing to look at.
inline bool fileAtPathMatchesHostStats(const char *path, const HostFileStats &host) {
    if (!host.known()) return false;
    struct stat info;
    if (stat(path, &info) != 0 || !S_ISREG(info.st_mode)) return false;
    return fileMatchesHostStats((uint64_t)info.st_size, info.st_mtimespec.tv_sec, info.st_mtimespec.tv_nsec, host);
}

}  // namespace simplaylist
