//
//  MirrorWalk.mm
//  foo_plorg_mac
//
//  Lists the files on the mirror SSD. See MirrorWalk.h.
//

#include "MirrorWalk.h"

#include "PlorgCore.h"
#include "plorg/MirrorIndex.h"

#include <fcntl.h>
#include <fts.h>
#include <sys/stat.h>
#include <unistd.h>

#include <algorithm>
#include <cerrno>
#include <cstring>

namespace plorg_mirror {

namespace {

const size_t kCancelCheckInterval = 1000;

std::string describeFtsError(const FTSENT *e, size_t rootLen) {
    size_t pathLen = (size_t)e->fts_pathlen;
    const char *rel = (pathLen > rootLen + 1) ? e->fts_path + rootLen + 1 : ".";
    return std::string("cannot read ") + rel + ": " + strerror(e->fts_errno);
}

} // namespace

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

} // namespace plorg_mirror
