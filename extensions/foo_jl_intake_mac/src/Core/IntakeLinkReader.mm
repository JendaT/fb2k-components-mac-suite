//
//  IntakeLinkReader.mm
//  foo_jl_intake
//

#include "IntakeLinkReader.h"

#include <climits>
#include <sys/stat.h>
#include <unistd.h>

namespace intake JL_HIDDEN {

LinkCheck posixLinkReader(const std::string &path, std::string &target) {
    target.clear();
    struct stat st;
    if (::lstat(path.c_str(), &st) != 0) return LinkCheck::Missing;
    if (!S_ISLNK(st.st_mode)) return LinkCheck::NotLink;
    char buffer[PATH_MAX];
    const ssize_t n = ::readlink(path.c_str(), buffer, sizeof buffer);
    if (n <= 0 || static_cast<size_t>(n) >= sizeof buffer) return LinkCheck::Missing;
    target.assign(buffer, static_cast<size_t>(n));
    return LinkCheck::Link;
}

} // namespace intake
