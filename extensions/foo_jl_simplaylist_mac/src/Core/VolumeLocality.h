//
//  VolumeLocality.h
//  foo_simplaylist_mac
//
//  Whether a POSIX path is on a local volume, told without touching any volume, and an
//  existence check that stays on the local ones. For code on main with a path that may be
//  on a share that has stopped answering, where a stat doesn't come back.
//
//  No foobar2000 SDK. Unit tested in Tests/VolumeLocalityTests.cpp.
//

#pragma once

#include <sys/param.h>
#include <sys/mount.h>
#include <errno.h>
#include <fcntl.h>
#include <strings.h>
#include <unistd.h>

#include <string>
#include <string_view>
#include <vector>

namespace simplaylist {

struct MountedVolume {
    std::string mountPoint;
    bool local;
};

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

namespace detail {

// Ignoring ASCII case, as a volume usually does, so a path spelled otherwise can't get past its mount.
inline bool isUnderMount(std::string_view path, std::string_view mount) {
    if (mount == "/") return true;
    if (path.size() < mount.size() || strncasecmp(path.data(), mount.data(), mount.size()) != 0) return false;
    return path.size() == mount.size() || path[mount.size()] == '/';
}

// A . or .. can lead out of the mount the path's text says it's in.
inline bool hasDotComponent(std::string_view path) {
    size_t start = 0;
    while (start <= path.size()) {
        const size_t slash = path.find('/', start);
        const std::string_view part = path.substr(start, slash == std::string_view::npos ? std::string_view::npos : slash - start);
        if (part == "." || part == "..") return true;
        if (slash == std::string_view::npos) break;
        start = slash + 1;
    }
    return false;
}

}  // namespace detail

// True only for an absolute path whose deepest mount by its text is local. No answer counts as no,
// so what's said no to only misses a check it could have had. Two things the text can't show are left to
// localFileIsMissing: a symlink on the way, and a mount reached through a firmlinked name.
inline bool isOnLocalVolume(std::string_view path, const std::vector<MountedVolume> &volumes) {
    if (path.empty() || path[0] != '/' || detail::hasDotComponent(path)) return false;
    const MountedVolume *deepest = nullptr;
    for (const MountedVolume &volume : volumes) {
        if (!detail::isUnderMount(path, volume.mountPoint)) continue;
        if (!deepest || volume.mountPoint.size() > deepest->mountPoint.size() ||
            (volume.mountPoint.size() == deepest->mountPoint.size() && !volume.local)) {
            deepest = &volume;
        }
    }
    if (!deepest || !deepest->local) return false;
    // /Volumes is where shares go. A path there with no mount of its own by its text has one that's gone,
    // or one whose name is in another Unicode form, as an SMB name can be, and isn't the root's.
    return !(deepest->mountPoint == "/" && detail::isUnderMount(path, "/Volumes"));
}

// False for what exists, and for what can't be told without leaving the local volumes: a symlink on the way
// may lead anywhere, so none is followed. A kernel without that flag is the same: no answer, not missing.
inline bool localFileIsMissing(const char *path) {
    if (faccessat(AT_FDCWD, path, F_OK, AT_SYMLINK_NOFOLLOW_ANY) == 0) return false;
    return errno != ELOOP && errno != EINVAL;
}

}  // namespace simplaylist
