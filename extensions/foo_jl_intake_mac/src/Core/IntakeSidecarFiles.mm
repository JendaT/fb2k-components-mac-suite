//
//  IntakeSidecarFiles.mm
//  foo_jl_intake
//

#include "IntakeSidecarFiles.h"

#include <cerrno>
#include <cstring>
#include <dirent.h>
#include <fcntl.h>
#include <unistd.h>

namespace intake JL_HIDDEN {

namespace {

constexpr size_t kMaxSidecarBytes = 16u * 1024u * 1024u;

class PosixSidecarFileAccess final : public SidecarFileAccess {
public:
    bool listDirectory(const std::string &directory, std::vector<std::string> &names, jl::Error &error) override {
        names.clear();
        error = {};
        DIR *dir = opendir(directory.c_str());
        if (!dir) {
            error = sidecarFileError(errno);
            return false;
        }
        bool ok = true;
        while (true) {
            errno = 0;
            struct dirent *entry = readdir(dir);
            if (!entry) {
                ok = errno == 0;  // NULL with errno set is an error, else the end
                if (!ok) error = sidecarFileError(errno);
                break;
            }
            if (strcmp(entry->d_name, ".") == 0 || strcmp(entry->d_name, "..") == 0) continue;
            names.emplace_back(entry->d_name, entry->d_namlen);
        }
        closedir(dir);
        if (!ok) names.clear();
        return ok;
    }

    bool readFile(const std::string &path, std::string &contents, jl::Error &error) override {
        contents.clear();
        error = {};
        const int fd = ::open(path.c_str(), O_RDONLY | O_CLOEXEC);
        if (fd < 0) {
            error = sidecarFileError(errno);
            return false;
        }
        char buffer[16384];
        bool ok = true;
        while (true) {
            const ssize_t n = ::read(fd, buffer, sizeof buffer);
            if (n == 0) break;
            if (n < 0) {
                if (errno == EINTR) continue;
                error = sidecarFileError(errno);
                ok = false;
                break;
            }
            if (contents.size() + static_cast<size_t>(n) > kMaxSidecarBytes) {
                error = sidecarFileError(EFBIG);
                ok = false;
                break;
            }
            contents.append(buffer, static_cast<size_t>(n));
        }
        ::close(fd);
        if (!ok) contents.clear();
        return ok;
    }
};

} // anonymous namespace

SidecarFileAccess &posixSidecarFileAccess() {
    static PosixSidecarFileAccess access;
    return access;
}

bool isShareUnreachableError(int error) {
    switch (error) {
        case ETIMEDOUT:
        case ENOTCONN:
        case EIO:
        case EHOSTDOWN:
        case EHOSTUNREACH:
        case ENETDOWN:
        case ENETUNREACH:
        case ECONNRESET:
        case ECONNABORTED:
        case ESTALE:
            return true;
        default:
            return false;
    }
}

jl::Error sidecarFileError(int error) {
    if (error == 0) return {};
    jl::ErrorKind kind = jl::ErrorKind::Failed;
    if (error == ENOENT || error == ENOTDIR) kind = jl::ErrorKind::NotFound;
    if (error == EFBIG) kind = jl::ErrorKind::TooLarge;
    if (isShareUnreachableError(error)) kind = jl::ErrorKind::Unreachable;
    char text[128] = {};
    strerror_r(error, text, sizeof text);
    return {kind, error, text};
}

} // namespace intake
