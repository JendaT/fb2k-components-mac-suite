//
//  pfc_debug.cpp
//  foo_jl_album_art_mac
//
//  What the SDK's headers call in debug builds. Its libraries are built for
//  release, where this isn't in them.
//

#include <pfc/pfc.h>

#include <cstdio>

#if PFC_DEBUG
// Goes on, as a release build does
void pfc::myassert(const char* message, const char* file, unsigned line) {
    std::fprintf(stderr, "[AlbumArt] assertion failed: %s, %s:%u\n", message, file, line);
}
#endif
