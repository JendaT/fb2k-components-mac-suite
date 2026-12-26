//
//  IntakeTagChoicesFiles.mm
//  foo_jl_intake
//
//  See IntakeTagChoicesFiles.h.
//

#include "IntakeTagChoicesFiles.h"

#include "intake/IntakeTagFlowRules.h"

#include <cerrno>
#include <cstring>
#include <dirent.h>
#include <fcntl.h>
#include <sys/stat.h>
#include <unistd.h>

namespace intake JL_HIDDEN {

namespace {

std::string joinPath(const std::string &dir, const std::string &name) {
    if (dir.empty()) return name;
    return dir.back() == '/' ? dir + name : dir + "/" + name;
}

} // anonymous namespace

bool writeTagChoicesFile(const std::string &dir, const std::string &name, const std::string &json, std::string &error) {
    if (!isTagChoicesFileName(name)) {
        error = "not a choices file name: " + name;
        return false;
    }
    struct stat st;
    if (!dir.empty() && lstat(dir.c_str(), &st) != 0 && errno == ENOENT) {
        if (mkdir(dir.c_str(), 0700) != 0 && errno != EEXIST) {
            error = "cannot create " + dir + ": " + strerror(errno);
            return false;
        }
    }
    const std::string path = joinPath(dir, name);
    ::unlink(path.c_str());
    int fd = ::open(path.c_str(), O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC | O_NOFOLLOW, 0600);
    if (fd < 0) {
        error = "cannot create " + path + ": " + strerror(errno);
        return false;
    }
    size_t done = 0;
    while (done < json.size()) {
        const ssize_t n = ::write(fd, json.data() + done, json.size() - done);
        if (n > 0) {
            done += (size_t)n;
        } else if (n < 0 && errno != EINTR) {
            error = "cannot write " + path + ": " + strerror(errno);
            ::close(fd);
            ::unlink(path.c_str());
            return false;
        }
    }
    ::close(fd);
    return true;
}

size_t sweepTagChoicesFiles(const std::string &dir) {
    DIR *d = opendir(dir.c_str());
    if (!d) return 0;
    size_t n = 0;
    while (struct dirent *entry = readdir(d)) {
        if (!isTagChoicesFileName(entry->d_name)) continue;
        const std::string path = joinPath(dir, entry->d_name);
        struct stat st;
        if (lstat(path.c_str(), &st) == 0 && S_ISREG(st.st_mode) && ::unlink(path.c_str()) == 0) n++;
    }
    closedir(d);
    return n;
}

} // namespace intake
