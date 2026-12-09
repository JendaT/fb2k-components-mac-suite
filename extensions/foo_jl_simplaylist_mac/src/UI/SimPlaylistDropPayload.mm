//
//  SimPlaylistDropPayload.mm
//  foo_simplaylist_mac
//

#import "SimPlaylistDropPayload.h"
#include "../../../../shared/jl_pasteboard.h"

NSPasteboardType const SimPlaylistPasteboardType = @"com.foobar2000.simplaylist.rows";
NSPasteboardType const TidalBrowserPasteboardType = @"com.foobar2000.tidal.browser.rows";
NSPasteboardType const Fb2kLocationPasteboardType = @"com.foobar2000.location";
NSPasteboardType const Fb2kLocationsPasteboardType = @"com.foobar2000.locations";

static void appendFb2kLocation(id entry, NSMutableArray<NSString *> *paths, NSMutableArray<NSNumber *> *subsongs) {
    if (![entry isKindOfClass:[NSArray class]] || [(NSArray *)entry count] < 2) return;
    id path = ((NSArray *)entry)[0];
    id subsong = ((NSArray *)entry)[1];
    if (![path isKindOfClass:[NSString class]] || [(NSString *)path length] == 0 ||
        ![subsong isKindOfClass:[NSNumber class]]) return;
    [paths addObject:path];
    [subsongs addObject:subsong];
}

static BOOL readFb2kLocations(NSPasteboard *pb, NSMutableArray<NSString *> *paths, NSMutableArray<NSNumber *> *subsongs) {
    BOOL multiple = [pb.types containsObject:Fb2kLocationsPasteboardType];
    NSPasteboardType type = multiple ? Fb2kLocationsPasteboardType : Fb2kLocationPasteboardType;
    NSData *data = [pb dataForType:type];
    id plist = data ? [NSPropertyListSerialization propertyListWithData:data options:NSPropertyListImmutable
                                                                 format:nil error:nil] : nil;
    if (multiple) {
        if (![plist isKindOfClass:[NSArray class]]) return NO;
        for (id entry in (NSArray *)plist) {
            appendFb2kLocation(entry, paths, subsongs);
        }
    } else {
        appendFb2kLocation(plist, paths, subsongs);
    }
    return paths.count > 0;
}

@interface SimPlaylistDropPayload ()
@property (nonatomic, readwrite) SimPlaylistDropKind kind;
@property (nonatomic, readwrite, strong, nullable) id capture;
@property (nonatomic, readwrite) BOOL move;
@property (nonatomic, readwrite, strong) NSArray<NSString *> *paths;
@property (nonatomic, readwrite, strong) NSArray<NSNumber *> *subsongs;
@property (nonatomic, readwrite, strong) NSArray<NSURL *> *urls;
@property (nonatomic, readwrite, strong) NSArray<NSString *> *notes;
@property (nonatomic, readwrite, strong) NSArray<NSString *> *debugNotes;
@end

@implementation SimPlaylistDropPayload

- (instancetype)initWithKind:(SimPlaylistDropKind)kind notes:(NSArray<NSString *> *)notes {
    self = [super init];
    if (self) {
        _kind = kind;
        _paths = @[];
        _subsongs = @[];
        _urls = @[];
        _notes = [notes copy];
        _debugNotes = @[];
    }
    return self;
}

// Remote-URL schemes accepted for plain-text drops. Single source for the view's hover and this read.
+ (BOOL)isSupportedURLString:(NSString *)str {
    return [str hasPrefix:@"http://"] || [str hasPrefix:@"https://"] ||
           [str hasPrefix:@"tidal://"] ||
           [str hasPrefix:@"soundcloud://"] || [str hasPrefix:@"mixcloud://"];
}

// The unarchiver's class allowlist restricts which classes may appear, not
// where: a crafted pasteboard can still deliver an NSArray root, NSString
// indices or NSNumber paths, and typed sends on them would throw an uncaught
// unrecognized-selector exception. Accept only the exact shape
// {sourcePlaylist: NSNumber >= 0, sourceRef: NSString, indices: [NSNumber >= 0],
// paths: [NSString]}, sourceRef and paths being optional.
// Array sizes are capped to bound the drop handler's work on a hostile payload.
// The drop handler uses only the paths: without a snapshot, sourcePlaylist,
// sourceRef and indices name another process's playlists, not ours.
+ (NSDictionary *)validatedInternalData:(id)unarchived {
    static const NSUInteger kMaxDragEntries = 1000000;
    if (![unarchived isKindOfClass:[NSDictionary class]]) return nil;
    NSDictionary *dict = unarchived;
    id sourcePlaylist = dict[@"sourcePlaylist"];
    id indices = dict[@"indices"];
    id paths = dict[@"paths"];
    if (sourcePlaylist && (![sourcePlaylist isKindOfClass:[NSNumber class]] ||
                           [sourcePlaylist integerValue] < 0)) return nil;
    id sourceRef = dict[@"sourceRef"];
    if (sourceRef && ![sourceRef isKindOfClass:[NSString class]]) return nil;
    if (indices) {
        if (!sourcePlaylist) return nil;  // indices are meaningless without a source
        if (![indices isKindOfClass:[NSArray class]]) return nil;
        if ([(NSArray *)indices count] > kMaxDragEntries) return nil;
        for (id v in (NSArray *)indices) {
            if (![v isKindOfClass:[NSNumber class]]) return nil;
            NSInteger idx = [v integerValue];
            if (idx < 0 || idx >= NSNotFound) return nil;
        }
    }
    if (paths) {
        if (![paths isKindOfClass:[NSArray class]]) return nil;
        if ([(NSArray *)paths count] > kMaxDragEntries) return nil;
        for (id v in (NSArray *)paths) {
            if (![v isKindOfClass:[NSString class]]) return nil;
        }
    }
    return dict;
}

// This is the archived payload that Playlist Organizer and Queue Manager read.
+ (NSDictionary *)dragDataWithSourcePlaylist:(NSInteger)sourcePlaylist
                                   sourceRef:(NSString *)sourceRef
                                     indices:(NSIndexSet *)indices
                                       paths:(NSArray<NSString *> *)paths {
    return [self dragDataWithSourcePlaylist:sourcePlaylist
                                  sourceRef:sourceRef
                                    indices:indices
                                      paths:paths
                            archivesIndices:YES];
}

+ (NSDictionary *)dragDataWithSourcePlaylist:(NSInteger)sourcePlaylist
                                   sourceRef:(NSString *)sourceRef
                                     indices:(NSIndexSet *)indices
                                       paths:(NSArray<NSString *> *)paths
                             archivesIndices:(BOOL)archivesIndices {
    NSMutableDictionary *dragData = [NSMutableDictionary dictionary];
    dragData[@"sourcePlaylist"] = @(sourcePlaylist);
    // The same playlist by identity, for a reader that holds it past the next tab change.
    if (sourceRef) dragData[@"sourceRef"] = sourceRef;

    // D220: an empty array, the key kept, from a bound panel whose playlist isn't active, as plorg reads indices against the
    // active playlist.
    NSMutableArray<NSNumber *> *rowNumbers = [NSMutableArray array];
    if (archivesIndices) {
        [indices enumerateIndexesUsingBlock:^(NSUInteger idx, BOOL *stop) {
            [rowNumbers addObject:@(idx)];
        }];
    }
    dragData[@"indices"] = rowNumbers;

    if (paths && paths.count > 0) {
        dragData[@"paths"] = paths;
    }
    return dragData;
}

// Plist types only, so secure coding is safe; the unarchive side is already class-restricted.
+ (NSData *)internalDataForDragData:(NSDictionary *)dragData error:(NSError **)error {
    return [NSKeyedArchiver archivedDataWithRootObject:dragData requiringSecureCoding:YES error:error];
}

+ (instancetype)payloadFromPasteboard:(NSPasteboard *)pb
                         localCapture:(id)snapshot
                        localDragData:(NSDictionary *)localDragData
                           optionHeld:(BOOL)optionKeyHeld {
    // A drag from a view in this process (reorder, copy or move): the receiver
    // works out which from the snapshot, whichever playlist is showing by now.
    if (snapshot) {
        // Option key = copy, otherwise move (same check as the view's hover)
        SimPlaylistDropPayload *drop = [[self alloc] initWithKind:SimPlaylistDropKindCapture notes:@[]];
        drop.capture = snapshot;
        drop.move = !optionKeyHeld;
        return drop;
    }

    NSMutableArray<NSString *> *notes = [NSMutableArray array];

    // The JL entity list (shared/jl_pasteboard.h, D219): another component's drag, in its order, each track's exact
    // subsong. A drag from a view in this process has one only with a capture, which went first. All on this Mac: the
    // locations as they are, as foobar2000's locations are; otherwise imported as URLs, in this order. Nothing read: on to
    // the next type. No location is printed.
    if (std::optional<jl_pb::OrderedDrop> entities = jl_pb::readEntities(pb)) {
        if (entities->locations.count > 0) {
            NSString *leftOut = entities->rejected > 0
                                    ? [NSString stringWithFormat:@", %lu left out", (unsigned long)entities->rejected]
                                    : @"";
            [notes addObject:[NSString stringWithFormat:@"[SimPlaylist] Entity list drop: %lu tracks%@",
                                                        (unsigned long)entities->locations.count, leftOut]];
            if (entities->allLocal) {
                SimPlaylistDropPayload *drop = [[self alloc] initWithKind:SimPlaylistDropKindLocations notes:notes];
                drop.paths = entities->locations;
                drop.subsongs = entities->subsongs;
                return drop;
            }
            NSMutableArray<NSURL *> *urls = [NSMutableArray arrayWithCapacity:entities->locations.count];
            for (NSString *location in entities->locations) {
                NSURL *url = [NSURL URLWithString:location];
                if (url) [urls addObject:url];
            }
            if (urls.count > 0) {
                SimPlaylistDropPayload *drop = [[self alloc] initWithKind:SimPlaylistDropKindOrderedURLs notes:notes];
                drop.urls = urls;
                return drop;
            }
        } else if (entities->rejected > 0) {
            [notes addObject:@"[SimPlaylist] Ignoring entity list drop with unexpected shape"];
        }
        // Fall through to other handlers if no entity could be read
    }

    // No snapshot: another process's payload, or one whose capture failed. Copy only.
    NSDictionary *dragData = localDragData;
    if (!dragData && [pb.types containsObject:SimPlaylistPasteboardType]) {
        NSData *data = [pb dataForType:SimPlaylistPasteboardType];
        if (data) {
            NSError *unarchiveError = nil;
            id unarchived = [NSKeyedUnarchiver unarchivedObjectOfClasses:
                             [NSSet setWithObjects:[NSDictionary class], [NSArray class], [NSNumber class], [NSString class], nil]
                                                                fromData:data
                                                                   error:&unarchiveError];
            if (!unarchived) {
                [notes addObject:[NSString stringWithFormat:@"[SimPlaylist] Drag data unarchive failed: %@",
                                                            unarchiveError.localizedDescription ?: @"unknown"]];
            }
            dragData = [self validatedInternalData:unarchived];
            if (unarchived && !dragData) {
                [notes addObject:@"[SimPlaylist] Ignoring drag data with unexpected shape"];
            }
        }
    }

    if (dragData) {
        NSArray<NSString *> *paths = dragData[@"paths"];
        SimPlaylistDropPayload *drop = [[self alloc] initWithKind:paths.count > 0 ? SimPlaylistDropKindPaths : SimPlaylistDropKindNothing
                                                            notes:notes];
        drop.debugNotes = @[[NSString stringWithFormat:@"[SimPlaylist] DROP without snapshot: paths=%lu", (unsigned long)paths.count]];
        if (paths.count > 0) drop.paths = paths;
        return drop;
    }

    // Tidal browser drop: its legacy rows, item 0's, until TIDAL writes the entity list (D219).
    if ([pb.types containsObject:TidalBrowserPasteboardType]) {
        NSArray<NSString *> *urlStrings = jl_pb::readLegacyTidal(pb);
        if (urlStrings.count > 0) {
            [notes addObject:[NSString stringWithFormat:@"[SimPlaylist] Tidal browser drop: %lu tracks", (unsigned long)urlStrings.count]];

            NSMutableArray<NSURL *> *urls = [NSMutableArray array];
            for (NSString *urlStr in urlStrings) {
                NSURL *url = [NSURL URLWithString:urlStr];
                if (url) {
                    [urls addObject:url];
                }
            }

            // The browser already ordered these (albums in list order,
            // a playlist in playlist order); a Finder-style sort by
            // album artist and album would undo it.
            if (urls.count > 0) {
                SimPlaylistDropPayload *drop = [[self alloc] initWithKind:SimPlaylistDropKindOrderedURLs notes:notes];
                drop.urls = urls;
                return drop;
            }
        }
        // Fall through to other handlers if Tidal data couldn't be read
    }

    // Preferred over the file URL: paths are already in fb2k form.
    if ([pb.types containsObject:Fb2kLocationsPasteboardType] ||
        [pb.types containsObject:Fb2kLocationPasteboardType]) {
        NSMutableArray<NSString *> *paths = [NSMutableArray array];
        NSMutableArray<NSNumber *> *subsongs = [NSMutableArray array];
        if (readFb2kLocations(pb, paths, subsongs)) {
            [notes addObject:[NSString stringWithFormat:@"[SimPlaylist] fb2k locations drop: %lu tracks", (unsigned long)paths.count]];
            SimPlaylistDropPayload *drop = [[self alloc] initWithKind:SimPlaylistDropKindLocations notes:notes];
            drop.paths = paths;
            drop.subsongs = subsongs;
            return drop;
        }
        [notes addObject:@"[SimPlaylist] Ignoring fb2k locations drop with unexpected shape"];
    }

    // File drop from Finder or media library
    if ([pb.types containsObject:NSPasteboardTypeFileURL]) {
        NSArray *urls = [pb readObjectsForClasses:@[[NSURL class]]
                                          options:@{NSPasteboardURLReadingFileURLsOnlyKey: @YES}];
        SimPlaylistDropPayload *drop = [[self alloc] initWithKind:urls.count > 0 ? SimPlaylistDropKindURLs : SimPlaylistDropKindNothing
                                                            notes:notes];
        if (urls.count > 0) drop.urls = urls;
        return drop;
    }

    // Web URL drop (e.g., from Cloud Browser)
    if ([pb.types containsObject:NSPasteboardTypeURL]) {
        NSArray *urls = [pb readObjectsForClasses:@[[NSURL class]] options:nil];
        if (urls.count > 0) {
            // Log scheme only — full URLs may carry signed query parameters
            [notes addObject:[NSString stringWithFormat:@"[SimPlaylist] received URL drop, scheme: %@",
                                                        [urls[0] scheme] ?: @"unknown"]];
        }
        SimPlaylistDropPayload *drop = [[self alloc] initWithKind:urls.count > 0 ? SimPlaylistDropKindURLs : SimPlaylistDropKindNothing
                                                            notes:notes];
        if (urls.count > 0) drop.urls = urls;
        return drop;
    }

    // Plain text URL drop
    if ([pb.types containsObject:NSPasteboardTypeString]) {
        NSString *str = [pb stringForType:NSPasteboardTypeString];
        NSMutableArray<NSURL *> *urls = [NSMutableArray array];
        if ([self isSupportedURLString:str]) {
            // Handle multi-line URL strings (e.g., multiple tidal:// tracks)
            NSArray<NSString *> *lines = [str componentsSeparatedByString:@"\n"];
            for (NSString *line in lines) {
                NSString *trimmed = [line stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
                if (trimmed.length > 0) {
                    NSURL *url = [NSURL URLWithString:trimmed];
                    if (url) {
                        // Log scheme only — full URLs may carry signed query parameters
                        if (urls.count == 0) {
                            [notes addObject:[NSString stringWithFormat:@"[SimPlaylist] received string URL drop, scheme: %@",
                                                                        url.scheme ?: @"unknown"]];
                        }
                        [urls addObject:url];
                    }
                }
            }
        }
        SimPlaylistDropPayload *drop = [[self alloc] initWithKind:urls.count > 0 ? SimPlaylistDropKindURLs : SimPlaylistDropKindNothing
                                                            notes:notes];
        if (urls.count > 0) drop.urls = urls;
        return drop;
    }

    return notes.count > 0 ? [[self alloc] initWithKind:SimPlaylistDropKindRefused notes:notes] : nil;
}

@end
