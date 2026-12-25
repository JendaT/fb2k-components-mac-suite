//
//  jl_link_paths_core.h
//  JL components, shared
//
//  "Store share tracks through the link": a JL component that adds files can store a track from a network share's own
//  folder (/Volumes/<share>/..., or mac-volume://<id>/... of that volume) through the link folder instead (a symlink on
//  this Mac that points at the share), so the stored path stays the same however the share is mounted. Off by default.
//  This half is core/common/LinkPaths.h (keys, lexical paths, aliases, translation) with what it takes from the system:
//  names compared by CoreFoundation, the mount table, the link on disk. No foobar2000 SDK, so a component's tests and an
//  SDK-free preferences page can include it. jl_link_paths.h adds the configStore half and the mac-volume resolver.
//
//  Settings (configStore; the read and write functions are in jl_link_paths.h):
//    jl.link_paths.enabled        int, absent 0    the option, shared by every component that has sync on
//    jl.link_paths.folder         string, absent   the link folder, normalized (normalizeFolderSetting); one for all
//    <prefix>link_paths.enabled   int, absent 0    a component's own value of the option
//    <prefix>link_paths.sync      int, absent 1    "Sync with other JL components"
//  A component uses effectiveEnabled(sync, shared, own). JLLinkPathsChangedNotification (on main, object nil) follows
//  every write; observers read the values again.
//
//  Paths are UTF-8 bytes in std::string, kept byte for byte: foobar2000 keeps a file:// path as raw UTF-8 (never
//  percent-encoded), and a name may be NFD. Everything that looks at the disk is lexical or reads the link itself:
//  no NSString/NSURL standardizing, no realpath, no stat of the share (a dead share can hang a stat for minutes).
//
//  How a path is translated (translatePOSIX): currentLink() reads the link once per batch of adds: its target, plus
//  the target's aliases (the same share mounted again, at /Volumes/music-1 say). A path at or below one of those
//  folders, compared component by component (each component NFC, case-sensitive), becomes the link folder plus the
//  path's remaining components exactly as given. Anything else stays as it is.
//
//  Header hygiene (D218), because every component that adopts this compiles its own copy into its own bundle:
//  - The body sits in "#pragma GCC visibility push(hidden)" and in namespace jl_link_paths::v1 (inline), so a bundle
//    exports no jl_link_paths symbol (gate: nm -gU -C on the binary) and the loader can't mix two components' versions.
//    The core's part is in the namespace jl, which is hidden too.
//  - No mutable inline variable, no static member, no Objective-C class.
//  - kLinkPathsVersion covers this header, core/common/LinkPaths.h and jl_link_paths.h together: a change in any of
//    them that alters behaviour bumps it; one that changes a layout or a signature also bumps the inline namespace
//    (v1 -> v2). A key or a notification whose meaning changes gets a new name instead.
//
//  Threads: none of its own. Everything here can run on any thread; currentMounts and linkTarget do a few system calls
//  (the mount table without waiting, lstat and readlink of the link folder), cheap enough for main.
//

#pragma once

#if !defined(__OBJC__) || !defined(__cplusplus)
#error "jl_link_paths_core.h is Objective-C++"
#endif

#import <Foundation/Foundation.h>
#include <CoreFoundation/CoreFoundation.h>

#include <limits.h>
#include <stdlib.h>
#include <sys/mount.h>
#include <sys/param.h>
#include <sys/stat.h>
#include <unistd.h>

#include <cstdint>
#include <string>
#include <utility>
#include <vector>

#include "common/LinkPaths.h"

#pragma GCC visibility push(hidden)

namespace jl_link_paths {
inline namespace v1 {

// By name: a file that uses this whole namespace would otherwise see two called detail.
using jl::link_paths::kSharedEnabledKey, jl::link_paths::kSharedFolderKey, jl::link_paths::kDefaultEnabled,
    jl::link_paths::kDefaultSync, jl::link_paths::ownEnabledKey, jl::link_paths::ownSyncKey,
    jl::link_paths::effectiveEnabled;
using jl::link_paths::lexicalAbsolute, jl::link_paths::normalizeFolderSetting, jl::link_paths::resolveLinkTarget,
    jl::link_paths::pathIsAtOrBelow;
using jl::link_paths::Mount, jl::link_paths::isNetworkFsType, jl::link_paths::isNetworkMount,
    jl::link_paths::isOnNetworkMount;
using jl::link_paths::LinkState, jl::link_paths::LinkTarget, jl::link_paths::LinkReader, jl::link_paths::Link;
using jl::link_paths::splitMacVolume, jl::link_paths::VolumeRoots, jl::link_paths::NameRules;

// ---------------------------------------------------------------------------------------------------------------------
// Version and the notification

inline constexpr int kLinkPathsVersion = 1;

// Posted on main, object nil, after any of the settings above is written through jl_link_paths.h.
inline NSString *const kChangedNotification = @"JLLinkPathsChangedNotification";

// ---------------------------------------------------------------------------------------------------------------------
// Texts: the same in every component

inline NSString *const kCardTitle = @"Adding files";
inline NSString *const kOptionTitle = @"Store share tracks through the link";
inline NSString *const kOptionHint =
    @"Tracks you add from a network share's own folder (/Volumes/...) are saved through the link folder instead, so "
    @"their paths stay the same however the share is mounted. Off: foobar2000 saves them under the share's volume ID, "
    @"which changes when the share is mounted another way.";
inline NSString *const kFolderHeading = @"Link folder";
inline NSString *const kFolderPlaceholder = @"e.g. ~/Music/NAS/music";
inline NSString *const kStatusNotSet = @"Not set.";
inline NSString *const kStatusNotALink = @"Not a link.";
inline NSString *const kStatusNotOnThisMac = @"The link folder must be on this Mac.";
// "Points to <target>." is built by statusText.
inline NSString *const kSyncTitle = @"Sync with other JL components";
inline NSString *const kSyncHint =
    @"Turning the option on or off here does the same in the other JL components that have this ticked.";

// ---------------------------------------------------------------------------------------------------------------------
// Names, compared by CoreFoundation

namespace detail {

using namespace jl::link_paths::detail;

// The UTF-8 bytes of a CFString.
inline std::string utf8Of(CFStringRef s) {
    const CFRange all = CFRangeMake(0, CFStringGetLength(s));
    CFIndex used = 0;
    CFStringGetBytes(s, all, kCFStringEncodingUTF8, 0, false, nullptr, 0, &used);
    std::string out((size_t)used, '\0');
    if (used > 0) CFStringGetBytes(s, all, kCFStringEncodingUTF8, 0, false, (UInt8 *)&out[0], used, &used);
    return out;
}

// NFC form of UTF-8 bytes; the bytes unchanged when they are ASCII or not valid UTF-8.
inline std::string nfc(const std::string &bytes) {
    if (isASCII(bytes)) return bytes;
    CFStringRef s = CFStringCreateWithBytes(kCFAllocatorDefault, (const UInt8 *)bytes.data(), (CFIndex)bytes.size(),
                                            kCFStringEncodingUTF8, false);
    if (!s) return bytes;
    CFMutableStringRef m = CFStringCreateMutableCopy(kCFAllocatorDefault, 0, s);
    CFRelease(s);
    if (!m) return bytes;
    CFStringNormalize(m, kCFStringNormalizationFormC);
    std::string out = utf8Of(m);
    CFRelease(m);
    return out;
}

inline std::string asciiLower(std::string s) {
    for (char &c : s) {
        if (c >= 'A' && c <= 'Z') c = (char)(c + ('a' - 'A'));
    }
    return s;
}

// Two share parts name the same share: equal ignoring case (SMB share names are) and Unicode normalization.
inline bool sameSharePart(const std::string &a, const std::string &b) {
    if (a == b) return true;
    CFStringRef sa = CFStringCreateWithBytes(kCFAllocatorDefault, (const UInt8 *)a.data(), (CFIndex)a.size(),
                                             kCFStringEncodingUTF8, false);
    CFStringRef sb = CFStringCreateWithBytes(kCFAllocatorDefault, (const UInt8 *)b.data(), (CFIndex)b.size(),
                                             kCFStringEncodingUTF8, false);
    bool same;
    if (sa && sb) {
        same = CFStringCompare(sa, sb, kCFCompareCaseInsensitive | kCFCompareNonliteral) == kCFCompareEqualTo;
    } else {
        same = asciiLower(a) == asciiLower(b);
    }
    if (sa) CFRelease(sa);
    if (sb) CFRelease(sb);
    return same;
}

// The core's NameRules here.
inline constexpr NameRules kNameRules{nfc, sameSharePart};

}  // namespace detail

// ---------------------------------------------------------------------------------------------------------------------
// Mounts

// The kernel's mount table as it stands (getmntinfo_r_np, MNT_NOWAIT): no file system is asked, so a dead share can't
// hang it. Empty on failure.
inline std::vector<Mount> currentMounts() {
    std::vector<Mount> out;
    struct statfs *table = nullptr;
    const int count = getmntinfo_r_np(&table, MNT_NOWAIT);
    for (int i = 0; i < count && table; i++) {
        Mount m;
        m.point = table[i].f_mntonname;
        m.source = table[i].f_mntfromname;
        m.fsType = table[i].f_fstypename;
        m.local = (table[i].f_flags & MNT_LOCAL) != 0;
        m.capacity = static_cast<uint64_t>(table[i].f_bsize) * static_cast<uint64_t>(table[i].f_blocks);
        out.push_back(std::move(m));
    }
    free(table);
    return out;
}

inline std::vector<std::string> aliases(const std::string &target, const std::vector<Mount> &mounts) {
    return jl::link_paths::aliases(target, mounts, detail::kNameRules);
}

// ---------------------------------------------------------------------------------------------------------------------
// The link

namespace detail {

struct DiskLinks final : LinkReader {
    bool isLink(const std::string &path) override {
        struct stat st;
        return lstat(path.c_str(), &st) == 0 && S_ISLNK(st.st_mode);
    }
    std::string read(const std::string &path) override {
        char buf[PATH_MAX];
        const ssize_t n = readlink(path.c_str(), buf, sizeof(buf) - 1);
        return n > 0 ? std::string(buf, (size_t)n) : std::string();
    }
};

}  // namespace detail

inline LinkTarget linkTarget(const std::string &folder, const std::vector<Mount> &mounts) {
    detail::DiskLinks disk;
    return jl::link_paths::linkTarget(folder, mounts, disk);
}

// linkTarget against the current mount table.
inline LinkTarget linkTarget(const std::string &folder) {
    return linkTarget(folder, currentMounts());
}

// The status line under the link folder field.
inline NSString *statusText(const LinkTarget &link) {
    switch (link.state) {
        case LinkState::NotSet:
            return kStatusNotSet;
        case LinkState::NotOnThisMac:
            return kStatusNotOnThisMac;
        case LinkState::NotALink:
            return kStatusNotALink;
        case LinkState::PointsTo: {
            NSString *target = [[NSString alloc] initWithBytes:link.target.data()
                                                        length:link.target.size()
                                                      encoding:NSUTF8StringEncoding];
            return [NSString stringWithFormat:@"Points to %@.", target ? target : @"?"];
        }
    }
    return kStatusNotSet;
}

inline Link currentLink(const std::string &folder, const std::vector<Mount> &mounts) {
    detail::DiskLinks disk;
    return jl::link_paths::currentLink(folder, mounts, disk, detail::kNameRules);
}

// currentLink against the current mount table.
inline Link currentLink(const std::string &folder) {
    return currentLink(folder, currentMounts());
}

// ---------------------------------------------------------------------------------------------------------------------
// Translation (core/common/LinkPaths.h says how)

inline std::string translatePOSIX(const std::string &path, const std::string &link,
                                  const std::vector<std::string> &targetAndAliases) {
    return jl::link_paths::translatePOSIX(path, link, targetAndAliases, detail::kNameRules);
}

inline std::string translateNativeRoot(const std::string &fb2kPath, const std::string &nativeRoot,
                                       const std::string &link, const std::vector<std::string> &targetAndAliases) {
    return jl::link_paths::translateNativeRoot(fb2kPath, nativeRoot, link, targetAndAliases, detail::kNameRules);
}

inline std::string translateLocation(const std::string &location, const std::string &nativeRoot,
                                     const std::string &link, const std::vector<std::string> &targetAndAliases) {
    return jl::link_paths::translateLocation(location, nativeRoot, link, targetAndAliases, detail::kNameRules);
}

}  // namespace v1
}  // namespace jl_link_paths

#pragma GCC visibility pop
