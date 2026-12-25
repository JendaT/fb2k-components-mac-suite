//
//  VolumeLocality.h
//  foo_simplaylist_mac
//
//  Whether a path is on a local volume, told from its text and the list of volumes, without touching any of them, and what
//  a drag start does with the answer. For code on main with a path that may be on a share that has stopped answering,
//  where a stat doesn't come back. And whether a file is the one the host last saw for a track, by its stats, for a drag's
//  promise read with no answer from the resolver.
//
//  Unit tested in tests/VolumeLocalityTests.cpp.
//

#pragma once

#include "common/Path.h"
#include "common/Text.h"

#include <cstdint>
#include <string>
#include <string_view>
#include <vector>

JL_COMPONENT_BEGIN(simplaylist)

struct MountedVolume {
    std::string mountPoint;  // on Windows a drive's root, as C:\, or the folder a volume is mounted in
    bool local;
};

namespace detail {

inline bool isSeparator(char c, path::Style style) {
    return c == '/' || (style == path::Style::Windows && c == '\\');
}

// Ignoring ASCII case, as a volume usually does, so a path spelled otherwise can't get past its mount.
inline bool isUnderMount(std::string_view p, std::string_view mount, path::Style style = path::Style::Posix) {
    if (style == path::Style::Posix && mount == "/") return true;
    if (style == path::Style::Windows && !mount.empty() && isSeparator(mount.back(), style)) mount.remove_suffix(1);
    if (p.size() < mount.size()) return false;
    for (size_t i = 0; i < mount.size(); i++) {
        if (isSeparator(p[i], style) && isSeparator(mount[i], style)) continue;
        if (!text::equalsAsciiCase(p.substr(i, 1), mount.substr(i, 1))) return false;
    }
    return p.size() == mount.size() || isSeparator(p[mount.size()], style);
}

// A . or .. can lead out of the mount the path's text says it's in. An empty component, as in a doubled
// slash, the kernel reads as nothing, and then the text doesn't match the mount it's in. Windows drops dots and spaces at the
// end of a name, so nas. there is nas. start is behind the root's separator.
inline bool hasOddComponent(std::string_view p, size_t start = 1, path::Style style = path::Style::Posix) {
    while (start <= p.size()) {
        size_t end = start;
        while (end < p.size() && !isSeparator(p[end], style)) end++;
        const std::string_view part = p.substr(start, end - start);
        if (part.empty() || part == "." || part == "..") return true;
        if (style == path::Style::Windows && (part.back() == '.' || part.back() == ' ')) return true;
        if (end == p.size()) break;
        start = end + 1;
    }
    return false;
}

inline const MountedVolume *deepestMount(std::string_view p, const std::vector<MountedVolume> &volumes, path::Style style) {
    const MountedVolume *deepest = nullptr;
    for (const MountedVolume &volume : volumes) {
        if (!isUnderMount(p, volume.mountPoint, style)) continue;
        if (!deepest || volume.mountPoint.size() > deepest->mountPoint.size() ||
            (volume.mountPoint.size() == deepest->mountPoint.size() && !volume.local)) {
            deepest = &volume;
        }
    }
    return deepest;
}

}  // namespace detail

// True only for an absolute path whose deepest mount by its text is local. No answer counts as no,
// so what's said no to only misses a check it could have had. The text can't show a symlink on the way: a check of the
// file has to.
//
// On the Mac the data volume's own name for a firmlinked folder is a no: it reaches what's mounted
// there as well, and the table lists that only under the other name, as /Users/... or /Volumes/...
//
// What's left there is a yes for a path that reaches a mount with no symlink on the way. AT_SYMLINK_NOFOLLOW_ANY stops
// only at symlinks, so localFileState and then AppKit's stat go through that mount, on main. That's a mount under
// a local folder, on the boot volume or on a local disk in /Volumes, in a path spelling its name in another Unicode
// form or in a case beyond ASCII, which the volume takes for the same name and the text doesn't, and the kernel's
// /.nofollow, /.resolve and /.vol. A name directly in /Volumes gets no such yes, by the last check here.
//
// On Windows only a path with a drive letter can be local: \\server\share is a share, and what \\?\ and \\.\ lead to the
// text doesn't say. What's left there is a mount in a folder, reached by its short name, as NASMUS~1, or in a case beyond
// ASCII.
inline bool isOnLocalVolume(std::string_view p, const std::vector<MountedVolume> &volumes,
                            path::Style style = path::kNative) {
    if (style == path::Style::Windows) {
        const bool drive = p.size() >= 3 && p[1] == ':' && detail::isSeparator(p[2], style) &&
                           ((p[0] >= 'A' && p[0] <= 'Z') || (p[0] >= 'a' && p[0] <= 'z'));
        if (!drive || detail::hasOddComponent(p, 3, style)) return false;
        const MountedVolume *deepest = detail::deepestMount(p, volumes, style);
        return deepest && deepest->local;
    }
    if (p.empty() || p[0] != '/' || detail::hasOddComponent(p)) return false;
    if (detail::isUnderMount(p, "/System/Volumes/Data")) return false;
    const MountedVolume *deepest = detail::deepestMount(p, volumes, style);
    if (!deepest || !deepest->local) return false;
    // /Volumes is where shares go. A path there with no mount of its own by its text has one that's gone,
    // or one whose name is in another Unicode form, as an SMB name can be, and isn't the root's.
    return !(deepest->mountPoint == "/" && detail::isUnderMount(p, "/Volumes"));
}

enum class LocalFile { there, missing, noAnswer };

enum class DragOffer { leaveOut, url, promise };

// What a drag start does with a file on a local volume. Giving a URL as it is may make the system look at the file on the
// caller's thread, through every link, so it only goes when the check found nothing else behind it. What can't be told is
// promised, as what's on a share is, and the reader reports it if it's gone. Only a local file known gone is left out.
inline DragOffer dragOfferFor(LocalFile file) {
    if (file == LocalFile::missing) return DragOffer::leaveOut;
    return file == LocalFile::there ? DragOffer::url : DragOffer::promise;
}

// A path on a volume the Mac host keeps by its own id. Its native form is only the host's text for that volume.
inline bool isMacVolumePath(std::string_view hostPath) {
    return hostPath.starts_with("mac-volume://");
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

// Whether a file of this size, last modified then, in seconds and nanoseconds since 1970, is the one the host last saw: the
// same size, and a modification time less than a second from the host's either way, as the host may keep it to the second.
// Nothing is the file of stats the host doesn't have. Equal stats don't prove it: a copy that kept the file's size and time
// is equal too.
inline bool fileMatchesHostStats(uint64_t size, int64_t seconds, int64_t nanoseconds, const HostFileStats &host) {
    if (!host.known() || size != host.size) return false;
    // The whole seconds first: those of a damaged time don't fit the host's units.
    const int64_t seen = (int64_t)(host.timestamp / kHostTimeSecond) - (int64_t)(kHostTimeAtUnixEpoch / kHostTimeSecond);
    if (seconds < seen - 1 || seconds > seen + 1) return false;
    const int64_t second = (int64_t)kHostTimeSecond;
    const int64_t apart = (seconds - seen) * second + nanoseconds / 100 - (int64_t)(host.timestamp % kHostTimeSecond);
    return apart > -second && apart < second;
}

JL_COMPONENT_END
