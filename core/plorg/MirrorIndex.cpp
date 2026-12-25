//
//  MirrorIndex.cpp
//  foo_plorg
//
//  Pure logic behind %plorg_mirror_status%. See MirrorIndex.h.
//

#include "plorg/MirrorIndex.h"

#include "common/Codec.h"
#include "plorg/Folding.h"

#include <algorithm>
#include <cstring>

JL_COMPONENT_BEGIN(plorg)

namespace {

const char kFileScheme[] = "file://";
const size_t kFileSchemeLen = sizeof(kFileScheme) - 1;

bool isSpace(char c) {
    return c == ' ' || c == '\t' || c == '\n' || c == '\r';
}

std::string trimmed(const std::string &s) {
    size_t b = 0, e = s.size();
    while (b < e && isSpace(s[b])) b++;
    while (e > b && isSpace(s[e - 1])) e--;
    return s.substr(b, e - b);
}

const char *separators(path::Style style) {
    return style == path::Style::Windows ? "\\/" : "/";
}

// Splits on separators, dropping empty components.
std::vector<std::string> components(const std::string &path, path::Style style = path::Style::Posix) {
    std::vector<std::string> out;
    size_t i = 0;
    while (i <= path.size()) {
        size_t j = path.find_first_of(separators(style), i);
        if (j == std::string::npos) j = path.size();
        if (j > i) out.push_back(path.substr(i, j - i));
        i = j + 1;
    }
    return out;
}

// Lexical "." / ".." resolution of an absolute path. "" unless absolute and
// not the root itself.
std::string lexicalAbsolute(const std::string &path) {
    if (path.empty() || path[0] != '/') return "";
    std::vector<std::string> stack;
    for (const std::string &c : components(path)) {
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

// The folder without "." and "..", "" if no files can map onto the SSD from it.
std::string usableFolder(const std::string &folder, path::Style style) {
    if (style == path::Style::Posix) return lexicalAbsolute(folder);
    const std::string root = path::root(folder, style);
    if (root.empty()) return "";
    if (root.starts_with("\\\\")) {
        if (root[2] == '?' || root[2] == '.') return "";              // foobar2000 has no such locations
        if (std::count(root.begin(), root.end(), '\\') < 4) return "";  // a server without a share
    }
    return path::normalize(folder, style);
}

// Windows takes "..." and ".. " for dots as well, and ':' starts a drive or a stream.
bool leavesFolderOnWindows(const std::string &name) {
    return name.find_first_not_of(". ") == std::string::npos || name.find(':') != std::string::npos;
}

// Bytes up to and with the separator number `count`, 0 if there are fewer.
size_t headLength(std::string_view path, std::ptrdiff_t count) {
    for (size_t i = 0; i < path.size(); i++) {
        if (path[i] == '\\' && --count == 0) return i + 1;
    }
    return 0;
}

} // namespace

std::string normalizeFolderSetting(const std::string &setting, const std::string &home, path::Style style) {
    std::string s = trimmed(setting);
    if (s.empty()) return "";
    if (s[0] == '~') {
        if (s.size() > 1 && !strchr(separators(style), s[1])) return "";  // ~user is not supported
        if (!path::isAbsolute(home, style)) return "";
        s = style == path::Style::Posix ? home + s.substr(1) : path::join(home, s.substr(1), style);
    }
    return usableFolder(s, style);
}

bool makePrefix(const std::string &absoluteFolder, MirrorPrefix &out, path::Style style) {
    std::string folder = usableFolder(absoluteFolder, style);
    if (folder.empty()) return false;

    MirrorPrefix p;
    if (style == path::Style::Windows) {
        p.raw = kFileScheme + folder;
        if (p.raw.back() != '\\') p.raw += '\\';  // a drive or share has it already
        p.folded = foldPath(p.raw);
        out = std::move(p);
        return true;
    }
    p.raw = std::string(kFileScheme) + folder + "/";
    p.ascii = isASCII(p.raw);
    if (p.ascii) {
        p.nfc = p.raw;
        p.byteHeadLen = p.raw.size();
    } else {
        p.nfc = composedPath(p.raw);
        // Bytes up to the last '/' before the first non-ASCII byte cannot
        // change under normalization ('/' never composes), so a path must
        // match them exactly.
        size_t firstHigh = 0;
        while (firstHigh < p.raw.size() && (unsigned char)p.raw[firstHigh] < 0x80) firstHigh++;
        size_t slash = p.raw.rfind('/', firstHigh);
        p.byteHeadLen = (slash == std::string::npos) ? 0 : slash + 1;
    }
    out = std::move(p);
    return true;
}

std::string resolveLinkTarget(const std::string &linkPath, const std::string &target, path::Style style) {
    if (target.empty()) return "";
    if (style == path::Style::Windows) {
        if (path::isAbsolute(target, style)) return usableFolder(target, style);
        // "\x" and "C:x" depend on the current drive or folder.
        if (strchr(separators(style), target[0]) || target.find(':') != std::string::npos) return "";
        return usableFolder(path::join(path::parent(linkPath, style), target, style), style);
    }
    if (target[0] == '/') return lexicalAbsolute(target);
    size_t slash = linkPath.rfind('/');
    if (slash == std::string::npos) return "";
    return lexicalAbsolute(linkPath.substr(0, slash + 1) + target);
}

bool pathIsAtOrBelow(const std::string &path, const std::string &mountPath, path::Style style) {
    if (style == path::Style::Windows) return path::isWithin(foldPath(path), foldPath(mountPath), style);
    std::string mount = mountPath;
    while (!mount.empty() && mount.back() == '/') mount.pop_back();
    if (mount.empty()) return !path.empty() && path[0] == '/';  // "/" contains everything
    if (path.size() < mount.size()) return false;
    if (path.compare(0, mount.size(), mount) != 0) return false;
    return path.size() == mount.size() || path[mount.size()] == '/';
}

bool normalizeSubfolder(const std::string &setting, std::string &out, path::Style style) {
    const bool windows = style == path::Style::Windows;
    std::string s = trimmed(setting);
    if (!s.empty() && strchr(separators(style), s[0])) return false;
    std::string result;
    for (const std::string &c : components(s, style)) {
        if (c == ".") continue;
        if (c == ".." || (windows && leavesFolderOnWindows(c))) return false;
        if (!result.empty()) result += windows ? '\\' : '/';
        result += c;
    }
    out = result;
    return true;
}

uint64_t keyForRelativePath(const char *rel, size_t len) {
    const std::string folded = foldPath({rel, len});
    Fnv1a64 hash;
    hash.add(ByteView(reinterpret_cast<const uint8_t *>(folded.data()), folded.size()));
    return hash.state;
}

bool keyForTrackPath(const char *path, size_t len,
                     const std::vector<MirrorPrefix> &prefixes, uint64_t &outKey) {
    if (!path || len <= kFileSchemeLen || memcmp(path, kFileScheme, kFileSchemeLen) != 0) {
        return false;
    }
    for (const MirrorPrefix &p : prefixes) {
        if (!p.folded.empty()) {
            // Folding can change lengths, but never a separator.
            const size_t head = headLength({path, len}, std::count(p.raw.begin(), p.raw.end(), '\\'));
            if (head > 0 && len > head && foldPath({path, head}) == p.folded) {
                outKey = keyForRelativePath(path + head, len - head);
                return true;
            }
            continue;
        }
        if (p.ascii) {
            size_t n = p.raw.size();
            if (len > n && memcmp(path, p.raw.data(), n) == 0) {
                outKey = keyForRelativePath(path + n, len - n);
                return true;
            }
            continue;
        }
        if (len < p.byteHeadLen || memcmp(path, p.raw.data(), p.byteHeadLen) != 0) continue;
        std::string norm = composedPath({path, len});
        size_t n = p.nfc.size();
        if (norm.size() > n && memcmp(norm.data(), p.nfc.data(), n) == 0) {
            outKey = keyForRelativePath(norm.data() + n, norm.size() - n);
            return true;
        }
    }
    return false;
}

bool isExcludedDirName(const char *name) {
    static const char *const kDirs[] = {
        "@eaDir", "#recycle", ".Spotlight-V100", ".fseventsd", ".Trashes",
    };
    for (const char *d : kDirs) {
        if (strcmp(name, d) == 0) return true;
    }
    return false;
}

bool isExcludedFileName(const char *name) {
    return strcmp(name, ".DS_Store") == 0 || strncmp(name, "._", 2) == 0;
}

MirrorValue mirrorValueForPath(const MirrorSnapshot *snap, const char *path, size_t len) {
    if (!snap || snap->state == MirrorState::Off || snap->state == MirrorState::ScanFailed ||
        snap->prefixes.empty()) {
        return MirrorValue::None;
    }
    uint64_t key = 0;
    if (!keyForTrackPath(path, len, snap->prefixes, key)) return MirrorValue::None;
    switch (snap->state) {
        case MirrorState::NotConnected:
            return MirrorValue::NotConnected;
        case MirrorState::Indexing:
            return MirrorValue::Indexing;
        case MirrorState::Ready:
            if (!snap->index) return MirrorValue::Indexing;
            return std::binary_search(snap->index->begin(), snap->index->end(), key)
                ? MirrorValue::OnSSD : MirrorValue::NotOnSSD;
        case MirrorState::Off:
        case MirrorState::ScanFailed:
            break;
    }
    return MirrorValue::None;
}

const char *mirrorValueText(MirrorValue value) {
    switch (value) {
        case MirrorValue::OnSSD: return "on SSD";
        case MirrorValue::NotOnSSD: return "not on SSD";
        case MirrorValue::NotConnected: return "SSD not connected";
        case MirrorValue::Indexing: return "SSD indexing";
        case MirrorValue::None: break;
    }
    return nullptr;
}

bool mirrorSnapshotsEquivalent(const MirrorSnapshot *a, const MirrorSnapshot *b) {
    auto inert = [](const MirrorSnapshot *s) {
        return !s || s->state == MirrorState::Off || s->state == MirrorState::ScanFailed ||
               s->prefixes.empty();
    };
    bool inertA = inert(a), inertB = inert(b);
    if (inertA || inertB) return inertA && inertB;
    if (a->state != b->state) return false;
    if (a->prefixes.size() != b->prefixes.size()) return false;
    for (size_t i = 0; i < a->prefixes.size(); i++) {
        if (a->prefixes[i].raw != b->prefixes[i].raw) return false;
    }
    if (a->state != MirrorState::Ready) return true;
    if (a->index == b->index) return true;
    if (!a->index || !b->index) return false;
    return *a->index == *b->index;
}

JL_COMPONENT_END
