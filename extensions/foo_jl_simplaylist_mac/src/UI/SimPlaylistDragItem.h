//
//  SimPlaylistDragItem.h
//  foo_simplaylist_mac
//
//  One track on a drag's pasteboard, what a reader gets for it, what a drag's promises share, what the delegate gives a
//  drag start, and what a drag start builds from it.
//
//  No foobar2000 SDK: Integration/DragNativePath.h has what asks the host.
//  Unit tested in Tests/DragItemTests.mm.
//

#pragma once

#import <Cocoa/Cocoa.h>
#import "SimPlaylistDropPayload.h"

#ifdef __cplusplus
#include "../Core/VolumeLocality.h"
#endif

NS_ASSUME_NONNULL_BEGIN

// How long after a drop a slow reader can still have the promised URLs, from the session's end and from its last read.
static const double kDragPromiseGraceSeconds = 5.0;
// And how long at most, from the session's end, whatever's still reading. While they're there a quit would read them all in.
static const double kDragPromiseLongestSeconds = 120.0;

// How long to leave a drag's promises on the pasteboard yet, with the times in seconds that only go forward. 0 or less
// is not at all. A read counts: clearing between two slow ones would have Finder copy part of a selection, with no error.
static inline double dragPromiseRetractWait(double now, double endedAt, double lastReadAt) {
    return MIN(MAX(endedAt, lastReadAt) + kDragPromiseGraceSeconds, endedAt + kDragPromiseLongestSeconds) - now;
}

// What the promises of one drag share. A read asks for its own path on the thread that reads, so with a share
// that has stopped answering a drop of 500 tracks would wait on the host per track. So once one asking in this drag
// takes too long or has no answer, the rest aren't asked, and read their text paths. That stands for the whole drag,
// whatever volume each is on. A text path goes to Finder only where its file is the track's by the host's stats
// (textIsTheTrack), so one that's out of date gives that track no URL.
@interface SimPlaylistDragReads : NSObject
// About half of what the host's resolver waits on a volume that's not answering.
- (instancetype)init;
- (instancetype)initWithSlowAfter:(double)seconds NS_DESIGNATED_INITIALIZER;
// What asking gives, or nil, without asking if that's over for this drag.
- (nullable NSString *)pathAsking:(NSString *_Nullable (^)(void))ask;
// A URL type of one of these promises is being read. On the thread that reads.
- (void)noteRead;
// When one last was, in systemUptime, or 0 if none has been.
@property (atomic, readonly) double lastReadAt;
@end

// Wraps NSURL pasteboard writing and adds SimPlaylistPasteboardType, and on a drag's one item the JL entity list.
// NSURL's native writing is required for Finder to accept drops.
// The custom type is needed for cross-playlist drops (Plorg, other SimPlaylist panels).
@interface SimPlaylistDragItem : NSObject <NSPasteboardWriting>
@property (nonatomic, copy, nullable) NSURL *fileURL;
@property (nonatomic, copy, nullable) NSData *internalData;
// The drag's ordered entity list (shared/jl_pasteboard.h's kEntities, p7-design 3.10, D219), on the drag's one item only.
// Set, the item declares kEntities and gives this for it, never promised, so it's written with the item and reading it
// asks nothing and doesn't count as a read of the promise (K5). nil: no such type.
@property (nonatomic, copy, nullable) NSArray *entitiesPlist;
// Writing a file URL to a pasteboard makes AppKit stat the file, on this thread, however it's
// written. So one off the local volumes, with a symlink that may lead off them, or whose path is only
// the host's text for its volume, is only promised, and that stat waits for something to read the URL,
// which a drag inside the app doesn't.
@property (nonatomic, assign) BOOL promisesFileURL;
// What a promise's URL really is, asked once, when something reads a URL type. nil leaves fileURL
// to textIsTheTrack. Left unset, there's nothing to ask. It runs on the thread that reads.
@property (nonatomic, copy, nullable) NSString *_Nullable (^pathAtRead)(void);
// Whether fileURL, the host's text path for the track, names the track's own file, asked once, at a read pathAtRead gave
// no answer for or the drag had stopped asking, on the thread that reads. NO and the item gives no URL at all, so a drop
// leaves it out rather than take a path that after a remount can name another disk's file, which a drop that moves
// would move. Left unset, fileURL stands.
@property (nonatomic, copy, nullable) BOOL (^textIsTheTrack)(NSURL *textURL);
// The drag this promise is part of. With none, it goes by pathAtRead alone.
@property (nonatomic, strong, nullable) SimPlaylistDragReads *reads;
// Another writer of the same track on this drag, whose URL this one reads, so the track is asked about once.
@property (nonatomic, strong, nullable) SimPlaylistDragItem *sameTrack;

// The writer of a drag's one item, from each file's writer in the selection's order, the archived payload, the entity list
// and what the drag's promises share: a SimPlaylistDragItem for the first file, with the internal data and the entities,
// which for a promise reads the promise's URL (sameTrack) and shares its reads; or, when no file goes (remote tracks, or
// files that are missing), an NSPasteboardItem with the internal data and the entities (K5). nil if neither can go, as the
// internal data didn't archive: then there's no drag. A nil entity list leaves kEntities off either.
+ (nullable id<NSPasteboardWriting>)firstItemForWriters:(NSArray<id<NSPasteboardWriting>> *)writers
                                           internalData:(nullable NSData *)internalData
                                          entitiesPlist:(nullable NSArray *)entitiesPlist
                                                  reads:(SimPlaylistDragReads *)reads;
@end

// What a drag of a panel's playlist indices carries, built on the delegate's side with no session or event
// (Integration/DragSourceBuilder.h), for -[SimPlaylistView buildDragStart:] to wrap: the payload and its archive, the entity
// list, each file's writer, what the promises share, and the capture.
@interface SimPlaylistDragSource : NSObject
- (instancetype)initWithDragData:(NSDictionary *)dragData
                    internalData:(nullable NSData *)internalData
                   entitiesPlist:(nullable NSArray *)entitiesPlist
                     fileWriters:(NSArray<id<NSPasteboardWriting>> *)fileWriters
                           reads:(SimPlaylistDragReads *)reads
                        promised:(BOOL)promised
                         capture:(nullable id)capture NS_DESIGNATED_INITIALIZER;
- (instancetype)init NS_UNAVAILABLE;
// The payload (SimPlaylistDropPayload): kept on the view for a drop in this process.
@property (nonatomic, readonly, strong) NSDictionary *dragData;
// The payload archived for other readers, under SimPlaylistPasteboardType. nil if it didn't archive.
@property (nonatomic, readonly, strong, nullable) NSData *internalData;
// The tracks as the JL entity list (shared/jl_pasteboard.h), for the drag's one item. nil with no track.
@property (nonatomic, readonly, strong, nullable) NSArray *entitiesPlist;
// Each file's writer, a URL or a promise, in the selection's order.
@property (nonatomic, readonly, strong) NSArray<id<NSPasteboardWriting>> *fileWriters;
// What this drag's promises share, the one instance each of them has.
@property (nonatomic, readonly, strong) SimPlaylistDragReads *reads;
// Whether any file is only promised.
@property (nonatomic, readonly, assign) BOOL promised;
// What a drop in this process acts on, opaque to the view, which keeps it for the length of the drag and never archives
// it. nil if there's none: the drag then behaves like a payload from another process.
@property (nonatomic, readonly, strong, nullable) id capture;
@end

// What a drag start builds before it has a session or an event, from the delegate's SimPlaylistDragSource: the writers for
// the pasteboard, and what the view keeps for the drag, installed whole. -[SimPlaylistView buildDragStart:] is the one
// place that builds it.
@interface SimPlaylistDragStart : NSObject
- (instancetype)initWithFirstItem:(nullable id<NSPasteboardWriting>)firstItem
                      fileWriters:(NSArray<id<NSPasteboardWriting>> *)fileWriters
                         dragData:(NSDictionary *)dragData
                         snapshot:(nullable id)snapshot
                            reads:(SimPlaylistDragReads *)reads
                         promised:(BOOL)promised NS_DESIGNATED_INITIALIZER;
- (instancetype)init NS_UNAVAILABLE;
// The writer of the drag's one item: a SimPlaylistDragItem for the first file, with the internal data and the entities, or
// those two alone when no file goes. nil if neither can go, as the internal data didn't archive: then there's no drag.
@property (nonatomic, readonly, strong, nullable) id<NSPasteboardWriting> firstItem;
// Each file's writer, a URL or a promise, in the selection's order. All of them go on the pasteboard when there's more than one.
@property (nonatomic, readonly, strong) NSArray<id<NSPasteboardWriting>> *fileWriters;
// The payload: kept on the view for a drop in this process, and archived as the internal data for other readers.
@property (nonatomic, readonly, strong) NSDictionary *dragData;
// The delegate's capture, opaque, for a drop in this process. nil if it gave none.
@property (nonatomic, readonly, strong, nullable) id snapshot;
// What this drag's promises share.
@property (nonatomic, readonly, strong) SimPlaylistDragReads *reads;
// Whether any file is only promised.
@property (nonatomic, readonly, assign) BOOL promised;
@end

#ifdef __cplusplus
namespace simplaylist {

// A textIsTheTrack for a track whose file the host last saw with these stats: whether the file at the URL has them
// (fileAtPathMatchesHostStats). The stats are taken by value, so the block has its own copy: a block keeps a reference
// it captures as a reference, and the drag start's stats are gone long before a drop reads.
inline BOOL (^textIsTheTrackByStats(HostFileStats stats))(NSURL *textURL) {
    return ^BOOL(NSURL *textURL) {
        const char *path = textURL.fileSystemRepresentation;
        return path && fileAtPathMatchesHostStats(path, stats);
    };
}

// A search result track's one drag item (U3-1 P5, D26), as a one-track panel drag: fileWriter, the track's file as the
// panel's drag offers it (an NSURL, or a promise from Integration/DragNativePath.h's dragPromise), with the entity list
// beside its URL types; with none, an NSPasteboardItem with the entity list, plus the location as public.url and plain
// text when it is of a remote scheme a drop takes (shared/jl_pasteboard.h's isAllowedLocation and not isLocalLocation).
// No SimPlaylistPasteboardType: there are no playlist indices to carry. nil with neither a file nor an entity list.
id<NSPasteboardWriting> _Nullable trackDragItem(NSString *location, id<NSPasteboardWriting> _Nullable fileWriter,
                                                NSArray *_Nullable entitiesPlist);

}  // namespace simplaylist
#endif

NS_ASSUME_NONNULL_END
