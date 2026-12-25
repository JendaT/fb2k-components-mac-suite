//
//  DragNativePath.h
//  foo_simplaylist_mac
//
//  A track's native path: at a drag's start, on main, with nothing that can reach its volume, and when something reads what
//  the drag promised.
//

#pragma once

#include "simplaylist/VolumeLocality.h"

#include <SDK/foobar2000.h>

JL_COMPONENT_BEGIN(simplaylist)

// False for any scheme but file:// and the Mac host's mac-volume://, as with g_get_native_path: a cloud track has no file to
// offer. A mac-volume path gives the host's text for its volume, which can be out of date (isMacVolumePath).
inline bool dragNativePath(const char *path, pfc::string_base &out, foobar2000_io::filesystem::ptr &reuse) {
    // A string operation: file:// off, or a bare path as it is.
    if (foobar2000_io::extract_native_path(path, out)) return true;
    if (!isMacVolumePath(path)) return false;
    try {
        foobar2000_io::filesystem::g_get_display_path(path, out, reuse);
    } catch (...) {
        // With no row for the volume the host throws, and this track has no file to offer.
        return false;
    }
    return path::isAbsolute(out.get_ptr());
}

// Where the file is now, from the host's resolver, which can wait on a volume. None if it has no answer. May throw.
inline std::optional<std::string> resolvedNativePath(const char *path) {
    pfc::string8 native;
    if (!foobar2000_io::filesystem::g_get_native_path(path, native) || !path::isAbsolute(native.get_ptr())) {
        return std::nullopt;
    }
    return std::string(native.get_ptr());
}

JL_COMPONENT_END
