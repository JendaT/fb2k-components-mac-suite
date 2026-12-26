//
//  IntakeRunFiles.mm
//  foo_jl_intake
//

#include "IntakeRunFiles.h"

#include <cerrno>
#include <cstring>
#include <dirent.h>
#include <fcntl.h>
#include <sys/stat.h>
#include <unistd.h>

#include "Bridge.h"
#include "Services.h"

namespace intake JL_HIDDEN {

namespace {

bool isRegularFile(const std::string &path) {
    struct stat st;
    return lstat(path.c_str(), &st) == 0 && S_ISREG(st.st_mode);
}

bool removeIfRegular(const std::string &path) {
    return isRegularFile(path) && ::unlink(path.c_str()) == 0;
}

class PosixRunFileAccess final : public RunFileAccess {
public:
    bool list(const std::string &dir, std::vector<std::string> &names, std::string &error) override {
        names.clear();
        DIR *d = opendir(dir.c_str());
        if (!d) {
            if (errno == ENOENT) return true;
            error = strerror(errno);
            return false;
        }
        while (struct dirent *entry = readdir(d)) names.emplace_back(entry->d_name);
        closedir(d);
        return true;
    }

    bool exists(const std::string &path) override {
        struct stat st;
        return lstat(path.c_str(), &st) == 0;
    }

    bool isFile(const std::string &path) override { return isRegularFile(path); }

    bool read(const std::string &path, size_t cap, std::string &out, std::string &error) override {
        out.clear();
        int fd = ::open(path.c_str(), O_RDONLY | O_CLOEXEC | O_NOFOLLOW);
        if (fd < 0) {
            error = std::string("cannot open: ") + strerror(errno);
            return false;
        }
        struct stat st;
        if (fstat(fd, &st) != 0 || !S_ISREG(st.st_mode)) {
            error = "not a regular file";
            ::close(fd);
            return false;
        }
        if (st.st_size > 0 && (size_t)st.st_size > cap) {
            error = "larger than " + std::to_string(cap) + " bytes";
            ::close(fd);
            return false;
        }
        char buf[16384];
        for (;;) {
            ssize_t n = ::read(fd, buf, sizeof buf);
            if (n > 0) {
                if (out.size() + (size_t)n > cap) {
                    error = "larger than " + std::to_string(cap) + " bytes";
                    ::close(fd);
                    out.clear();
                    return false;
                }
                out.append(buf, (size_t)n);
            } else if (n == 0) {
                break;
            } else if (errno != EINTR) {
                error = std::string("cannot read: ") + strerror(errno);
                ::close(fd);
                out.clear();
                return false;
            }
        }
        ::close(fd);
        return true;
    }

    bool replace(const std::string &dir, const std::string &path, const std::string &tmp, const std::string &text,
                 std::string &error) override {
        struct stat dirStat;
        if (!dir.empty() && lstat(dir.c_str(), &dirStat) != 0 && errno == ENOENT) {
            @autoreleasepool {
                NSError *mkdirError = nil;
                if (![[NSFileManager defaultManager] createDirectoryAtPath:jl::ns(dir)
                                               withIntermediateDirectories:YES
                                                                attributes:@{NSFilePosixPermissions : @0700}
                                                                     error:&mkdirError]) {
                    error = "cannot create " + dir + ": " + jl::str(mkdirError.localizedDescription);
                    return false;
                }
            }
        }
        int fd = ::open(tmp.c_str(), O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC | O_NOFOLLOW, 0600);
        if (fd < 0 && errno == EEXIST && removeIfRegular(tmp)) {
            fd = ::open(tmp.c_str(), O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC | O_NOFOLLOW, 0600);
        }
        if (fd < 0) {
            error = "cannot create " + tmp + ": " + strerror(errno);
            return false;
        }
        size_t done = 0;
        while (done < text.size()) {
            ssize_t n = ::write(fd, text.data() + done, text.size() - done);
            if (n > 0) {
                done += (size_t)n;
            } else if (n < 0 && errno != EINTR) {
                error = "cannot write " + tmp + ": " + strerror(errno);
                ::close(fd);
                ::unlink(tmp.c_str());
                return false;
            }
        }
        if (fsync(fd) != 0) {
            error = "cannot sync " + tmp + ": " + strerror(errno);
            ::close(fd);
            ::unlink(tmp.c_str());
            return false;
        }
        ::close(fd);
        if (::rename(tmp.c_str(), path.c_str()) != 0) {
            error = "cannot rename " + tmp + ": " + strerror(errno);
            ::unlink(tmp.c_str());
            return false;
        }
        return true;
    }

    bool remove(const std::string &path) override { return removeIfRegular(path); }
};

} // anonymous namespace

RunFileAccess &posixRunFileAccess() {
    static PosixRunFileAccess access;
    return access;
}

std::string uniqueRunStem(const std::string &dir, std::chrono::system_clock::time_point now, const char *prefix) {
    return uniqueRunStem(posixRunFileAccess(), dir, std::chrono::floor<std::chrono::microseconds>(now),
                         *jl::makeCalendar(), prefix);
}

bool writeRunFile(const std::string &dir, const std::string &stem, const RunFile &file, std::string &error) {
    return writeRunFile(posixRunFileAccess(), dir, stem, file, error);
}

bool readRunOutput(const std::string &dir, const std::string &name, std::string &text, std::string &error) {
    return readRunOutput(posixRunFileAccess(), dir, name, text, error);
}

size_t deleteRunFiles(const std::string &dir, const std::string &stem) {
    return deleteRunFiles(posixRunFileAccess(), dir, stem);
}

LeftoverScan scanLeftoverRuns(const std::string &dir, const LivenessCheck &live, const OutputWriterLookup &writer) {
    return scanLeftoverRuns(posixRunFileAccess(), dir, live, writer);
}

RunFileStore runFilesOnDisk() {
    return runFileStore(posixRunFileAccess());
}

} // namespace intake
