//
//  SimPlaylistDragItem.mm
//  foo_simplaylist_mac
//

#import "SimPlaylistDragItem.h"

NSPasteboardType const SimPlaylistPasteboardType = @"com.foobar2000.simplaylist.rows";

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
    return [self initWithSlowAfter:0.5];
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
    return types;
}

- (NSPasteboardWritingOptions)writingOptionsForType:(NSPasteboardType)type pasteboard:(NSPasteboard *)pasteboard {
    if (_promisesFileURL && ![type isEqualToString:SimPlaylistPasteboardType]) {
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
    [_reads noteRead];
    return [[self urlForReading] pasteboardPropertyListForType:type];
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
