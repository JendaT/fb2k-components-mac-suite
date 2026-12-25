//
//  TraktorCollectionFile.mm
//  foo_plorg_mac
//
//  Finding and replacing Traktor's collection.nml. See TraktorCollectionFile.h.
//

#include "TraktorCollectionFile.h"

#include <copyfile.h>
#include <dirent.h>
#include <fcntl.h>
#include <sys/stat.h>
#include <unistd.h>

#include <algorithm>
#include <cerrno>
#include <climits>
#include <cstdio>
#include <cstdlib>
#include <cstring>

namespace plorg_link JL_HIDDEN {

namespace {

const char kCollectionName[] = "collection.nml";
const char kTempSuffix[] = ".plorg-tmp";
const char kEndTag[] = "</NML>";
const size_t kWriteChunk = 16 * 1024 * 1024;
const int64_t kDay = 24 * 60 * 60;

std::string errnoText(const std::string &what) {
    return what + ": " + strerror(errno);
}

std::string stampOf(const struct stat &st) {
    auto ns = [](const struct timespec &t) {
        return std::to_string((long long)t.tv_sec * 1000000000LL + (long long)t.tv_nsec);
    };
    return std::to_string((long long)st.st_dev) + ":" + std::to_string((unsigned long long)st.st_ino) + ":" +
           std::to_string((long long)st.st_size) + ":" + ns(st.st_mtimespec) + ":" + ns(st.st_birthtimespec);
}

bool endsWithEndTag(const char *tail, size_t len) {
    while (len > 0 && (tail[len - 1] == '\n' || tail[len - 1] == '\r' || tail[len - 1] == ' ')) len--;
    const size_t n = sizeof(kEndTag) - 1;
    return len >= n && memcmp(tail + len - n, kEndTag, n) == 0;
}

// "Traktor 4.5.1" -> {4, 5, 1}; false for any other name.
bool traktorVersion(const std::string &name, std::vector<int> &out) {
    static const char kStart[] = "Traktor ";
    const size_t n = sizeof(kStart) - 1;
    if (name.size() <= n || name.compare(0, n, kStart) != 0) return false;
    out.clear();
    size_t i = n;
    for (;;) {
        size_t start = i;
        int value = 0;
        while (i < name.size() && name[i] >= '0' && name[i] <= '9') {
            if (i - start >= 8) return false;
            value = value * 10 + (name[i++] - '0');
        }
        if (i == start) return false;
        out.push_back(value);
        if (i == name.size()) break;
        if (name[i++] != '.') return false;
    }
    while (!out.empty() && out.back() == 0) out.pop_back();  // 4.0 is 4
    return true;
}

bool makeFolders(const std::string &path) {
    for (size_t slash = path.find('/', 1);; slash = path.find('/', slash + 1)) {
        std::string part = slash == std::string::npos ? path : path.substr(0, slash);
        if (mkdir(part.c_str(), 0755) != 0 && errno != EEXIST) {
            // "/" and folders above that may not be written still exist.
            struct stat st;
            if (stat(part.c_str(), &st) != 0 || !S_ISDIR(st.st_mode)) return false;
        }
        if (slash == std::string::npos) break;
    }
    struct stat st;
    return stat(path.c_str(), &st) == 0 && S_ISDIR(st.st_mode);
}

// To the disk itself, not just to the drive's cache.
bool flush(int fd) {
    return fcntl(fd, F_FULLFSYNC) == 0 || fsync(fd) == 0;
}

// Removes the file unless told to keep it.
class TempFile {
public:
    explicit TempFile(std::string path) : _path(std::move(path)) {}
    ~TempFile() { if (_remove) unlink(_path.c_str()); }
    void arm() { _remove = true; }
    void keep() { _remove = false; }
    const char *path() const { return _path.c_str(); }

private:
    std::string _path;
    bool _remove = false;
};

// Copies the collection to backupDir and moves the older backups along.
bool backUp(const std::string &path, off_t size, const std::string &backupDir, int64_t now, std::string &err) {
    if (backupDir.empty() || backupDir[0] != '/' || !makeFolders(backupDir)) {
        err = "cannot create the backup folder";
        return false;
    }
    const std::string base = backupDir + "/" + kCollectionName;
    const std::string bak = base + ".bak", bak2 = base + ".bak2";

    TempFile copy(base + ".new");
    unlink(copy.path());  // left over from a crash
    if (copyfile(path.c_str(), copy.path(), nullptr, COPYFILE_CLONE) != 0) {
        err = errnoText("cannot back up the collection");
        copy.arm();
        return false;
    }
    copy.arm();

    // The backup's date says when it was made: the rotation goes by it.
    struct timespec times[2];
    times[0].tv_sec = times[1].tv_sec = (time_t)now;
    times[0].tv_nsec = times[1].tv_nsec = 0;
    int fd = open(copy.path(), O_RDONLY | O_CLOEXEC);
    struct stat st;
    bool ok = fd >= 0 && fstat(fd, &st) == 0 && st.st_size == size && flush(fd) && futimens(fd, times) == 0;
    if (fd >= 0) close(fd);
    if (!ok) {
        err = "the backup of the collection is not complete";
        return false;
    }

    struct stat older;
    bool keepOlder = stat(bak2.c_str(), &older) == 0 && now - (int64_t)older.st_mtimespec.tv_sec <= kDay;
    if (!keepOlder && rename(bak.c_str(), bak2.c_str()) != 0 && errno != ENOENT) {
        err = errnoText("cannot keep the older backup");
        return false;
    }
    if (rename(copy.path(), bak.c_str()) != 0) {
        err = errnoText("cannot keep the backup");
        return false;
    }
    copy.keep();
    return true;
}

bool writeAll(int fd, const char *data, size_t size) {
    size_t done = 0;
    while (done < size) {
        ssize_t n = write(fd, data + done, std::min(kWriteChunk, size - done));
        if (n < 0 && errno == EINTR) continue;
        if (n <= 0) return false;
        done += (size_t)n;
    }
    return true;
}

} // namespace

std::string fileStamp(const std::string &path) {
    struct stat st;
    return stat(path.c_str(), &st) == 0 ? stampOf(st) : std::string();
}

bool fileLooksComplete(const std::string &path) {
    int fd = open(path.c_str(), O_RDONLY | O_CLOEXEC);
    if (fd < 0) return false;
    struct stat st;
    char tail[64];
    ssize_t n = -1;
    if (fstat(fd, &st) == 0 && S_ISREG(st.st_mode)) {
        off_t from = st.st_size > (off_t)sizeof(tail) ? st.st_size - (off_t)sizeof(tail) : 0;
        n = pread(fd, tail, sizeof(tail), from);
    }
    close(fd);
    return n > 0 && endsWithEndTag(tail, (size_t)n);
}

std::vector<std::string> findCollections(const std::string &documentsFolder) {
    const std::string base = documentsFolder + "/Native Instruments";
    std::vector<std::pair<std::vector<int>, std::string>> found;
    if (DIR *dir = opendir(base.c_str())) {
        while (struct dirent *e = readdir(dir)) {
            std::vector<int> version;
            if (!traktorVersion(e->d_name, version)) continue;
            std::string path = base + "/" + e->d_name + "/" + kCollectionName;
            struct stat st;
            if (stat(path.c_str(), &st) == 0 && S_ISREG(st.st_mode)) found.emplace_back(version, path);
        }
        closedir(dir);
    }
    std::sort(found.begin(), found.end());
    std::vector<std::string> out;
    for (auto it = found.rbegin(); it != found.rend(); ++it) out.push_back(it->second);
    return out;
}

bool swapCollection(const SwapRequest &request, std::string &writtenStamp, std::string &err) {
    if (!request.traktorRunning || !request.now || !request.freeBytes) {
        err = "the collection cannot be checked";
        return false;
    }
    const NmlBytes *bytes = request.bytes.get();
    if (!bytes || !endsWithEndTag(bytes->data(), bytes->size())) {
        err = "there is nothing complete to write";
        return false;
    }
    // A link is followed: the rename must replace the file, not the link.
    char resolved[PATH_MAX];
    if (request.expectedStamp.empty() || !realpath(request.path.c_str(), resolved)) {
        err = "the collection is missing";
        return false;
    }
    const std::string path = resolved;
    struct stat original;
    if (stat(path.c_str(), &original) != 0 || !S_ISREG(original.st_mode)) {
        err = "the collection is missing";
        return false;
    }
    const uint64_t needed = 3 * std::max<uint64_t>((uint64_t)original.st_size, bytes->size());

    // `written`: bytes this swap has put on the disk already.
    auto check = [&](uint64_t written) -> bool {
        if (request.freeBytes() + written < needed) {
            err = "there is not enough free disk space";
            return false;
        }
        if (request.traktorRunning()) {
            err = "Traktor is running";
            return false;
        }
        if (fileStamp(path) != request.expectedStamp) {
            err = "the collection changed in the meantime";
            return false;
        }
        return true;
    };

    TempFile temp(path + kTempSuffix);
    unlink(temp.path());  // left over from a crash
    if (!check(0)) return false;
    if (!backUp(path, original.st_size, request.backupDir, request.now(), err)) return false;

    int fd = open(temp.path(), O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0600);
    if (fd < 0) {
        err = errnoText("cannot write next to the collection");
        return false;
    }
    temp.arm();
    struct stat written;
    bool ok = writeAll(fd, bytes->data(), bytes->size()) && fchmod(fd, original.st_mode & 07777) == 0 &&
              flush(fd) && fstat(fd, &written) == 0 && (uint64_t)written.st_size == bytes->size();
    if (!ok) err = errnoText("cannot write the new collection");
    if (close(fd) != 0 && ok) {
        err = errnoText("cannot write the new collection");
        ok = false;
    }
    if (!ok) return false;

    if (!check(bytes->size())) return false;
    if (rename(temp.path(), path.c_str()) != 0) {
        err = errnoText("cannot replace the collection");
        return false;
    }
    temp.keep();

    // A rename changes neither the dates nor the inode, so this is the stamp
    // of what was written even if something touches the file right after.
    writtenStamp = stampOf(written);

    // Best effort: the new name is on the disk as well.
    int folder = open(path.substr(0, path.rfind('/') + 1).c_str(), O_RDONLY | O_DIRECTORY | O_CLOEXEC);
    if (folder >= 0) {
        flush(folder);
        close(folder);
    }
    return true;
}

} // namespace plorg_link
