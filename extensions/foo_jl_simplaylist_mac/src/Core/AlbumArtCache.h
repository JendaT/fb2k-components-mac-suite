//
//  AlbumArtCache.h
//  foo_simplaylist_mac
//
//  Album art, loaded off main and held in memory for the whole process.
//
//  Panels say what they want: what's in view and what's near it, with -setWantedVisible:overscan:forPanel:.
//  A draw only looks up. Workers load what's wanted, in view first, and a load nobody wants any more is
//  aborted. When an answer comes, SimPlaylistArtChangedNotification says so, and each panel showing that
//  key redraws. See docs/ART_LOADING.md.
//
//  Threading contract: everything here is for the main thread. Only the load itself runs on the internal
//  queue.
//
//  Shutdown: once it has begun, nothing starts and nothing is announced. See ShutdownGate.h and
//  stopLoadsForHostShutdown.
//

#import <Cocoa/Cocoa.h>
#include <cstdint>
#include <vector>
#import "../fb2k_sdk.h"
#include "ArtRequestQueue.h"

// A panel's wish: a key and the track to load it for.
using ArtWant = simplaylist::art::ArtRequestQueue<metadb_handle_ptr>::Want;

NS_ASSUME_NONNULL_BEGIN

@interface AlbumArtCache : NSObject

+ (instancetype)sharedCache;

// For on_quit, on the main thread, after the shutdown gate has closed: cancels queued
// loads, forgets what's wanted, and sends the abort for the host calls of those running,
// off main. It doesn't wait. The places in the gate of the loads, which the abort's block
// shares, are what's waited for.
+ (void)stopLoadsForHostShutdown;

// A number for a panel to ask under. It keeps its place among the panels from its first ask.
- (uint64_t)newPanel;

// Replaces what this panel wants, each list in the order it wants them. Nothing that's in memory or
// known to have no image belongs here. A running load that no panel wants now is aborted, and what
// there's room for starts on the workers at once.
- (void)setWantedVisible:(std::vector<ArtWant>)visible
                overscan:(std::vector<ArtWant>)overscan
                forPanel:(uint64_t)panel;

// The panel is closing, so its keys go. Other panels' are as they were, and a load one of them still
// wants keeps running. Any thread: a panel's last release needn't be on main.
+ (void)removePanel:(uint64_t)panel;

// Whether it's on this panel's lists: waiting for its load, or in one.
- (BOOL)isKey:(NSString *)key wantedByPanel:(uint64_t)panel;

// Get cached image (returns nil if not cached). Counts as a use, for which to evict first.
- (nullable NSImage *)cachedImageForKey:(NSString *)key;

// Check if there's no image to draw for this key: a load found none and the track was
// there, or the load said nothing either way and the next try isn't due yet.
- (BOOL)hasNoImageForKey:(NSString *)key;

// Moves on when what's known about missing art is forgotten or the cache is cleared. What a panel
// worked out from before that needs working out again.
@property (nonatomic, readonly) uint64_t generation;

// Clear all cached images
- (void)clearCache;

// Get placeholder image for missing art
+ (NSImage *)placeholderImage;

@end

#if SIMPLAYLIST_PROBE
// What Integration/OpenPathProbe.mm reads from the cache, and the only way it reads it.
// Compiled out of normal builds.
@interface AlbumArtCache (OpenPathProbe)
// Keys in view of any panel with no answer yet, queued or running. Overscan isn't waited for.
- (NSUInteger)probePendingLoadCount;
// Loads out, overscan's and those aborted and not back yet included. A plan's end waits for this.
- (NSUInteger)probeLoadsOutCount;
@end
#endif

NS_ASSUME_NONNULL_END
