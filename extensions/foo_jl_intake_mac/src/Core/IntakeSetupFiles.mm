//
//  IntakeSetupFiles.mm
//  foo_jl_intake
//
//  See IntakeSetupFiles.h.
//

#include "IntakeSetupFiles.h"

#include <dirent.h>
#include <fcntl.h>
#include <signal.h>
#include <sys/stat.h>
#include <unistd.h>

#include <algorithm>
#include <cerrno>
#include <cstring>

namespace intake JL_HIDDEN {

namespace {

// EPERM: alive, someone else's.
bool isAlive(std::int64_t pid) {
    return ::kill(static_cast<pid_t>(pid), 0) == 0 || errno != ESRCH;
}

} // anonymous namespace

DiskKind diskKindOf(const std::string &path) {
    struct stat st;
    if (stat(path.c_str(), &st) == 0) return S_ISDIR(st.st_mode) ? DiskKind::Folder : DiskKind::Other;
    return errno == ENOENT || errno == ENOTDIR ? DiskKind::Missing : DiskKind::Other;
}

TopLevelListing listTopLevelFolders(const std::string &root) {
    TopLevelListing listing;
    DIR *d = opendir(root.c_str());
    if (!d) {
        listing.error = strerror(errno);
        return listing;
    }
    listing.ok = true;
    while (struct dirent *entry = readdir(d)) {
        const std::string name = entry->d_name;
        if (isTopLevelNameSkipped(name)) continue;
        bool folder = entry->d_type == DT_DIR;
        if (entry->d_type == DT_UNKNOWN) {
            struct stat st;
            folder = lstat((root + "/" + name).c_str(), &st) == 0 && S_ISDIR(st.st_mode);
        }
        if (folder) listing.names.push_back(name);
    }
    closedir(d);
    std::sort(listing.names.begin(), listing.names.end());
    return listing;
}

bool writeSetupSpecFile(const std::string &dir, const std::string &name, const std::string &json,
                        std::string &error) {
    if (dir.empty() || dir[0] != '/') {
        error = "no output folder for the setup file";
        return false;
    }
    if (!isSetupSpecFileName(name)) {
        error = "not a setup file name: " + name;
        return false;
    }
    if (mkdir(dir.c_str(), 0700) != 0 && errno != EEXIST) {
        error = "cannot create " + dir + ": " + strerror(errno);
        return false;
    }
    const std::string path = dir + "/" + name;
    const int fd = open(path.c_str(), O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0600);
    if (fd < 0) {
        error = "cannot create " + path + ": " + strerror(errno);
        return false;
    }
    size_t written = 0;
    while (written < json.size()) {
        const ssize_t n = write(fd, json.data() + written, json.size() - written);
        if (n < 0) {
            if (errno == EINTR) continue;
            error = "cannot write " + path + ": " + strerror(errno);
            close(fd);
            unlink(path.c_str());
            return false;
        }
        written += static_cast<size_t>(n);
    }
    if (close(fd) != 0) {
        error = "cannot write " + path + ": " + strerror(errno);
        unlink(path.c_str());
        return false;
    }
    return true;
}

bool removeSetupSpecFile(const std::string &dir, const std::string &name) {
    if (dir.empty() || !isSetupSpecFileName(name)) return false;
    return unlink((dir + "/" + name).c_str()) == 0;
}

size_t sweepSetupSpecFiles(const std::string &dir) {
    if (dir.empty()) return 0;
    DIR *d = opendir(dir.c_str());
    if (!d) return 0;
    const pid_t self = getpid();
    size_t removed = 0;
    while (struct dirent *entry = readdir(d)) {
        if (!isLeftoverSetupSpecFile(entry->d_name, self, isAlive)) continue;
        const std::string path = dir + "/" + entry->d_name;
        struct stat st;
        if (lstat(path.c_str(), &st) == 0 && S_ISREG(st.st_mode) && unlink(path.c_str()) == 0) removed++;
    }
    closedir(d);
    return removed;
}

} // namespace intake
