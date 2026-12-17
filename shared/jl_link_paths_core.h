//
//  jl_link_paths_core.h
//  JL components, shared
//
//  "Store share tracks through the link": a JL component that adds files can store a track from a network share's own
//  folder (/Volumes/<share>/..., or mac-volume://<id>/... of that volume) through the link folder instead (a symlink on
//  this Mac that points at the share), so the stored path stays the same however the share is mounted. Off by default.
//  This half is Foundation and POSIX only, no foobar2000 SDK, so a component's tests and an SDK-free preferences page
//  can include it. jl_link_paths.h adds the configStore half and the mac-volume resolver.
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
//  - No mutable inline variable, no static member, no Objective-C class.
//  - kLinkPathsVersion covers this header and jl_link_paths.h together: a change in either that alters behaviour bumps
//    it; one that changes a layout or a signature also bumps the inline namespace (v1 -> v2). A key or a notification
//    whose meaning changes gets a new name instead.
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

#include <cstddef>
#include <cstdint>
#include <cstring>
#include <string>
#include <vector>

#pragma GCC visibility push(hidden)

namespace jl_link_paths {
inline namespace v1 {

// ---------------------------------------------------------------------------------------------------------------------
// Version, keys and the notification

inline constexpr int kLinkPathsVersion = 1;

inline constexpr const char *kSharedEnabledKey = "jl.link_paths.enabled";
inline constexpr const char *kSharedFolderKey = "jl.link_paths.folder";
inline constexpr bool kDefaultEnabled = false;  // the option, shared and own, when absent
inline constexpr bool kDefaultSync = true;      // a component's sync, when absent

// A component's own keys; prefix is its configStore prefix with its trailing dot ("foo_plorg.").
inline std::string ownEnabledKey(const std::string &prefix) {
    return prefix + "link_paths.enabled";
}
inline std::string ownSyncKey(const std::string &prefix) {
    return prefix + "link_paths.sync";
}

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
// The option

// The value a component acts on: with sync on the shared one, else its own.
inline constexpr bool effectiveEnabled(bool sync, bool shared, bool own) {
    return sync ? shared : own;
}

// ---------------------------------------------------------------------------------------------------------------------
// Helpers

namespace detail {

inline bool hasPrefix(const std::string &s, const char *prefix) {
    const size_t n = strlen(prefix);
    return s.size() >= n && s.compare(0, n, prefix) == 0;
}

inline bool isASCII(const std::string &s) {
    for (unsigned char c : s) {
        if (c >= 0x80) return false;
    }
    return true;
}

inline bool isSpace(char c) {
    return c == ' ' || c == '\t' || c == '\n' || c == '\r';
}

inline std::string trimmed(const std::string &s) {
    size_t b = 0, e = s.size();
    while (b < e && isSpace(s[b])) b++;
    while (e > b && isSpace(s[e - 1])) e--;
    return s.substr(b, e - b);
}

// The non-empty components between slashes.
inline std::vector<std::string> components(const std::string &path) {
    std::vector<std::string> out;
    size_t i = 0;
    while (i <= path.size()) {
        size_t j = path.find('/', i);
        if (j == std::string::npos) j = path.size();
        if (j > i) out.push_back(path.substr(i, j - i));
        i = j + 1;
    }
    return out;
}

// The path without its trailing slashes ("/" becomes "").
inline std::string withoutTrailingSlashes(const std::string &path) {
    size_t e = path.size();
    while (e > 0 && path[e - 1] == '/') e--;
    return path.substr(0, e);
}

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

// One path component against another: equal once both are NFC, case-sensitive.
inline bool sameComponent(const std::string &a, const std::string &b) {
    if (a == b) return true;
    if (isASCII(a) && isASCII(b)) return false;
    return nfc(a) == nfc(b);
}

// The first components of path are those of prefix (sameComponent each).
inline bool startsWithComponents(const std::vector<std::string> &path, const std::vector<std::string> &prefix) {
    if (prefix.empty() || prefix.size() > path.size()) return false;
    for (size_t i = 0; i < prefix.size(); i++) {
        if (!sameComponent(prefix[i], path[i])) return false;
    }
    return true;
}

inline int hexValue(char c) {
    if (c >= '0' && c <= '9') return c - '0';
    if (c >= 'a' && c <= 'f') return c - 'a' + 10;
    if (c >= 'A' && c <= 'F') return c - 'A' + 10;
    return -1;
}

// %XX decoded to its byte; a '%' not followed by two hex digits is kept.
inline std::string percentDecoded(const std::string &s) {
    std::string out;
    out.reserve(s.size());
    for (size_t i = 0; i < s.size(); i++) {
        if (s[i] == '%' && i + 2 < s.size()) {
            const int hi = hexValue(s[i + 1]), lo = hexValue(s[i + 2]);
            if (hi >= 0 && lo >= 0) {
                out += (char)(hi * 16 + lo);
                i += 2;
                continue;
            }
        }
        out += s[i];
    }
    return out;
}

// The share part of a network mount's source, percent-decoded, without trailing slashes: "/share/path" from
// "//[user[:password]@]host/share/path" (smbfs, afpfs) or "scheme://host/share/path" (webdav), "/path" from
// "host:/path" (nfs). "" when there is none, or it is only "/".
inline std::string sharePart(const std::string &source) {
    std::string path;
    const size_t scheme = source.find("://");
    if (hasPrefix(source, "//") || (scheme != std::string::npos && scheme > 0 && source.find('/') == scheme + 1)) {
        const size_t hostStart = hasPrefix(source, "//") ? 2 : scheme + 3;
        const size_t slash = source.find('/', hostStart);
        if (slash == std::string::npos) return "";
        path = source.substr(slash);
    } else {
        const size_t colon = source.find(":/");
        if (colon == std::string::npos || colon == 0) return "";
        path = source.substr(colon + 1);
    }
    return withoutTrailingSlashes(percentDecoded(path));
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

}  // namespace detail

// ---------------------------------------------------------------------------------------------------------------------
// Folders, lexical only (ported from plorg's MirrorIndex with its test cases)

// "." and ".." of an absolute path resolved lexically, extra slashes dropped. "" unless absolute and not "/" itself.
inline std::string lexicalAbsolute(const std::string &path) {
    if (path.empty() || path[0] != '/') return "";
    std::vector<std::string> stack;
    for (const std::string &c : detail::components(path)) {
        if (c == ".") continue;
        if (c == "..") {
            if (!stack.empty()) stack.pop_back();
            continue;
        }
        stack.push_back(c);
    }
    if (stack.empty()) return "";
    std::string out;
    for (const std::string &c : stack) {
        out += '/';
        out += c;
    }
    return out;
}

// The link folder as typed: surrounding whitespace trimmed, "~" or "~/..." expanded with home, then lexicalAbsolute.
// "" when empty, relative, "~user" or "/".
inline std::string normalizeFolderSetting(const std::string &setting, const std::string &home) {
    std::string s = detail::trimmed(setting);
    if (s.empty()) return "";
    if (s[0] == '~') {
        if (s.size() > 1 && s[1] != '/') return "";  // ~user is not supported
        if (home.empty() || home[0] != '/') return "";
        s = home + s.substr(1);
    }
    return lexicalAbsolute(s);
}

// Absolute target of a symlink at linkPath whose readlink() text is target; a relative target resolves lexically
// against the link's folder. "" when unusable.
inline std::string resolveLinkTarget(const std::string &linkPath, const std::string &target) {
    if (target.empty()) return "";
    if (target[0] == '/') return lexicalAbsolute(target);
    const size_t slash = linkPath.rfind('/');
    if (slash == std::string::npos) return "";
    return lexicalAbsolute(linkPath.substr(0, slash + 1) + target);
}

// path equals mountPath or lies below it, on a component boundary.
inline bool pathIsAtOrBelow(const std::string &path, const std::string &mountPath) {
    const std::string mount = detail::withoutTrailingSlashes(mountPath);
    if (mount.empty()) return !path.empty() && path[0] == '/';  // "/" contains everything
    if (path.size() < mount.size()) return false;
    if (path.compare(0, mount.size(), mount) != 0) return false;
    return path.size() == mount.size() || path[mount.size()] == '/';
}

// ---------------------------------------------------------------------------------------------------------------------
// Mounts

// smbfs, nfs, afpfs, webdav.
inline bool isNetworkFsType(const char *fsType) {
    const char *const types[] = {"smbfs", "nfs", "afpfs", "webdav"};  // local, so no static state
    for (const char *t : types) {
        if (strcmp(fsType, t) == 0) return true;
    }
    return false;
}

// One mount table entry: where it is mounted, what from, its file system type, its MNT_LOCAL flag and its size.
struct Mount {
    std::string point;      // f_mntonname, "/Volumes/music"
    std::string source;     // f_mntfromname, "//user@nas.local/music"
    std::string fsType;     // f_fstypename, "smbfs"
    bool local = true;      // MNT_LOCAL
    uint64_t capacity = 0;  // f_bsize * f_blocks in bytes, as the table has it; 0 when unknown
};

// A network file system type, or a mount the kernel doesn't flag local.
inline bool isNetworkMount(const Mount &mount) {
    return !mount.local || isNetworkFsType(mount.fsType.c_str());
}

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

// path is at or below a network mount (isNetworkMount), lexically.
inline bool isOnNetworkMount(const std::string &path, const std::vector<Mount> &mounts) {
    for (const Mount &m : mounts) {
        if (isNetworkMount(m) && pathIsAtOrBelow(path, m.point)) return true;
    }
    return false;
}

// The target and the folders that show the same files: target first, then for every other network mount (smbfs,
// afpfs, nfs, webdav) of the same share as the mount that holds the target, the same subfolder below that mount's
// point. Same share: the same source, or the same share part (detail::sharePart, compared ignoring case and Unicode
// normalization) AND the same capacity in the mount table, so the home and the away mount of one share are both
// found but a share of the same name on another server is not. Both come from the table without asking the share
// (MNT_NOWAIT); when either capacity is 0 (unknown) or they differ, say just after the volume was resized, the mount
// is not an alias and its paths stay as they are. The mount that holds the target is the deepest one whose point
// contains it; when it is local, no folder is added. Empty when target is not an absolute path.
inline std::vector<std::string> aliases(const std::string &target, const std::vector<Mount> &mounts) {
    std::vector<std::string> out;
    const std::string folder = lexicalAbsolute(target);
    if (folder.empty()) return out;
    out.push_back(folder);

    const Mount *holder = nullptr;
    size_t holderDepth = 0;
    for (const Mount &m : mounts) {
        if (!pathIsAtOrBelow(folder, m.point)) continue;
        const size_t depth = detail::withoutTrailingSlashes(m.point).size();
        if (!holder || depth > holderDepth) {
            holder = &m;
            holderDepth = depth;
        }
    }
    if (!holder || !isNetworkFsType(holder->fsType.c_str())) return out;

    const std::string below = folder.substr(holderDepth);  // "" or "/sub/folder"
    const std::string share = detail::sharePart(holder->source);
    for (const Mount &m : mounts) {
        if (&m == holder || !isNetworkFsType(m.fsType.c_str())) continue;
        bool same = m.source == holder->source;
        if (!same && !share.empty() && holder->capacity != 0 && m.capacity == holder->capacity) {
            const std::string other = detail::sharePart(m.source);
            same = !other.empty() && detail::sameSharePart(other, share);
        }
        if (!same) continue;
        const std::string alias = lexicalAbsolute(detail::withoutTrailingSlashes(m.point) + below);
        if (alias.empty()) continue;
        bool known = false;
        for (const std::string &f : out) known = known || f == alias;
        if (!known) out.push_back(alias);
    }
    return out;
}

// ---------------------------------------------------------------------------------------------------------------------
// The link

enum class LinkState {
    NotSet,        // no folder
    NotOnThisMac,  // the folder is on a network mount
    NotALink,      // missing, not a symlink, unreadable, or a link to a link
    PointsTo,      // target set
};

struct LinkTarget {
    LinkState state = LinkState::NotSet;
    std::string target;  // absolute, lexical; only with PointsTo
};

// What the link folder points at. The folder is checked against mounts first (a network mount is refused without a
// look at the disk), then lstat and one readlink of the folder itself; a relative target resolves lexically against
// the folder's parent. A target that is itself a symlink is NotALink; that is checked with lstat only when the target
// is not on a network mount, so the share is never touched. A target that doesn't exist (share not mounted) still
// PointsTo.
inline LinkTarget linkTarget(const std::string &folder, const std::vector<Mount> &mounts) {
    LinkTarget out;
    const std::string link = lexicalAbsolute(folder);
    if (link.empty()) return out;
    if (isOnNetworkMount(link, mounts)) {
        out.state = LinkState::NotOnThisMac;
        return out;
    }
    out.state = LinkState::NotALink;
    struct stat st;
    if (lstat(link.c_str(), &st) != 0 || !S_ISLNK(st.st_mode)) return out;
    char buf[PATH_MAX];
    const ssize_t n = readlink(link.c_str(), buf, sizeof(buf) - 1);
    if (n <= 0) return out;
    const std::string target = resolveLinkTarget(link, std::string(buf, (size_t)n));
    if (target.empty()) return out;
    if (!isOnNetworkMount(target, mounts)) {
        struct stat targetStat;
        if (lstat(target.c_str(), &targetStat) == 0 && S_ISLNK(targetStat.st_mode)) return out;  // a link to a link
    }
    out.state = LinkState::PointsTo;
    out.target = target;
    return out;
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

// The link as it is now, for one batch of adds: its folder and the folders it stands for.
struct Link {
    std::string folder;              // the link folder, the form tracks are stored through
    std::vector<std::string> roots;  // its target, then the target's aliases
    bool usable() const { return !folder.empty() && !roots.empty(); }
};

// The link folder (normalized), its target and the target's aliases; not usable unless the folder PointsTo.
inline Link currentLink(const std::string &folder, const std::vector<Mount> &mounts) {
    Link out;
    const LinkTarget target = linkTarget(folder, mounts);
    if (target.state != LinkState::PointsTo) return out;
    out.folder = lexicalAbsolute(folder);
    out.roots = aliases(target.target, mounts);
    return out;
}

// currentLink against the current mount table.
inline Link currentLink(const std::string &folder) {
    return currentLink(folder, currentMounts());
}

// ---------------------------------------------------------------------------------------------------------------------
// Translation

// A POSIX path at or below one of targetAndAliases becomes link plus the path's remaining components, each exactly as
// given, joined by single slashes, with a trailing slash when the path has one. Components are compared NFC and
// case-sensitive. Unchanged: a relative path, a path with a "." or ".." component, a path already at or below link,
// and any other path. No file:// in or out.
inline std::string translatePOSIX(const std::string &path, const std::string &link,
                                  const std::vector<std::string> &targetAndAliases) {
    if (path.empty() || path[0] != '/') return path;
    const std::string base = detail::withoutTrailingSlashes(link);
    if (base.empty() || base[0] != '/') return path;
    const std::vector<std::string> parts = detail::components(path);
    for (const std::string &c : parts) {
        if (c == "." || c == "..") return path;
    }
    if (detail::startsWithComponents(parts, detail::components(base))) return path;
    for (const std::string &root : targetAndAliases) {
        const std::vector<std::string> rootParts = detail::components(root);
        if (!detail::startsWithComponents(parts, rootParts)) continue;
        std::string out = base;
        for (size_t i = rootParts.size(); i < parts.size(); i++) {
            out += '/';
            out += parts[i];
        }
        if (path.back() == '/') out += '/';
        return out;
    }
    return path;
}

// Splits "mac-volume://<id>/<rest>" into its id (not empty) and rest (may be empty). False for anything else.
inline bool splitMacVolume(const std::string &fb2kPath, std::string &id, std::string &rest) {
    if (!detail::hasPrefix(fb2kPath, "mac-volume://")) return false;
    const size_t start = sizeof("mac-volume://") - 1;
    const size_t slash = fb2kPath.find('/', start);
    if (slash == std::string::npos || slash == start) return false;
    id = fb2kPath.substr(start, slash - start);
    rest = fb2kPath.substr(slash + 1);
    return true;
}

// "mac-volume://<id>/<rest>" whose volume's native root (g_get_native_path of "mac-volume://<id>/") is nativeRoot:
// translatePOSIX of nativeRoot plus rest. Returns the POSIX path through the link when that translates, else fb2kPath
// unchanged (also when nativeRoot is empty, not absolute, or still has "://", that is unresolved).
inline std::string translateNativeRoot(const std::string &fb2kPath, const std::string &nativeRoot,
                                       const std::string &link, const std::vector<std::string> &targetAndAliases) {
    std::string id, rest;
    if (!splitMacVolume(fb2kPath, id, rest)) return fb2kPath;
    if (nativeRoot.empty() || nativeRoot[0] != '/' || nativeRoot.find("://") != std::string::npos) return fb2kPath;
    const std::string posix = detail::withoutTrailingSlashes(nativeRoot) + "/" + rest;
    const std::string translated = translatePOSIX(posix, link, targetAndAliases);
    return translated == posix ? fb2kPath : translated;
}

// A location as a component gets it for an add: a POSIX path, a foobar2000 "file://" path (raw, not percent-encoded),
// or "mac-volume://" with its volume's native root (nativeRoot, "" when not known). Returns the POSIX path through
// the link when it translates, else location unchanged; other schemes are always unchanged. A component that hands
// the result to an API taking foobar2000 paths prefixes "file://" when the result differs from location.
inline std::string translateLocation(const std::string &location, const std::string &nativeRoot,
                                     const std::string &link, const std::vector<std::string> &targetAndAliases) {
    if (detail::hasPrefix(location, "mac-volume://")) {
        return translateNativeRoot(location, nativeRoot, link, targetAndAliases);
    }
    if (detail::hasPrefix(location, "file://")) {
        const std::string posix = location.substr(7);
        const std::string translated = translatePOSIX(posix, link, targetAndAliases);
        return translated == posix ? location : translated;
    }
    if (!location.empty() && location[0] == '/') return translatePOSIX(location, link, targetAndAliases);
    return location;
}

}  // namespace v1
}  // namespace jl_link_paths

#pragma GCC visibility pop
