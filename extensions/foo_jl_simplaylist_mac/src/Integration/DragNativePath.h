//
//  DragNativePath.h
//  foo_simplaylist_mac
//
//  A track's POSIX path at drag start, on main, with nothing that can reach its volume.
//
//  filesystem::g_get_native_path would do, but for a mac-volume:// path it goes through the host's
//  bookmark resolver, where a call on main can wait 1 s on a volume that's not answering
//  (docs/DEVLOG.md, "How a mac-volume path reaches the disk"), once per track. The display path comes
//  from the text the host keeps for that volume, with no resolve. It can be out of date if the volume
//  has since mounted elsewhere, and then Finder reports the file as missing.
//

#pragma once

#include "../fb2k_sdk.h"

#include <cstring>

namespace simplaylist {

// False for any other scheme, as with g_get_native_path: a cloud track has no file to offer.
inline bool dragNativePath(const char *path, pfc::string_base &out, foobar2000_io::filesystem::ptr &reuse) {
    // A string operation: file:// off, or a bare path as it is.
    if (foobar2000_io::extract_native_path(path, out)) return true;
    if (strncmp(path, "mac-volume://", 13) != 0) return false;
    try {
        foobar2000_io::filesystem::g_get_display_path(path, out, reuse);
    } catch (...) {
        // With no row for the volume the host throws, and this track has no file to offer.
        return false;
    }
    return out.get_ptr()[0] == '/';
}

}  // namespace simplaylist
