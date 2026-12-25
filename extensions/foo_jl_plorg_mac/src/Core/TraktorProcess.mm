//
//  TraktorProcess.mm
//  foo_plorg_mac
//

#include "TraktorProcess.h"

namespace plorg_link {

bool isTraktorExecutable(const std::string &path) {
    static const char kInside[] = ".app/Contents/MacOS/";
    size_t inside = path.rfind(kInside);
    if (inside == std::string::npos || inside == 0) return false;
    size_t slash = path.rfind('/', inside);
    if (slash == std::string::npos) return false;
    // Not the crash reporter beside it: it can outlive Traktor.
    return path.compare(slash + 1, 8, "Traktor ") == 0 &&
           path.compare(inside + sizeof(kInside) - 1, 7, "Traktor") == 0;
}

} // namespace plorg_link
