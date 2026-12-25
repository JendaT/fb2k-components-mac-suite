//
//  MacDisk.mm
//  foo_plorg_mac
//

#include "MacDisk.h"

#include "Services.h"

#include <fcntl.h>
#include <sys/stat.h>
#include <unistd.h>

#include <algorithm>
#include <cerrno>
#include <cstdio>
#include <cstring>

namespace plorg_link JL_HIDDEN {

namespace {

const size_t kWriteChunk = 16 * 1024 * 1024;

jl::Error failure(const std::string &path) {
    jl::ErrorKind kind = jl::ErrorKind::Failed;
    switch (errno) {
        case ENOENT: case ENOTDIR: kind = jl::ErrorKind::NotFound; break;
        case EACCES: case EPERM: case EROFS: kind = jl::ErrorKind::Denied; break;
        case EEXIST: kind = jl::ErrorKind::Exists; break;
        case ENOSPC: case EDQUOT: kind = jl::ErrorKind::NoSpace; break;
        default: break;
    }
    return {kind, errno, path + ": " + strerror(errno)};
}

std::string stampOf(const struct stat &st) {
    auto ns = [](const struct timespec &t) {
        return std::to_string((long long)t.tv_sec * 1000000000LL + (long long)t.tv_nsec);
    };
    return std::to_string((long long)st.st_dev) + ":" + std::to_string((unsigned long long)st.st_ino) + ":" +
           std::to_string((long long)st.st_size) + ":" + ns(st.st_mtimespec) + ":" + ns(st.st_birthtimespec);
}

// To the disk itself, not just to the drive's cache. Not every file system has
// F_FULLFSYNC.
bool flushed(int fd) {
    return fcntl(fd, F_FULLFSYNC) == 0 || fsync(fd) == 0;
}

bool writeAll(int fd, jl::ByteView data) {
    size_t done = 0;
    while (done < data.size()) {
        ssize_t n = write(fd, data.data() + done, std::min(kWriteChunk, data.size() - done));
        if (n < 0 && errno == EINTR) continue;
        if (n <= 0) {
            if (n == 0) errno = EIO;
            return false;
        }
        done += (size_t)n;
    }
    return true;
}

class MacNewFile final : public PlorgDisk::NewFile {
public:
    MacNewFile(int fd, std::string path, mode_t mode) : _fd(fd), _path(std::move(path)), _mode(mode) {}
    ~MacNewFile() override { if (_fd >= 0) close(_fd); }

    jl::Result<std::string> write(jl::ByteView data) override {
        struct stat st;
        if (!writeAll(_fd, data) || fchmod(_fd, _mode) != 0 || !flushed(_fd) || fstat(_fd, &st) != 0) return failure(_path);
        if ((uint64_t)st.st_size != data.size()) {
            errno = EIO;
            return failure(_path);
        }
        const int fd = _fd;
        _fd = -1;
        if (close(fd) != 0) return failure(_path);  // a share may report a failed write only here
        return stampOf(st);
    }

private:
    int _fd;
    const std::string _path;
    const mode_t _mode;
};

class MacDisk final : public PlorgDisk {
public:
    std::string stamp(const std::string &path) override {
        struct stat st;
        return stat(path.c_str(), &st) == 0 ? stampOf(st) : std::string();
    }

    jl::Result<std::unique_ptr<NewFile>> create(const std::string &path, const std::string &permissionsOf) override {
        struct stat st;
        if (stat(permissionsOf.c_str(), &st) != 0) return failure(permissionsOf);
        const int fd = open(path.c_str(), O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0600);
        if (fd < 0) return failure(path);
        return std::unique_ptr<NewFile>(new MacNewFile(fd, path, st.st_mode & 07777));
    }

    jl::Status replace(const std::string &from, const std::string &to) override {
        if (rename(from.c_str(), to.c_str()) != 0) return failure(from);
        return std::monostate{};
    }

    jl::Status flush(const std::string &path) override {
        const int fd = open(path.c_str(), O_RDONLY | O_CLOEXEC);
        if (fd < 0) return failure(path);
        const bool ok = flushed(fd);
        const jl::Error error = failure(path);
        close(fd);
        if (!ok) return error;
        return std::monostate{};
    }
};

} // namespace

// Never destroyed, both: work on a background queue may outlast the statics at
// quit.
jl::Files &macFiles() {
    static jl::Files &files = *(new std::shared_ptr<jl::Files>(jl::makeFiles()))->get();
    return files;
}

PlorgDisk &macDisk() {
    static MacDisk &disk = *new MacDisk;
    return disk;
}

} // namespace plorg_link
