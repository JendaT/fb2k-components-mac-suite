//
//  SimPlaylistDragItem.mm
//  foo_simplaylist_mac
//

#import "SimPlaylistDragItem.h"

NSPasteboardType const SimPlaylistPasteboardType = @"com.foobar2000.simplaylist.rows";

@interface SimPlaylistDragItem ()
// Atomic: AppKit asks a writer on the thread that reads. Two at once would at worst ask twice.
@property (atomic, strong) NSURL *urlAtRead;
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

- (NSURL *)urlForReading {
    NSURL *known = self.urlAtRead;
    if (known) return known;
    NSString *path = _pathAtRead ? _pathAtRead() : nil;
    // Without isDirectory:, NSURL stats the path to find out.
    NSURL *url = path ? [NSURL fileURLWithPath:path isDirectory:NO] : _fileURL;
    self.urlAtRead = url;
    return url;
}

- (id)pasteboardPropertyListForType:(NSPasteboardType)type {
    if ([type isEqualToString:SimPlaylistPasteboardType]) {
        return _internalData;
    }
    return [[self urlForReading] pasteboardPropertyListForType:type];
}

@end
