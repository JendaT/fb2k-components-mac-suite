//
//  IntakeWatchSet.cpp
//  foo_jl_intake
//

#include "intake/IntakeWatchSet.h"

#include "common/Text.h"
#include "intake/IntakePath.h"

#include <algorithm>
#include <deque>
#include <unordered_set>

JL_COMPONENT_BEGIN(intake)

namespace {

std::string keyFor(const std::string &path, path::Style style) {
    std::string key;
    if (normalizePath(path, key, style) != PathStatus::Ok) key.clear();
    return key;
}

constexpr int kMaxSymlinks = 32;  // MAXSYMLINKS
constexpr std::string_view kDataVolume = "/System/Volumes/Data";

// The parts of `path`, empty ones dropped.
void appendParts(std::string_view path, std::deque<std::string> &into, bool front, path::Style style) {
    const std::string_view separators = style == path::Style::Windows ? "/\\" : "/";
    std::vector<std::string> parts;
    size_t start = 0;
    while (start <= path.size()) {
        size_t end = path.find_first_of(separators, start);
        if (end == std::string_view::npos) end = path.size();
        if (end > start) parts.emplace_back(path.substr(start, end - start));
        start = end + 1;
    }
    if (front) {
        into.insert(into.begin(), parts.begin(), parts.end());
    } else {
        into.insert(into.end(), parts.begin(), parts.end());
    }
}

// Splits an absolute path. Windows takes ".." out before it looks at a link.
std::string rootAndRest(const std::string &path, path::Style style, std::string &rest) {
    const std::string text = style == path::Style::Windows ? path::normalize(path, style) : path;
    std::string root = path::root(text, style);
    rest = text.substr(std::min(root.size(), text.size()));
    return root;
}

} // anonymous namespace

std::string parentDirectory(std::string_view path, path::Style style) {
    if (style == path::Style::Windows) {
        const std::string clean = lexicalAbsolutePath(path, style);
        const std::string parent = lexicalAbsolutePath(path::parent(clean, style), style);
        return parent == clean ? std::string() : parent;
    }
    if (path.size() < 2 || path[0] != '/') return std::string();
    const size_t slash = path.rfind('/');
    if (slash == 0) return "/";
    return std::string(path.substr(0, slash));
}

bool isNetworkMount(const MountEntry &mount) {
    if (!mount.local) return true;
    static const char *const kNetworkTypes[] = {
        "smbfs", "nfs", "afpfs", "webdav", "cifs", "ftp", "autofs", "macfuse", "osxfuse", "fusefs", "fuse-t",
    };
    for (const char *type : kNetworkTypes) {
        if (mount.fsType == type) return true;
    }
    return false;
}

const MountEntry *mountHolding(std::string_view path, const std::vector<MountEntry> &mounts, path::Style style) {
    // Both sides as IntakePath keys (NFC), as MountAliases::build does: an
    // NFD mount point must still hold the NFC spelling of a path under it.
    std::string pathKey;
    if (normalizePath(path, pathKey, style) != PathStatus::Ok) return nullptr;
    const MountEntry *best = nullptr;
    size_t bestLength = 0;
    std::string point;
    for (const MountEntry &m : mounts) {
        if (normalizePath(m.mountPoint, point, style) != PathStatus::Ok) continue;
        size_t length = 0;
        if (isKeyUnder(pathKey, point, true)) {
            length = point.size();
        } else if (point.size() > kDataVolume.size() + 1 && isKeyUnder(point, kDataVolume, true)) {
            // A mount on the Data volume also holds its firmlinked spelling
            // (/System/Volumes/Data/home is /home).
            const std::string_view firmlinked = std::string_view(point).substr(kDataVolume.size());
            if (isKeyUnder(pathKey, firmlinked, true)) length = firmlinked.size();
        }
        if (length == 0) continue;
        // ">=": of two mounts on one point the later one is stacked on top
        // (getmntinfo lists in mount order), as in MountAliases.
        if (!best || length >= bestLength) {
            best = &m;
            bestLength = length;
        }
    }
    return best;
}

bool isSharePath(std::string_view path, path::Style style) {
    std::string key;
    if (style != path::Style::Windows || normalizePath(path, key, style) != PathStatus::Ok) return false;
    // "//?/" and "//./" name devices, a server only as "//?/UNC/".
    if (key.starts_with("//?/") || key.starts_with("//./")) return text::startsWithAsciiCase(key.substr(4), "UNC/");
    return key.starts_with("//");
}

bool mayResolvePath(std::string_view path, const std::vector<MountEntry> &mounts, path::Style style) {
    const MountEntry *m = mountHolding(path, mounts, style);
    return m != nullptr && !isNetworkMount(*m);
}

std::string resolveLocalPath(const std::string &path, const std::vector<MountEntry> &mounts,
                             const LinkReader &readLink, path::Style style, bool *touched, ResolveEnd *end) {
    if (touched) *touched = false;
    if (end) *end = ResolveEnd::Complete;
    if (!readLink || !path::isAbsolute(path, style)) {
        if (end) *end = ResolveEnd::Missing;
        return path;
    }
    // Resolved so far: no symlink in it, every component examined locally,
    // so ".." is its physical parent.
    std::string rest;
    std::string done = rootAndRest(path, style, rest);
    std::deque<std::string> todo;
    appendParts(rest, todo, false, style);
    int links = 0;
    // A drive may be a share, and a share has no folder above it: the root
    // itself says so. "/" does not, as its folders are looked up one by one.
    const auto onNetwork = [&] { return style == path::Style::Windows && !mayResolvePath(done, mounts, style); };
    if (onNetwork()) {
        if (end) *end = ResolveEnd::Network;
        return path;
    }
    while (!todo.empty()) {
        std::string name = std::move(todo.front());
        todo.pop_front();
        if (name == ".") continue;
        if (name == "..") {
            const std::string parent = parentDirectory(done, style);
            if (!parent.empty()) done = parent;
            continue;
        }
        const std::string next = pathInFolder(done, name, style);
        // Under a network mount, or under none known: not one lstat there.
        if (!mayResolvePath(next, mounts, style)) {
            todo.push_front(std::move(name));
            if (end) *end = ResolveEnd::Network;
            break;
        }
        std::string target;
        const LinkCheck check = readLink(next, target);
        if (touched) *touched = true;
        if (check == LinkCheck::NotLink) {
            done = next;
            continue;
        }
        if (check == LinkCheck::Missing || target.empty() || ++links > kMaxSymlinks) {
            todo.push_front(std::move(name));
            if (links > kMaxSymlinks) {
                if (end) *end = ResolveEnd::Loop;
                return path;  // a loop: as written
            }
            if (end) *end = ResolveEnd::Missing;
            break;
        }
        // The link's text replaces it; a relative one is read from `done`.
        rest = target;
        if (path::isAbsolute(target, style)) {
            done = rootAndRest(target, style, rest);
        } else if (target[0] == '/' || (target[0] == '\\' && style == path::Style::Windows)) {
            done = path::root(done, style);  // "\a": on the same drive
        }
        appendParts(rest, todo, true, style);
        if (onNetwork()) {
            if (end) *end = ResolveEnd::Network;
            break;
        }
    }
    std::string out = done;
    for (const std::string &name : todo) out = pathInFolder(out, name, style);
    const std::string clean = lexicalAbsolutePath(out, style);
    return clean.empty() ? path : clean;
}

ShareLinkRead readShareLink(const std::string &link, const std::vector<MountEntry> &mounts,
                            const LinkReader &readLink, path::Style style) {
    ShareLinkRead out;
    // 1. Lexically clean: the spelling foobar2000's items use (no trailing
    // slash), and the one the parent and name are cut from.
    out.linkPath = lexicalAbsolutePath(link, style);
    if (out.linkPath.empty() || !readLink) return out;  // Missing: nothing may be examined
    const std::string parent = parentDirectory(out.linkPath, style);
    if (parent.empty()) {  // a root
        out.status = ShareLinkStatus::NotLink;
        return out;
    }
    const std::string_view name = path::fileName(out.linkPath, style);

    // 2. The parent, resolved locally. Only a walk that finished leaves a
    // folder with no symlink in it, so that an lstat of the link below
    // examines exactly the folders the walk examined. A walk that stopped
    // at a missing folder keeps the rest as written, and lexical ".." in a
    // link's text could then name a folder never examined.
    ResolveEnd end = ResolveEnd::Complete;
    out.resolvedParent = resolveLocalPath(parent, mounts, readLink, style, nullptr, &end);
    switch (end) {
        case ResolveEnd::Complete: break;
        case ResolveEnd::Missing: return out;
        case ResolveEnd::Network:
            out.status = ShareLinkStatus::OnNetwork;
            return out;
        case ResolveEnd::Loop:
            out.status = ShareLinkStatus::Loop;
            return out;
    }

    // 3. The link itself must lie on a local filesystem by the mount table.
    const std::string path = pathInFolder(out.resolvedParent, name, style);
    if (!mayResolvePath(path, mounts, style)) {
        out.status = ShareLinkStatus::OnNetwork;
        return out;
    }

    // 4. One read of that path.
    std::string text;
    const LinkCheck check = readLink(path, text);
    if (check == LinkCheck::NotLink) {
        out.status = ShareLinkStatus::NotLink;
        return out;
    }
    if (check == LinkCheck::Missing || text.empty()) return out;

    // 5. The target, resolved locally: a chain is followed, ".." is taken
    // physically (the walk resolves it, so the text is not cleaned first),
    // and the walk stops where it enters a network mount. A target that
    // does not exist (an unmounted share's mount point) is still a Link.
    const std::string target = path::isAbsolute(text, style) ? text
                               : style == path::Style::Windows && (text[0] == '/' || text[0] == '\\')
                                   ? pathInFolder(path::root(out.resolvedParent, style), text, style)
                                   : pathInFolder(out.resolvedParent, text, style);
    ResolveEnd targetEnd = ResolveEnd::Complete;
    const std::string resolved = resolveLocalPath(target, mounts, readLink, style, nullptr, &targetEnd);
    if (targetEnd == ResolveEnd::Loop) {
        out.status = ShareLinkStatus::Loop;
        return out;
    }
    out.rawTarget = lexicalAbsolutePath(resolved, style);
    out.status = ShareLinkStatus::Link;
    return out;
}

const char *shareLinkStatusText(ShareLinkStatus status) {
    switch (status) {
        case ShareLinkStatus::Link: return "symlink";
        case ShareLinkStatus::NotLink: return "not a symlink";
        case ShareLinkStatus::Missing: return "missing";
        case ShareLinkStatus::OnNetwork: return "on a network volume";
        case ShareLinkStatus::Loop: return "a symlink loop";
    }
    return "";
}

std::vector<std::string> watchCandidates(const std::vector<std::string> &configured,
                                         const std::vector<std::string> &income,
                                         const std::vector<std::string> &rootPaths, path::Style style) {
    std::vector<std::string> out;
    std::unordered_set<std::string> seen;
    auto add = [&](const std::string &clean) {
        if (clean.empty() || clean == "/") return;
        if (seen.insert(clean).second) out.push_back(clean);
    };
    for (const std::string &p : configured) add(lexicalAbsolutePath(p, style));
    for (const std::string &p : income) add(lexicalAbsolutePath(p, style));
    for (const std::string &p : rootPaths) add(parentDirectory(lexicalAbsolutePath(p, style), style));
    return out;
}

WatchSet WatchSet::build(const std::vector<std::string> &candidates, const std::vector<MountEntry> &mounts,
                         const LinkReader &readLink, path::Style style) {
    WatchSet set;
    set.style_ = style;
    set.entries_.reserve(candidates.size());
    for (const std::string &candidate : candidates) {
        Entry e;
        e.original = lexicalAbsolutePath(candidate, style);
        if (e.original.empty() || e.original == "/") continue;
        e.fsPath = e.original;
        if (style == path::Style::Posix && readLink && mayResolvePath(e.original, mounts, style)) {
            e.fsPath = resolveLocalPath(e.original, mounts, readLink, style, &e.resolved);
        }
        if (e.fsPath == "/") continue;
        e.originalKey = keyFor(e.original, style);
        e.fsKey = keyFor(e.fsPath, style);
        if (e.originalKey.empty() || e.fsKey.empty()) continue;
        set.entries_.push_back(std::move(e));
    }

    // Top-level ancestors by key: shortest first, then drop whatever lies
    // under (or equals) a path already kept.
    std::vector<const Entry *> order;
    order.reserve(set.entries_.size());
    for (const Entry &e : set.entries_) order.push_back(&e);
    std::sort(order.begin(), order.end(), [](const Entry *a, const Entry *b) {
        if (a->fsKey.size() != b->fsKey.size()) return a->fsKey.size() < b->fsKey.size();
        return a->fsKey < b->fsKey;
    });
    std::vector<const Entry *> kept;
    for (const Entry *e : order) {
        bool covered = false;
        for (const Entry *k : kept) {
            if (isKeyUnder(e->fsKey, k->fsKey, false)) {
                covered = true;
                break;
            }
        }
        if (!covered) kept.push_back(e);
    }
    for (const Entry *e : kept) set.streamPaths_.push_back(e->fsPath);
    std::sort(set.streamPaths_.begin(), set.streamPaths_.end());
    return set;
}

bool WatchSet::mapEventDirectory(std::string_view directory, const MountAliases &aliases,
                                 std::vector<std::string> &keys) const {
    std::string eventKey;
    if (normalizePath(directory, eventKey, style_) != PathStatus::Ok) return false;
    bool matched = false;
    std::string translated;
    std::string buffer;
    for (const Entry &e : entries_) {
        if (!isKeyUnder(eventKey, e.fsKey, true)) continue;
        matched = true;
        // Neither key is "/" (build() skips it), and in the Windows style they
        // are the same key, so the rest fits.
        translated = e.originalKey;
        translated.append(eventKey, e.fsKey.size(), std::string::npos);
        std::string key;
        if (normalizePath(translated, key, style_) != PathStatus::Ok) continue;
        std::string aliased(aliases.rewrite(key, buffer));
        if (std::find(keys.begin(), keys.end(), aliased) == keys.end()) keys.push_back(std::move(aliased));
    }
    return matched;
}

JL_COMPONENT_END
