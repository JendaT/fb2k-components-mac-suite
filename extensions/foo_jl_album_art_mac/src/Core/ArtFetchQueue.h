//
//  ArtFetchQueue.h
//  foo_jl_album_art_mac
//
//  Where the panels' art fetches run
//

#pragma once

#import <Foundation/Foundation.h>

// Art fetches run side by side, as before the shutdown gate: a slow read (music
// on a network mount) must not hold up the next track's fetch. Each fetch
// still holds its place in the gate, a newer one aborts the one before it, and
// the generation drops a result that comes back out of order.
//
// The fetch owns its ticket and with it the place. The pool is emptied before
// the fetch is freed: what the host autoreleased must not outlive the place,
// or it would be released during the exit.
static inline void AlbumArtRunFetch(dispatch_block_t _Nonnull fetch) {
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        @autoreleasepool { fetch(); }
    });
}
