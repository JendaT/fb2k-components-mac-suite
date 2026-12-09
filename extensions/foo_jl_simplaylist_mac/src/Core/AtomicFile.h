//
//  AtomicFile.h
//  foo_simplaylist_mac
//
//  A file written whole or not at all under its final name. No SDK.
//

#pragma once

#import <Foundation/Foundation.h>

#include <cerrno>
#include <ctime>
#include <fcntl.h>
#include <optional>
#include <string>
#include <sys/time.h>
#include <unistd.h>

namespace simplaylist {

inline bool writeAll(int fd, const void *bytes, size_t length) {
    const char *at = (const char *)bytes;
    while (length > 0) {
        const ssize_t written = write(fd, at, length);
        if (written < 0) {
            if (errno == EINTR) continue;
            return false;
        }
        at += written;
        length -= (size_t)written;
    }
    return true;
}

// A crash leaves the old file, and at worst a temp file a sweep removes. Returns 0 or the errno. modified, if given,
// is the file's date, set on the temp file before the rename names it, which keeps it, so nothing sees the file under
// its name with another. A date that can't be set fails the write, as the caller's rule goes by it.
inline int writeAtomically(const std::string &directory, const std::string &path, const std::string &temp, NSData *data,
                           std::optional<time_t> modified = std::nullopt) {
    int fd = open(temp.c_str(), O_WRONLY | O_CREAT | O_TRUNC | O_CLOEXEC, 0644);
    if (fd < 0 && errno == ENOENT) {
        [[NSFileManager defaultManager] createDirectoryAtPath:@(directory.c_str())
                                  withIntermediateDirectories:YES
                                                   attributes:nil
                                                        error:nil];
        fd = open(temp.c_str(), O_WRONLY | O_CREAT | O_TRUNC | O_CLOEXEC, 0644);
    }
    if (fd < 0) return errno;
    int failure = writeAll(fd, data.bytes, data.length) ? 0 : errno;
    if (failure == 0 && modified) {
        const struct timeval times[2] = {{*modified, 0}, {*modified, 0}};
        if (futimes(fd, times) != 0) failure = errno;
    }
    if (close(fd) != 0 && failure == 0) failure = errno;
    if (failure == 0 && rename(temp.c_str(), path.c_str()) != 0) failure = errno;
    if (failure != 0) unlink(temp.c_str());
    return failure;
}

}  // namespace simplaylist
