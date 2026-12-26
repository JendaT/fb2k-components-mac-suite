//
//  SimPlaylistDropPayload.mm
//  foo_simplaylist_mac
//

#import "SimPlaylistDropPayload.h"
#import "SimPlaylistPasteboardReader.h"
#include "../../../../shared/mac/Bridge.h"
#include "simplaylist/DropPlan.h"

using jl::simplaylist::DropPlan;

NSPasteboardType const SimPlaylistPasteboardType = @"com.foobar2000.simplaylist.rows";
NSPasteboardType const TidalBrowserPasteboardType = @"com.foobar2000.tidal.browser.rows";
NSPasteboardType const Fb2kLocationPasteboardType = @"com.foobar2000.location";
NSPasteboardType const Fb2kLocationsPasteboardType = @"com.foobar2000.locations";

static_assert(SimPlaylistDropKindNothing == (NSInteger)DropPlan::Kind::Nothing &&
              SimPlaylistDropKindCapture == (NSInteger)DropPlan::Kind::Capture &&
              SimPlaylistDropKindPaths == (NSInteger)DropPlan::Kind::Paths &&
              SimPlaylistDropKindOrderedURLs == (NSInteger)DropPlan::Kind::OrderedUrls &&
              SimPlaylistDropKindURLs == (NSInteger)DropPlan::Kind::Urls &&
              SimPlaylistDropKindLocations == (NSInteger)DropPlan::Kind::Locations &&
              SimPlaylistDropKindRefused == (NSInteger)DropPlan::Kind::Refused);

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

namespace {

NSArray<NSNumber *> *numbersOf(const std::vector<std::uint32_t> &values) {
    NSMutableArray<NSNumber *> *out = [NSMutableArray arrayWithCapacity:values.size()];
    for (const std::uint32_t value : values) [out addObject:@(value)];
    return out;
}

}  // namespace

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

+ (BOOL)isSupportedURLString:(NSString *)str {
    return jl::simplaylist::isSupportedUrlText(jl::str(str));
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
    simplaylist::PasteboardReader<> reader(pb, localDragData);
    std::optional<DropPlan> plan = jl::simplaylist::planDrop(reader, snapshot != nil, optionKeyHeld);
    if (!plan) return nil;
    SimPlaylistDropPayload *drop = [[self alloc] initWithKind:(SimPlaylistDropKind)plan->kind notes:jl::ns(plan->notes)];
    if (plan->kind == DropPlan::Kind::Capture) drop.capture = snapshot;
    drop.move = plan->move;
    drop.paths = jl::ns(plan->paths);
    drop.subsongs = numbersOf(plan->subsongs);
    drop.urls = reader.urls;
    drop.debugNotes = jl::ns(plan->debugNotes);
    return drop;
}

@end
