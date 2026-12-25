//
//  TagWriter.h
//  foo_simplaylist_mac
//
//  core/simplaylist/fb2k/TagWriter.h, stopped by the process's shutdown gate. The probe build writes only to files it was
//  told of.
//
//  Main thread.
//

#pragma once

#include "../Core/ShutdownGate.h"
#include "simplaylist/fb2k/TagWriter.h"
#include "../Core/CoreNames.h"

#include <functional>
#include <string>
#include <utility>
#include <vector>

#if SIMPLAYLIST_PROBE
#include <climits>
#include <cstdlib>
#endif

namespace simplaylist {

#if SIMPLAYLIST_PROBE
inline std::string &probeTagFolder() {
    static auto *folder = new std::string();
    return *folder;
}

// The probe build writes only to files under this folder, links resolved on both sides. Empty, as at the start, refuses
// every file, so no trial can write to a real one.
inline void setProbeTagFolder(const std::string &folder) {
    probeTagFolder() = folder;
}

inline std::string probeResolvedPath(const char *path) {
    char resolved[PATH_MAX];
    return realpath(path, resolved) ? std::string(resolved) : std::string();
}

inline bool probeMayWrite(const metadb_handle_ptr &track) {
    if (track.is_empty() || probeTagFolder().empty()) return false;
    pfc::string8 native;
    if (!foobar2000_io::extract_native_path(track->get_path(), native)) return false;
    const std::string folder = probeResolvedPath(probeTagFolder().c_str()), file = probeResolvedPath(native.c_str());
    return folder.size() > 1 && file.size() > folder.size() + 1 && file.compare(0, folder.size() + 1, folder + "/") == 0;
}
#endif

inline void writeTag(const metadb_handle_ptr &track, const TagEdit::Field &field, const std::vector<std::string> &expected,
                     const std::vector<std::string> &wanted, std::function<void(const TagWriteResult &)> onDone) {
#if SIMPLAYLIST_PROBE
    if (!probeMayWrite(track)) {
        TagWriteResult result;
        result.refused = true;
        if (onDone) onDone(result);
        return;
    }
#endif
    jl::simplaylist::writeTag(track, field, expected, wanted, [] { return hostIsShuttingDown(); }, std::move(onDone));
}

}  // namespace simplaylist
