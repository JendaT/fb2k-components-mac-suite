#pragma once
//
//  LinkPaths.h
//
//  "Store share tracks through the link": a component that adds files can store a track from a network share's own
//  folder (/Volumes/<share>/..., or mac-volume://<id>/... of that volume) through the link folder instead (a symlink on
//  this Mac that points at the share), so the stored path stays the same however the share is mounted. Off by default.
//  This is the part that needs no system: keys, texts, lexical paths, aliases, translation, and what the resolver of
//  volume ids knows. shared/jl_link_paths_core.h adds the mount table and the link itself, shared/jl_link_paths.h the
//  settings and the resolver's queue.
//
//  Paths are UTF-8 bytes in std::string, kept byte for byte: foobar2000 keeps a file:// path as raw UTF-8 (never
//  percent-encoded), and a name may be decomposed. Everything here is lexical.
//
//  How a path is translated (translatePOSIX): the link gives its target, plus the target's aliases (the same share
//  mounted again, at /Volumes/music-1 say). A path at or below one of those folders, compared component by component
//  (each composed, case-sensitive), becomes the link folder plus the path's remaining components exactly as given.
//  Anything else stays as it is.
//
//  Inline except nameRules and what is in texts: a component that isn't on the core yet compiles this through shared/
//  and has no core library to link. It brings its own NameRules, on CoreFoundation.
//
//  A change that alters behaviour bumps kLinkPathsVersion in shared/jl_link_paths_core.h; one that changes a layout or
//  a signature also bumps the inline namespace (v1 -> v2).
//
#include "common/Base.h"
#include <map>
#include <mutex>
#include <set>

JL_COMPONENT_BEGIN(link_paths)
inline namespace v1 {

// ---------------------------------------------------------------------------------------------------------------------
// Keys and the option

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

// The value a component acts on: with sync on the shared one, else its own.
inline constexpr bool effectiveEnabled(bool sync, bool shared, bool own) {
    return sync ? shared : own;
}

// ---------------------------------------------------------------------------------------------------------------------
// Names

// How names are compared, which takes Unicode tables.
struct NameRules {
    std::string (*composed)(const std::string &);                       // NFC; bytes that aren't UTF-8 unchanged
    bool (*sameShare)(const std::string &, const std::string &);        // ignoring case and normalization
};
const NameRules &nameRules();  // on common/Text.h

namespace detail {

inline bool hasPrefix(const std::string &s, std::string_view prefix) {
    return std::string_view(s).starts_with(prefix);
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

// One path component against another: equal once both are composed (NFC), case-sensitive.
inline bool sameComponent(const std::string &a, const std::string &b, const NameRules &rules) {
    if (a == b) return true;
    if (isASCII(a) && isASCII(b)) return false;
    return rules.composed(a) == rules.composed(b);
}

// The first components of path are those of prefix (sameComponent each).
inline bool startsWithComponents(const std::vector<std::string> &path, const std::vector<std::string> &prefix,
                                 const NameRules &rules) {
    if (prefix.empty() || prefix.size() > path.size()) return false;
    for (size_t i = 0; i < prefix.size(); i++) {
        if (!sameComponent(prefix[i], path[i], rules)) return false;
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

}  // namespace detail

// ---------------------------------------------------------------------------------------------------------------------
// Folders, lexical only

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
    const std::string_view type = fsType;
    return type == "smbfs" || type == "nfs" || type == "afpfs" || type == "webdav";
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
inline std::vector<std::string> aliases(const std::string &target, const std::vector<Mount> &mounts,
                                        const NameRules &rules) {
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
            same = !other.empty() && (other == share || rules.sameShare(other, share));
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

// The two looks at the disk that linkTarget takes. Neither follows a link.
struct LinkReader {
    virtual ~LinkReader() = default;
    virtual bool isLink(const std::string &path) = 0;
    virtual std::string read(const std::string &path) = 0;  // the link's text; "" when it can't be read
};

// What the link folder points at. The folder is checked against mounts first (a network mount is refused without a
// look at the disk), then one read of the link itself; a relative target resolves lexically against the folder's
// parent. A target that is itself a symlink is NotALink; that is looked at only when the target is not on a network
// mount, so the share is never touched (a dead one can hang for minutes). A target that doesn't exist (share not
// mounted) still PointsTo.
inline LinkTarget linkTarget(const std::string &folder, const std::vector<Mount> &mounts, LinkReader &disk) {
    LinkTarget out;
    const std::string link = lexicalAbsolute(folder);
    if (link.empty()) return out;
    if (isOnNetworkMount(link, mounts)) {
        out.state = LinkState::NotOnThisMac;
        return out;
    }
    out.state = LinkState::NotALink;
    if (!disk.isLink(link)) return out;
    const std::string target = resolveLinkTarget(link, disk.read(link));
    if (target.empty()) return out;
    if (!isOnNetworkMount(target, mounts) && disk.isLink(target)) return out;  // a link to a link
    out.state = LinkState::PointsTo;
    out.target = target;
    return out;
}

// The link as it is now, for one batch of adds: its folder and the folders it stands for.
struct Link {
    std::string folder;              // the link folder, the form tracks are stored through
    std::vector<std::string> roots;  // its target, then the target's aliases
    bool usable() const { return !folder.empty() && !roots.empty(); }
};

// The link folder (normalized), its target and the target's aliases; not usable unless the folder PointsTo.
inline Link currentLink(const std::string &folder, const std::vector<Mount> &mounts, LinkReader &disk,
                        const NameRules &rules) {
    Link out;
    const LinkTarget target = linkTarget(folder, mounts, disk);
    if (target.state != LinkState::PointsTo) return out;
    out.folder = lexicalAbsolute(folder);
    out.roots = aliases(target.target, mounts, rules);
    return out;
}

// ---------------------------------------------------------------------------------------------------------------------
// Translation

// A POSIX path at or below one of targetAndAliases becomes link plus the path's remaining components, each exactly as
// given, joined by single slashes, with a trailing slash when the path has one. Components are compared NFC and
// case-sensitive. Unchanged: a relative path, a path with a "." or ".." component, a path already at or below link,
// and any other path. No file:// in or out.
inline std::string translatePOSIX(const std::string &path, const std::string &link,
                                  const std::vector<std::string> &targetAndAliases,
                                  const NameRules &rules) {
    if (path.empty() || path[0] != '/') return path;
    const std::string base = detail::withoutTrailingSlashes(link);
    if (base.empty() || base[0] != '/') return path;
    const std::vector<std::string> parts = detail::components(path);
    for (const std::string &c : parts) {
        if (c == "." || c == "..") return path;
    }
    if (detail::startsWithComponents(parts, detail::components(base), rules)) return path;
    for (const std::string &root : targetAndAliases) {
        const std::vector<std::string> rootParts = detail::components(root);
        if (!detail::startsWithComponents(parts, rootParts, rules)) continue;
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
                                       const std::string &link, const std::vector<std::string> &targetAndAliases,
                                       const NameRules &rules) {
    std::string id, rest;
    if (!splitMacVolume(fb2kPath, id, rest)) return fb2kPath;
    if (nativeRoot.empty() || nativeRoot[0] != '/' || nativeRoot.find("://") != std::string::npos) return fb2kPath;
    const std::string posix = detail::withoutTrailingSlashes(nativeRoot) + "/" + rest;
    const std::string translated = translatePOSIX(posix, link, targetAndAliases, rules);
    return translated == posix ? fb2kPath : translated;
}

// A location as a component gets it for an add: a POSIX path, a foobar2000 "file://" path (raw, not percent-encoded),
// or "mac-volume://" with its volume's native root (nativeRoot, "" when not known). Returns the POSIX path through
// the link when it translates, else location unchanged; other schemes are always unchanged. A component that hands
// the result to an API taking foobar2000 paths prefixes "file://" when the result differs from location.
inline std::string translateLocation(const std::string &location, const std::string &nativeRoot,
                                     const std::string &link, const std::vector<std::string> &targetAndAliases,
                                     const NameRules &rules) {
    if (detail::hasPrefix(location, "mac-volume://")) {
        return translateNativeRoot(location, nativeRoot, link, targetAndAliases, rules);
    }
    if (detail::hasPrefix(location, "file://")) {
        const std::string posix = location.substr(7);
        const std::string translated = translatePOSIX(posix, link, targetAndAliases, rules);
        return translated == posix ? location : translated;
    }
    if (!location.empty() && location[0] == '/') return translatePOSIX(location, link, targetAndAliases, rules);
    return location;
}

// ---------------------------------------------------------------------------------------------------------------------
// Volume ids

// What is known of the native roots of mac-volume ids, without the lookup, which can take long and belongs on a
// background queue. Results and failures last until reset (a mount change, another link folder); an answer that was
// asked for before it is dropped. Any thread.
class VolumeRoots {
public:
    using Generation = std::uint64_t;

    // location through the link, or location unchanged. wanted is set to a volume id to look up, for next time.
    std::string translate(const std::string &location, const Link &link, const NameRules &rules, std::string &wanted) {
        wanted.clear();
        if (!link.usable()) return location;
        std::string id, rest;
        if (!splitMacVolume(location, id, rest)) return translateLocation(location, "", link.folder, link.roots, rules);
        std::string root;
        {
            std::lock_guard<std::mutex> lock(mutex_);
            if (closed_) return location;
            const auto found = roots_.find(id);
            if (found != roots_.end()) {
                root = found->second;
            } else if (!failed_.count(id) && !pending_.count(id)) {
                wanted = id;
            }
        }
        if (root.empty()) return location;
        return translateNativeRoot(location, root, link.folder, link.roots, rules);
    }

    // Whether id (the part between "mac-volume://" and the next "/") is to be looked up now: not when it is resolved,
    // failed or queued already.
    std::optional<Generation> begin(const std::string &id) {
        if (id.empty() || id.find('/') != std::string::npos) return std::nullopt;
        std::lock_guard<std::mutex> lock(mutex_);
        if (closed_ || roots_.count(id) || failed_.count(id) || pending_.count(id)) return std::nullopt;
        pending_.insert(id);
        return generation_;
    }

    // Whether the answer to a lookup from begin would still be taken.
    bool isCurrent(Generation generation) {
        std::lock_guard<std::mutex> lock(mutex_);
        return !closed_ && generation_ == generation;
    }

    // The native path of "mac-volume://<id>/", nullopt when there is none. One that isn't absolute, or still has "://",
    // is a failure too.
    void finish(const std::string &id, Generation generation, const std::optional<std::string> &nativePath) {
        const bool resolved = nativePath && !nativePath->empty() && (*nativePath)[0] == '/' &&
                              nativePath->find("://") == std::string::npos;
        std::lock_guard<std::mutex> lock(mutex_);
        if (closed_ || generation_ != generation) return;
        pending_.erase(id);
        if (resolved) {
            roots_[id] = *nativePath;
        } else {
            failed_.insert(id);
        }
    }

    // Forgets every result and failure. Gives every id seen so far, to begin again.
    std::vector<std::string> reset() {
        std::vector<std::string> known;
        std::lock_guard<std::mutex> lock(mutex_);
        for (const auto &entry : roots_) known.push_back(entry.first);
        known.insert(known.end(), failed_.begin(), failed_.end());
        known.insert(known.end(), pending_.begin(), pending_.end());
        roots_.clear();
        failed_.clear();
        pending_.clear();
        generation_++;
        return known;
    }

    // Nothing is translated from a volume id or taken any more.
    void close() {
        std::lock_guard<std::mutex> lock(mutex_);
        closed_ = true;
    }

private:
    std::mutex mutex_;
    bool closed_ = false;
    Generation generation_ = 0;
    std::map<std::string, std::string> roots_;  // id -> native root, as the lookup gave it
    std::set<std::string> failed_;              // ids that didn't resolve since the last reset
    std::set<std::string> pending_;             // ids being looked up
};

// ---------------------------------------------------------------------------------------------------------------------
// Texts: the same in every component. shared/jl_link_paths_core.h has them as NSString literals.

namespace texts {
inline constexpr std::string_view kCardTitle = "Adding files";
inline constexpr std::string_view kOptionTitle = "Store share tracks through the link";
inline constexpr std::string_view kOptionHint =
    "Tracks you add from a network share's own folder (/Volumes/...) are saved through the link folder instead, so "
    "their paths stay the same however the share is mounted. Off: foobar2000 saves them under the share's volume ID, "
    "which changes when the share is mounted another way.";
inline constexpr std::string_view kFolderHeading = "Link folder";
inline constexpr std::string_view kFolderPlaceholder = "e.g. ~/Music/NAS/music";
inline constexpr std::string_view kStatusNotSet = "Not set.";
inline constexpr std::string_view kStatusNotALink = "Not a link.";
inline constexpr std::string_view kStatusNotOnThisMac = "The link folder must be on this Mac.";
inline constexpr std::string_view kSyncTitle = "Sync with other JL components";
inline constexpr std::string_view kSyncHint =
    "Turning the option on or off here does the same in the other JL components that have this ticked.";
// The status line under the link folder field, "Points to <target>." for a link that can be used.
std::string status(const LinkTarget &link);
}  // namespace texts

}  // namespace v1
JL_COMPONENT_END
