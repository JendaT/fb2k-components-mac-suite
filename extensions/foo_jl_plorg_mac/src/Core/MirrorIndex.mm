//
//  MirrorIndex.mm
//  foo_plorg_mac
//
//  Pure logic behind %plorg_mirror_status%. See MirrorIndex.h.
//

#include "MirrorIndex.h"

#include "common/Codec.h"
#include "plorg/Folding.h"

#include <algorithm>
#include <cstring>

namespace plorg_mirror {

using namespace jl;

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

// Splits on '/', dropping empty components.
std::vector<std::string> components(const std::string &path) {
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

} // namespace

std::string normalizeFolderSetting(const std::string &setting, const std::string &home) {
    std::string s = trimmed(setting);
    if (s.empty()) return "";
    if (s[0] == '~') {
        if (s.size() > 1 && s[1] != '/') return "";  // ~user is not supported
        if (home.empty() || home[0] != '/') return "";
        s = home + s.substr(1);
    }
    return lexicalAbsolute(s);
}

bool makePrefix(const std::string &absoluteFolder, MirrorPrefix &out) {
    std::string folder = lexicalAbsolute(absoluteFolder);
    if (folder.empty()) return false;

    MirrorPrefix p;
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

std::string resolveLinkTarget(const std::string &linkPath, const std::string &target) {
    if (target.empty()) return "";
    if (target[0] == '/') return lexicalAbsolute(target);
    size_t slash = linkPath.rfind('/');
    if (slash == std::string::npos) return "";
    return lexicalAbsolute(linkPath.substr(0, slash + 1) + target);
}

bool pathIsAtOrBelow(const std::string &path, const std::string &mountPath) {
    std::string mount = mountPath;
    while (!mount.empty() && mount.back() == '/') mount.pop_back();
    if (mount.empty()) return !path.empty() && path[0] == '/';  // "/" contains everything
    if (path.size() < mount.size()) return false;
    if (path.compare(0, mount.size(), mount) != 0) return false;
    return path.size() == mount.size() || path[mount.size()] == '/';
}

bool normalizeSubfolder(const std::string &setting, std::string &out) {
    std::string s = trimmed(setting);
    if (!s.empty() && s[0] == '/') return false;
    std::string result;
    for (const std::string &c : components(s)) {
        if (c == ".") continue;
        if (c == "..") return false;
        if (!result.empty()) result += '/';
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

} // namespace plorg_mirror
