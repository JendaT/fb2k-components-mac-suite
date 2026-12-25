//
//  AlbumArtCache.h
//  foo_simplaylist_mac
//
//  Album art, from a local store where it can be, and held in memory for the whole process.
//
//  Panels say what they want: what's in view and what's near it, with -setWantedVisible:overscan:forPanel:.
//  A draw only looks up. A serial lane reads wanted keys from the store, and nothing on the way to the screen
//  touches the network then. Only what the store hasn't got goes to the workers, in view first, up to eight at
//  once, a key near the view only while fewer than four of them are for keys no panel has in view
//  (ArtRequestQueue.h's kArtLoadSlots), and what they fetch goes into the store. A cover read from the store is fetched once a session too, in the background, in
//  case it's changed. When an answer comes, SimPlaylistArtChangedNotification says so, and each panel showing
//  that cover redraws. See docs/ART_LOADING.md and docs/ART_STORE.md.
//
//  A cover is what ArtStore.h's artStoreKey makes of a track. A key is a cover at a size, from ArtSize.h's
//  artSizeKey. What's known about missing art goes by the cover: a track with no art has none at any size.
//
//  A cover whose recheck finds other bytes goes out of date in memory: it's still drawn, and it's asked for
//  again until the row just written replaces it, or a fetch does if the disk refused the row. See "When a
//  track changes" in docs/ART_LOADING.md.
//
//  Threading contract: everything here is for the main thread. Only the lane and the workers run off it.
//
//  Shutdown: once it has begun, nothing starts and nothing is announced. See ShutdownGate.h and
//  stopLoadsForHostShutdown.
//

#import <Cocoa/Cocoa.h>
#include <cstdint>
#include <string>
#include <vector>
#import "../fb2k_sdk.h"
#include "simplaylist/ArtRequestQueue.h"
#include "simplaylist/ArtSize.h"
#include "CoreNames.h"

// A panel's wish: a key and the track to load it for.
using ArtWant = simplaylist::art::ArtRequestQueue<metadb_handle_ptr>::Want;

NS_ASSUME_NONNULL_BEGIN

@interface AlbumArtCache : NSObject

+ (instancetype)sharedCache;

// For on_quit, on the main thread, after the shutdown gate has closed: cancels queued
// loads and rechecks, forgets what's wanted, and sends the abort for the host calls of those
// running, off main. It doesn't wait. The places in the gate of the loads, which the abort's
// block shares, are what's waited for, and a lane block gives up its own at once on the flag.
+ (void)stopLoadsForHostShutdown;

// From on_changed_sorted, when a file changed: a tag edit, or the host reading a track for the first
// time. A cover seen this session gets asked about again in the background, and the same bytes change
// nothing. A change of over 2,000 tracks is left to the next launch's recheck. The work is on the lane.
+ (void)tracksDidChange:(metadb_handle_list_cref)tracks;

// A number for a panel to ask under. It keeps its place among the panels from its first ask.
- (uint64_t)newPanel;

// Replaces what this panel wants, each list in the order it wants them. Nothing that's in memory and
// up to date, or known to have no image, belongs here. A load that's running and that no panel wants now
// runs to its end, as what it finds is kept, and holds its slot until then, counted as background: overscan waits while
// four such loads run, and all eight can be such loads.
// What's wanted goes to the store's lane at once.
- (void)setWantedVisible:(std::vector<ArtWant>)visible
                overscan:(std::vector<ArtWant>)overscan
                forPanel:(uint64_t)panel;

// The panel is closing, so its keys go. Other panels' are as they were. Any thread: a panel's last
// release needn't be on main.
+ (void)removePanel:(uint64_t)panel;

// Whether it's on this panel's lists: waiting for its load, or in one.
- (BOOL)isKey:(const std::string &)key wantedByPanel:(uint64_t)panel;

// Whether a key in view of any panel still waits for its answer: reading, queued or running. Overscan isn't asked.
// For the background builder's start (N1).
- (BOOL)isWaitingForArtInView;

// The cover at exactly this size, or nil. Counts as a use, for which to evict first.
- (nullable NSImage *)cachedImageForKey:(const std::string &)key;

// Whether what's held at this key is from before a recheck found other bytes. It's still what to draw
// until the new one lands, but it needs asking for like a key that isn't held.
- (BOOL)isKeyOutOfDate:(const std::string &)key;

// The cover at another size, for a panel to scale until its own comes, or nil. Counts as a use.
- (nullable NSImage *)standInImageForCover:(const std::string &)cover pixels:(int)pixels;

// Check if there's no image to draw for this cover: a load found none and the track was
// there, or the load said nothing either way and the next try isn't due yet.
- (BOOL)hasNoImageForCover:(const std::string &)cover;

// Of those, the ones a load found none for, with nothing to wait for. One waiting for its next try can still be
// held at another size: a fetch that failed says nothing about what was found before.
- (BOOL)hasConfirmedNoArtForCover:(const std::string &)cover;

// Moves on when what's known about missing art is forgotten or the cache is cleared. What a panel
// worked out from before that needs working out again.
@property (nonatomic, readonly) uint64_t generation;

// Clear all images in memory, and everything that's on its way.
- (void)clearCache;

// Album colors (experimental; Core/ArtWashImage.h) need no call: the cache reads the stored key when it's made, so with the
// option on at launch nothing is cleared, and again on main on every SimPlaylistSettingsChanged, whether or not a panel
// is open to hear it. On: decodes work out each cover's wash from now on, and the change that turns it on clears the
// memory cache once (clearCache), so the covers come back from the store with washes, after a moment on placeholders;
// covers known to have no art are looked up once more. Off: decodes stop working it out; what's decoded keeps its wash,
// undrawn.

// That, and empties the local store. Covers come over the network again, so with the volume away what's
// in view stays on placeholders until it's back. The completion is on main. Nothing's held up while a large
// store is deleted: it's renamed first.
- (void)clearArtStoreWithCompletion:(nullable dispatch_block_t)completion;

// What the local store takes up on the disk. Answered on main, once the lane gets to it.
- (void)artStoreBytesWithCompletion:(void (^)(uint64_t bytes))completion;

// Once a session, from the orphan sweep: what's over the store's budget goes, oldest first. On the lane.
+ (void)sweepArtStore;

// Get placeholder image for missing art: AlbumArtPlaceholder's, the same instance.
+ (NSImage *)placeholderImage;

@end

#if SIMPLAYLIST_PROBE
// What Integration/OpenPathProbe.mm reads from the cache, and the only way it reads it.
// Compiled out of normal builds.
@interface AlbumArtCache (OpenPathProbe)
// Keys in view of any panel with no answer yet, reading, queued or running. Overscan isn't waited for.
- (NSUInteger)probePendingLoadCount;
// Loads and reads out, overscan's and those nobody wants any more included, but no rechecks. A plan's
// end waits for this.
- (NSUInteger)probeLoadsOutCount;
// A plan's end, with those back: no recheck queues from here on, what's queued is cancelled, and the one
// running gets its abort. Returns how many are out, and a plan's end asks again until that's 0.
- (NSUInteger)probeStopRechecks;
// Plan-file art_fault, from before anything asks for art. See docs/OPEN_PATH_PROBE.md.
+ (void)probeSetArtFault:(NSDictionary *)fault;
// Plan-file art_slots, from before anything asks for art, already checked: how many loads go out at once, and of those
// how many for keys no panel has in view (ArtRequestQueue.h's ArtLoadSlots). Main thread.
+ (void)probeSetArtSlotsTotal:(NSUInteger)total background:(NSUInteger)background;
@end
#endif

NS_ASSUME_NONNULL_END

namespace jl::simplaylist::art {
class ArtCacheEngine;
}
namespace simplaylist {
// The shared cache's, made with it.
JL_HIDDEN jl::simplaylist::art::ArtCacheEngine &artCacheEngine();
}
