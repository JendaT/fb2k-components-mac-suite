//
//  SimPlaylistDragItem.mm
//  foo_simplaylist_mac
//

#import "SimPlaylistDragItem.h"

#include "../../../../shared/jl_pasteboard.h"
#include "../../../../shared/mac/Bridge.h"

@interface SimPlaylistDragItem ()
// What a read worked out: the URL, or NSNull for none. One object, so it can't be seen half set. Atomic: AppKit asks a
// writer on the thread that reads. Two at once would at worst ask twice.
@property (atomic, strong) id answerAtRead;
@end

@interface SimPlaylistDragReads ()
// Atomic, as with urlAtRead: two at once would at worst ask twice.
@property (atomic, assign) BOOL stopped;
@property (atomic, readwrite, assign) double lastReadAt;
@end

@implementation SimPlaylistDragReads {
    double _slowAfter;
}

- (instancetype)init {
    return [self initWithSlowAfter:kSlowDragReadSeconds];
}

- (instancetype)initWithSlowAfter:(double)seconds {
    self = [super init];
    if (self) _slowAfter = seconds;
    return self;
}

- (NSString *)pathAsking:(NSString *_Nullable (^)(void))ask {
    if (self.stopped) return nil;
    NSProcessInfo *process = [NSProcessInfo processInfo];
    const NSTimeInterval started = process.systemUptime;
    NSString *path = ask();
    if (!path || process.systemUptime - started > _slowAfter) self.stopped = YES;
    return path;
}

// What's slow about a read is mostly still to come: the resolver and then AppKit's stat of the URL, on this thread, once
// the writer has answered. On main the block runs when those are done, and ahead of a retract that came due meanwhile,
// as that's queued behind it.
- (void)noteRead {
    NSProcessInfo *process = [NSProcessInfo processInfo];
    self.lastReadAt = process.systemUptime;
    dispatch_async(dispatch_get_main_queue(), ^{
        self.lastReadAt = process.systemUptime;
    });
}

@end

@implementation SimPlaylistDragItem

- (NSArray<NSPasteboardType> *)writableTypesForPasteboard:(NSPasteboard *)pasteboard {
    // The URL here is only for its types: they don't depend on the path, and asking for them
    // touches no file (docs/DEVLOG.md).
    NSMutableArray *types = [NSMutableArray arrayWithArray:[_fileURL writableTypesForPasteboard:pasteboard]];
    if (_internalData) {
        [types addObject:SimPlaylistPasteboardType];
    }
    if (_entitiesPlist) {
        [types addObject:jl_pb::kEntities];
    }
    return types;
}

// Only the URL types are promised: the internal data and the entities go with the item when it's written (K5).
- (NSPasteboardWritingOptions)writingOptionsForType:(NSPasteboardType)type pasteboard:(NSPasteboard *)pasteboard {
    if (_promisesFileURL && ![type isEqualToString:SimPlaylistPasteboardType] && ![type isEqualToString:jl_pb::kEntities]) {
        return NSPasteboardWritingPromised;
    }
    return 0;
}

// nil for none: the text path wasn't the track's.
- (nullable NSURL *)urlForReading {
    if (_sameTrack) return [_sameTrack urlForReading];
    id known = self.answerAtRead;
    if (known) return known == [NSNull null] ? nil : known;
    NSString *path = nil;
    if (_pathAtRead) path = _reads ? [_reads pathAsking:_pathAtRead] : _pathAtRead();
    NSURL *url = nil;
    if (path) {
        // Without isDirectory:, NSURL stats the path to find out.
        url = [NSURL fileURLWithPath:path isDirectory:NO];
    } else if (_fileURL && (!_textIsTheTrack || _textIsTheTrack(_fileURL))) {
        url = _fileURL;
    }
    self.answerAtRead = url ?: [NSNull null];
    return url;
}

- (id)pasteboardPropertyListForType:(NSPasteboardType)type {
    if ([type isEqualToString:SimPlaylistPasteboardType]) {
        return _internalData;
    }
    // Before noteRead: the entities reach no file, so they don't keep the promises on the pasteboard any longer (K5).
    if ([type isEqualToString:jl_pb::kEntities]) {
        return _entitiesPlist;
    }
    [_reads noteRead];
    return [[self urlForReading] pasteboardPropertyListForType:type];
}

// The single NSDraggingItem's writer. Internal drag data is carried via the view's _currentDragData (retrieved via
// draggingSource), so the pasteboard writer only needs to handle Finder compatibility. Moved from
// -[SimPlaylistView buildDragStart:] (B6a).
+ (id<NSPasteboardWriting>)firstItemForWriters:(NSArray<id<NSPasteboardWriting>> *)fileWriters
                                  internalData:(NSData *)internalData
                                 entitiesPlist:(NSArray *)entitiesPlist
                                         reads:(SimPlaylistDragReads *)dragReads {
    id<NSPasteboardWriting> firstItem = nil;

    if (fileWriters.count > 0) {
        // Use SimPlaylistDragItem with first URL for Finder single-file drop
        SimPlaylistDragItem *writer = [[SimPlaylistDragItem alloc] init];
        NSObject<NSPasteboardWriting> *first = (NSObject<NSPasteboardWriting> *)fileWriters.firstObject;
        if ([first isKindOfClass:[SimPlaylistDragItem class]]) {
            writer.fileURL = ((SimPlaylistDragItem *)first).fileURL;
            writer.promisesFileURL = YES;
            writer.sameTrack = (SimPlaylistDragItem *)first;
            writer.reads = dragReads;
        } else {
            writer.fileURL = (NSURL *)first;
        }
        writer.internalData = internalData;
        writer.entitiesPlist = entitiesPlist;
        firstItem = writer;
    } else if (internalData) {
        // No file URLs (cloud/non-local tracks, or files that are missing): the internal type and the entities (K5). If
        // the archive failed there is nothing to put on the pasteboard, and no first item.
        NSPasteboardItem *pbItem = [[NSPasteboardItem alloc] init];
        [pbItem setData:internalData forType:SimPlaylistPasteboardType];
        if (entitiesPlist) [pbItem setPropertyList:entitiesPlist forType:jl_pb::kEntities];
        firstItem = pbItem;
    }

    return firstItem;
}

@end

@implementation SimPlaylistDragSource

// Held as given, not copied: the view keeps the same payload and writers the delegate built.
- (instancetype)initWithDragData:(NSDictionary *)dragData
                    internalData:(NSData *)internalData
                   entitiesPlist:(NSArray *)entitiesPlist
                     fileWriters:(NSArray<id<NSPasteboardWriting>> *)fileWriters
                           reads:(SimPlaylistDragReads *)reads
                        promised:(BOOL)promised
                         capture:(id)capture {
    self = [super init];
    if (self) {
        _dragData = dragData;
        _internalData = internalData;
        _entitiesPlist = entitiesPlist;
        _fileWriters = fileWriters;
        _reads = reads;
        _promised = promised;
        _capture = capture;
    }
    return self;
}

@end

@implementation SimPlaylistDragStart

// Held as given, not copied: the view keeps the same payload and writers the build made.
- (instancetype)initWithFirstItem:(id<NSPasteboardWriting>)firstItem
                      fileWriters:(NSArray<id<NSPasteboardWriting>> *)fileWriters
                         dragData:(NSDictionary *)dragData
                         snapshot:(id)snapshot
                            reads:(SimPlaylistDragReads *)reads
                         promised:(BOOL)promised {
    self = [super init];
    if (self) {
        _firstItem = firstItem;
        _fileWriters = fileWriters;
        _dragData = dragData;
        _snapshot = snapshot;
        _reads = reads;
        _promised = promised;
    }
    return self;
}

@end

id<NSPasteboardWriting> simplaylist::trackDragItem(NSString *location, id<NSPasteboardWriting> fileWriter,
                                                   NSArray *entitiesPlist) {
    if ([(NSObject *)fileWriter isKindOfClass:[SimPlaylistDragItem class]]) {
        SimPlaylistDragItem *promise = (SimPlaylistDragItem *)fileWriter;
        promise.entitiesPlist = entitiesPlist;
        return promise;
    }
    if ([(NSObject *)fileWriter isKindOfClass:[NSURL class]]) {
        SimPlaylistDragItem *item = [[SimPlaylistDragItem alloc] init];
        item.fileURL = (NSURL *)fileWriter;
        item.entitiesPlist = entitiesPlist;
        return item;
    }
    if (!entitiesPlist) return nil;
    NSPasteboardItem *item = [[NSPasteboardItem alloc] init];
    [item setPropertyList:entitiesPlist forType:jl_pb::kEntities];
    if (dragsAsUrl(jl::str(location))) {
        [item setString:location forType:NSPasteboardTypeURL];
        [item setString:location forType:NSPasteboardTypeString];
    }
    return item;
}
