//
//  VolumeLocality.h
//  foo_simplaylist_mac
//
//  Whether a POSIX path is on a local volume, told without touching any volume, an existence
//  check that stays on the local ones, and what a drag start does with the two answers. For code
//  on main with a path that may be on a share that has stopped answering, where a stat doesn't
//  come back. And whether a file is the one the host last saw for a track, by its stats, for a
//  drag's promise read with no answer from the resolver.
//
//  No foobar2000 SDK. Unit tested in Tests/VolumeLocalityTests.cpp.
//

#pragma once

#include <sys/param.h>
#include <sys/mount.h>
#include <sys/stat.h>
#include <errno.h>
#include <fcntl.h>
#include <string.h>
#include <strings.h>
#include <unistd.h>

#include <cstdint>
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

// A . or .. can lead out of the mount the path's text says it's in. An empty component, as in a doubled
// slash, the kernel reads as nothing, and then the text doesn't match the mount it's in. For an absolute path.
inline bool hasOddComponent(std::string_view path) {
    size_t start = 1;
    while (start <= path.size()) {
        const size_t slash = path.find('/', start);
        const std::string_view part = path.substr(start, slash == std::string_view::npos ? std::string_view::npos : slash - start);
        if (part.empty() || part == "." || part == "..") return true;
        if (slash == std::string_view::npos) break;
        start = slash + 1;
    }
    return false;
}

}  // namespace detail

// True only for an absolute path whose deepest mount by its text is local. No answer counts as no,
// so what's said no to only misses a check it could have had. The text can't show a symlink on the way:
// localFileState does. The data volume's own name for a firmlinked folder is a no: it reaches what's mounted
// there as well, and the table lists that only under the other name, as /Users/... or /Volumes/...
//
// What's left is a yes for a path that reaches a mount with no symlink on the way. AT_SYMLINK_NOFOLLOW_ANY stops
// only at symlinks, so localFileState and then AppKit's stat go through that mount, on main. That's a mount under
// a local folder, on the boot volume or on a local disk in /Volumes, in a path spelling its name in another Unicode
// form or in a case beyond ASCII, which the volume takes for the same name and the text doesn't, and the kernel's
// /.nofollow, /.resolve and /.vol. A name directly in /Volumes gets no such yes, by the last check here.
inline bool isOnLocalVolume(std::string_view path, const std::vector<MountedVolume> &volumes) {
    if (path.empty() || path[0] != '/' || detail::hasOddComponent(path)) return false;
    if (detail::isUnderMount(path, "/System/Volumes/Data")) return false;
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

enum class LocalFile { there, missing, noAnswer };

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

enum class DragOffer { leaveOut, url, promise };

// Writing a file URL to a pasteboard makes AppKit stat it on the caller's thread, and that stat follows every
// symlink, so a URL only goes as it is when the checks find nothing else behind it. Anything else is promised, whether
// it's on a share or can't be told, and Finder reports it if it's gone. Only a local file known gone is left out.
inline DragOffer dragOffer(const char *path, const std::vector<MountedVolume> &volumes) {
    if (!isOnLocalVolume(path, volumes)) return DragOffer::promise;
    const LocalFile file = localFileState(path);
    if (file == LocalFile::missing) return DragOffer::leaveOut;
    return file == LocalFile::there ? DragOffer::url : DragOffer::promise;
}

// A path on a volume the host keeps by its own id. Its POSIX form here is only the host's text for that volume.
inline bool isMacVolumePath(const char *hostPath) {
    return strncmp(hostPath, "mac-volume://", 13) == 0;
}

// What a drag start does with a track, by the path the host has and the POSIX path that gave. A mac-volume path's text
// can be out of date, and may then name another disk's file or a mount that's gone, so nothing is checked on it: it's
// always promised, and asks the resolver when it's read.
inline DragOffer dragOfferForTrack(const char *hostPath, const char *path, const std::vector<MountedVolume> &volumes) {
    return isMacVolumePath(hostPath) ? DragOffer::promise : dragOffer(path, volumes);
}

// What the host last saw of a track's file, as it keeps it in memory for the track (metadb_handle::get_filestats, which
// touches no file): its size in bytes and its modification time in the host's units, 100 ns from 1601. The defaults are
// the host's own for none (filestats_invalid).
struct HostFileStats {
    uint64_t size = UINT64_MAX;
    uint64_t timestamp = 0;
    bool known() const { return size != UINT64_MAX && timestamp != 0; }
};

// 1970 in the host's time, and one second of it.
inline constexpr uint64_t kHostTimeAtUnixEpoch = 116444736000000000ULL;
inline constexpr uint64_t kHostTimeSecond = 10000000ULL;

// Whether a file of this size, last modified then, is the one the host last saw: the same size, and a modification time
// less than a second from the host's either way, as the host may keep it to the second. Nothing is the file of stats the
// host doesn't have. Equal stats don't prove it: a copy that kept the file's size and time is equal too.
inline bool fileMatchesHostStats(uint64_t size, const struct timespec &modified, const HostFileStats &host) {
    if (!host.known() || size != host.size) return false;
    const __int128 now = (__int128)modified.tv_sec * kHostTimeSecond + modified.tv_nsec / 100 + kHostTimeAtUnixEpoch;
    const __int128 seen = host.timestamp;
    return (now > seen ? now - seen : seen - now) < kHostTimeSecond;
}

// The same for the file at a path, by one stat that follows symlinks, as AppKit's of a file URL does: on a share that
// isn't answering it waits as that one would. No stat, or something other than a file there, is no match. With no stats
// from the host there's nothing to look at.
inline bool fileAtPathMatchesHostStats(const char *path, const HostFileStats &host) {
    if (!host.known()) return false;
    struct stat info;
    if (stat(path, &info) != 0 || !S_ISREG(info.st_mode)) return false;
    return fileMatchesHostStats((uint64_t)info.st_size, info.st_mtimespec, host);
}

}  // namespace simplaylist
