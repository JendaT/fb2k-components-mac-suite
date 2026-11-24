//
//  MirrorIndex.mm
//  foo_plorg_mac
//
//  Pure logic behind %plorg_mirror_status%. See MirrorIndex.h.
//

#include "MirrorIndex.h"

#include <CoreFoundation/CoreFoundation.h>

#include <fcntl.h>
#include <fts.h>
#include <sys/stat.h>
#include <unistd.h>

#include <algorithm>
#include <cerrno>
#include <cstring>

namespace plorg_mirror {

namespace {

const char kFileScheme[] = "file://";
const size_t kFileSchemeLen = sizeof(kFileScheme) - 1;
const size_t kCancelCheckInterval = 1000;

const uint64_t kFnvOffset = 14695981039346656037ULL;
const uint64_t kFnvPrime = 1099511628211ULL;

inline uint64_t fnvStep(uint64_t h, unsigned char c) {
    h ^= c;
    h *= kFnvPrime;
    return h;
}

uint64_t fnvASCIILower(const char *bytes, size_t len) {
    uint64_t h = kFnvOffset;
    for (size_t i = 0; i < len; i++) {
        unsigned char c = (unsigned char)bytes[i];
        if (c >= 'A' && c <= 'Z') c = (unsigned char)(c + ('a' - 'A'));
        h = fnvStep(h, c);
    }
    return h;
}

uint64_t fnvBytes(const char *bytes, size_t len) {
    uint64_t h = kFnvOffset;
    for (size_t i = 0; i < len; i++) h = fnvStep(h, (unsigned char)bytes[i]);
    return h;
}

bool isASCII(const char *bytes, size_t len) {
    for (size_t i = 0; i < len; i++) {
        if ((unsigned char)bytes[i] >= 0x80) return false;
    }
    return true;
}

// Calls body(utf8, len) with the UTF-8 bytes of s, from a stack buffer when
// they fit.
template <typename Body>
auto withUTF8(CFStringRef s, Body body) -> decltype(body((const char *)nullptr, (size_t)0)) {
    CFIndex chars = CFStringGetLength(s);
    CFRange range = CFRangeMake(0, chars);
    char stackBuf[1024];
    CFIndex used = 0;
    CFIndex converted = CFStringGetBytes(s, range, kCFStringEncodingUTF8, 0, false,
                                         (UInt8 *)stackBuf, sizeof(stackBuf), &used);
    if (converted == chars) return body(stackBuf, (size_t)used);
    CFStringGetBytes(s, range, kCFStringEncodingUTF8, 0, false, nullptr, 0, &used);
    std::string big((size_t)used, '\0');
    CFStringGetBytes(s, range, kCFStringEncodingUTF8, 0, false, (UInt8 *)&big[0], used, &used);
    return body(big.data(), (size_t)used);
}

// NFC form of UTF-8 bytes; the bytes unchanged when they are not valid UTF-8.
std::string nfcUTF8(const char *bytes, size_t len) {
    if (isASCII(bytes, len)) return std::string(bytes, len);
    CFStringRef s = CFStringCreateWithBytes(kCFAllocatorDefault, (const UInt8 *)bytes,
                                            (CFIndex)len, kCFStringEncodingUTF8, false);
    if (!s) return std::string(bytes, len);
    CFMutableStringRef m = CFStringCreateMutableCopy(kCFAllocatorDefault, 0, s);
    CFRelease(s);
    if (!m) return std::string(bytes, len);
    CFStringNormalize(m, kCFStringNormalizationFormC);
    std::string out = withUTF8(m, [](const char *p, size_t n) { return std::string(p, n); });
    CFRelease(m);
    return out;
}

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

std::string describeFtsError(const FTSENT *e, size_t rootLen) {
    size_t pathLen = (size_t)e->fts_pathlen;
    const char *rel = (pathLen > rootLen + 1) ? e->fts_path + rootLen + 1 : ".";
    return std::string("cannot read ") + rel + ": " + strerror(e->fts_errno);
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
    p.ascii = isASCII(p.raw.data(), p.raw.size());
    if (p.ascii) {
        p.nfc = p.raw;
        p.byteHeadLen = p.raw.size();
    } else {
        p.nfc = nfcUTF8(p.raw.data(), p.raw.size());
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
    if (isASCII(rel, len)) return fnvASCIILower(rel, len);

    CFStringRef s = CFStringCreateWithBytes(kCFAllocatorDefault, (const UInt8 *)rel,
                                            (CFIndex)len, kCFStringEncodingUTF8, false);
    if (!s) return fnvASCIILower(rel, len);  // not UTF-8: raw bytes, both sides alike
    CFMutableStringRef m = CFStringCreateMutableCopy(kCFAllocatorDefault, 0, s);
    CFRelease(s);
    if (!m) return fnvASCIILower(rel, len);
    // Decompose, fold case, compose: NFD and NFC input meet in one form.
    CFStringNormalize(m, kCFStringNormalizationFormD);
    CFStringFold(m, kCFCompareCaseInsensitive, nullptr);
    CFStringNormalize(m, kCFStringNormalizationFormC);
    uint64_t h = withUTF8(m, [](const char *p, size_t n) { return fnvBytes(p, n); });
    CFRelease(m);
    return h;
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
        std::string norm = nfcUTF8(path, len);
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

bool isNetworkFsType(const char *fstypename) {
    static const char *const kTypes[] = {"smbfs", "nfs", "afpfs", "webdav"};
    for (const char *t : kTypes) {
        if (strcmp(fstypename, t) == 0) return true;
    }
    return false;
}

WalkResult walkMirrorTree(const std::string &root, const RootCheck &check,
                          const std::atomic<bool> *cancel) {
    WalkResult r;
    std::string rootPath = root;
    while (rootPath.size() > 1 && rootPath.back() == '/') rootPath.pop_back();
    if (rootPath.empty() || rootPath[0] != '/' || rootPath == "/") {
        r.error = "invalid SSD folder";
        return r;
    }
    if (cancel && cancel->load()) {
        r.error = "cancelled";
        return r;
    }

    int fd = open(rootPath.c_str(), O_RDONLY | O_DIRECTORY | O_CLOEXEC);
    if (fd < 0) {
        int err = errno;
        r.rootMissing = (err == ENOENT || err == ENOTDIR);
        r.error = std::string("cannot open the SSD folder: ") + strerror(err);
        return r;
    }

    auto verifyRoot = [&](const char *when) -> bool {
        struct statfs sfs;
        if (fstatfs(fd, &sfs) != 0) {
            r.error = std::string("cannot read the SSD volume ") + when + ": " + strerror(errno);
            return false;
        }
        if (!(sfs.f_flags & MNT_LOCAL) || isNetworkFsType(sfs.f_fstypename)) {
            r.error = "the SSD folder is not on a local disk";
            return false;
        }
        if (check) {
            std::string why = check(sfs);
            if (!why.empty()) {
                r.error = why;
                return false;
            }
        }
        return true;
    };

    struct stat rootStat;
    if (!verifyRoot("before the scan")) {
        close(fd);
        return r;
    }
    if (fstat(fd, &rootStat) != 0) {
        r.error = std::string("cannot read the SSD folder: ") + strerror(errno);
        close(fd);
        return r;
    }

    char *argv[] = {const_cast<char *>(rootPath.c_str()), nullptr};
    FTS *fts = fts_open(argv, FTS_PHYSICAL | FTS_XDEV | FTS_NOCHDIR, nullptr);
    if (!fts) {
        r.error = std::string("cannot walk the SSD folder: ") + strerror(errno);
        close(fd);
        return r;
    }

    const size_t rootLen = rootPath.size();
    std::vector<uint64_t> keys;
    size_t files = 0;
    size_t entries = 0;
    bool failed = false;

    auto addFile = [&](const FTSENT *e) {
        if (isExcludedFileName(e->fts_name)) return;
        size_t pathLen = (size_t)e->fts_pathlen;
        if (pathLen <= rootLen + 1) return;
        keys.push_back(keyForRelativePath(e->fts_path + rootLen + 1, pathLen - rootLen - 1));
        files++;
    };

    for (;;) {
        errno = 0;
        FTSENT *e = fts_read(fts);
        if (!e) {
            if (errno != 0) {
                r.error = std::string("cannot walk the SSD folder: ") + strerror(errno);
                failed = true;
            }
            break;
        }
        if (++entries % kCancelCheckInterval == 0 && cancel && cancel->load()) {
            r.error = "cancelled";
            failed = true;
            break;
        }
        switch (e->fts_info) {
            case FTS_D:
                if (e->fts_level == FTS_ROOTLEVEL) {
                    if (e->fts_statp->st_dev != rootStat.st_dev ||
                        e->fts_statp->st_ino != rootStat.st_ino) {
                        r.error = "the SSD folder changed during the scan";
                        failed = true;
                    }
                } else if (isExcludedDirName(e->fts_name)) {
                    fts_set(fts, e, FTS_SKIP);
                }
                break;
            case FTS_F:
                addFile(e);
                break;
            case FTS_NS:
                // Listed but not stat-able: the name is there, so count it.
                if (e->fts_level == FTS_ROOTLEVEL) {
                    r.error = describeFtsError(e, rootLen);
                    failed = true;
                } else {
                    addFile(e);
                }
                break;
            case FTS_DNR:
            case FTS_ERR:
                r.error = describeFtsError(e, rootLen);
                failed = true;
                break;
            default:  // FTS_DP, FTS_SL, FTS_SLNONE, FTS_DC, FTS_DEFAULT, FTS_DOT
                break;
        }
        if (failed) break;
    }
    fts_close(fts);

    if (!failed && !verifyRoot("after the scan")) failed = true;
    close(fd);
    if (failed) return r;

    std::sort(keys.begin(), keys.end());
    keys.erase(std::unique(keys.begin(), keys.end()), keys.end());
    r.keys = std::move(keys);
    r.fileCount = files;
    r.ok = true;
    return r;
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
