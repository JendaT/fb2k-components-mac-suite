//
//  SimPlaylistDropPayload.mm
//  foo_simplaylist_mac
//

#import "SimPlaylistDropPayload.h"
#include "../../../../shared/jl_pasteboard.h"
#include "../../../../shared/mac/Bridge.h"
#include "simplaylist/DropPlan.h"

using jl::simplaylist::DropPlan;
using jl::simplaylist::DropReader;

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

NSArray<NSURL *> *urlsOf(const std::vector<std::string> &addresses) {
    NSMutableArray<NSURL *> *out = [NSMutableArray arrayWithCapacity:addresses.size()];
    for (const std::string &address : addresses) {
        if (NSURL *url = [NSURL URLWithString:jl::ns(address)]) [out addObject:url];
    }
    return out;
}

class PasteboardReader final : public DropReader {
public:
    PasteboardReader(NSPasteboard *pasteboard, NSDictionary *localDragData) : _pb(pasteboard), _localDragData(localDragData) {}

    // The files or web URLs taken, as the pasteboard gave them: a file's may name it by reference.
    NSArray<NSURL *> *urls = nil;

    std::optional<jl::drag::OrderedDrop> entities() override {
        const std::optional<jl_pb::OrderedDrop> read = jl_pb::readEntities(_pb);
        if (!read) return std::nullopt;
        jl::drag::OrderedDrop out;
        out.locations = jl::strs(read->locations);
        for (NSNumber *subsong in read->subsongs) out.subsongs.push_back(subsong.unsignedIntValue);
        out.allLocal = read->allLocal;
        out.rejected = read->rejected;
        return out;
    }

    // The source view's, else the archived one.
    std::optional<Payload> payload() override {
        if (_localDragData) return Payload{.paths = jl::strs(_localDragData[@"paths"])};
        NSData *data = offers(SimPlaylistPasteboardType) ? [_pb dataForType:SimPlaylistPasteboardType] : nil;
        if (!data) return std::nullopt;
        NSError *error = nil;
        id unarchived = [NSKeyedUnarchiver unarchivedObjectOfClasses:[NSSet setWithObjects:[NSDictionary class], [NSArray class],
                                                                                           [NSNumber class], [NSString class], nil]
                                                            fromData:data
                                                               error:&error];
        if (!unarchived) return Payload{.state = Payload::State::Unreadable, .error = jl::str(error.localizedDescription ?: @"unknown")};
        NSDictionary *valid = [SimPlaylistDropPayload validatedInternalData:unarchived];
        if (!valid) return Payload{.state = Payload::State::WrongShape};
        return Payload{.paths = jl::strs(valid[@"paths"])};
    }

    std::optional<std::vector<std::string>> tidalRows() override {
        if (!offers(TidalBrowserPasteboardType)) return std::nullopt;
        return jl::strs(jl_pb::readLegacyTidal(_pb));
    }

    std::optional<Locations> locations() override {
        const bool multiple = offers(Fb2kLocationsPasteboardType);
        if (!multiple && !offers(Fb2kLocationPasteboardType)) return std::nullopt;
        NSData *data = [_pb dataForType:multiple ? Fb2kLocationsPasteboardType : Fb2kLocationPasteboardType];
        id plist = data ? [NSPropertyListSerialization propertyListWithData:data options:NSPropertyListImmutable format:nil error:nil]
                        : nil;
        Locations out;
        if (!multiple) {
            append(plist, out);
        } else if ([plist isKindOfClass:[NSArray class]]) {
            for (id entry in (NSArray *)plist) append(entry, out);
        }
        return out;
    }

    std::optional<std::vector<std::string>> files() override {
        if (!offers(NSPasteboardTypeFileURL)) return std::nullopt;
        return keep([_pb readObjectsForClasses:@[[NSURL class]] options:@{NSPasteboardURLReadingFileURLsOnlyKey: @YES}]);
    }

    std::optional<std::vector<std::string>> webUrls() override {
        if (!offers(NSPasteboardTypeURL)) return std::nullopt;
        return keep([_pb readObjectsForClasses:@[[NSURL class]] options:nil]);
    }

    std::optional<std::string> text() override {
        if (!offers(NSPasteboardTypeString)) return std::nullopt;
        return jl::str([_pb stringForType:NSPasteboardTypeString]);
    }

private:
    bool offers(NSPasteboardType type) const { return [_pb.types containsObject:type]; }

    std::vector<std::string> keep(NSArray<NSURL *> *read) {
        urls = read;
        std::vector<std::string> out;
        for (NSURL *url in read) out.push_back(jl::str(url.absoluteString));
        return out;
    }

    // One [path, subsong].
    static void append(id entry, Locations &out) {
        if (![entry isKindOfClass:[NSArray class]] || [(NSArray *)entry count] < 2) return;
        id path = ((NSArray *)entry)[0];
        id subsong = ((NSArray *)entry)[1];
        if (![path isKindOfClass:[NSString class]] || [(NSString *)path length] == 0 || ![subsong isKindOfClass:[NSNumber class]]) return;
        out.paths.push_back(jl::str(path));
        out.subsongs.push_back([(NSNumber *)subsong unsignedIntValue]);
    }

    NSPasteboard *_pb;
    NSDictionary *_localDragData;
};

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
    PasteboardReader reader(pb, localDragData);
    std::optional<DropPlan> plan = jl::simplaylist::planDrop(reader, snapshot != nil, optionKeyHeld);
    if (!plan) return nil;
    SimPlaylistDropPayload *drop = [[self alloc] initWithKind:(SimPlaylistDropKind)plan->kind notes:jl::ns(plan->notes)];
    if (plan->kind == DropPlan::Kind::Capture) drop.capture = snapshot;
    drop.move = plan->move;
    drop.paths = jl::ns(plan->paths);
    drop.subsongs = numbersOf(plan->subsongs);
    drop.urls = reader.urls.count > 0 ? reader.urls : urlsOf(plan->urls);
    drop.debugNotes = jl::ns(plan->debugNotes);
    return drop;
}

@end
