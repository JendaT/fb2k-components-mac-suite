//
//  TabDropReader.mm
//  foo_jl_playlist_tabs
//

#import "TabDropReader.h"
#include "Bridge.h"
#include "../../../../shared/jl_pasteboard.h"

using namespace jl::playlist_tabs;

static NSPasteboardType const kSimPlaylistRows = @"com.foobar2000.simplaylist.rows";
// A property list: one [path, subsong], or an array of them
static NSPasteboardType const kFoobarLocation = @"com.foobar2000.location";
static NSPasteboardType const kFoobarLocations = @"com.foobar2000.locations";

namespace {

// A keyed archive of {sourcePlaylist: number, indices: [number]}, among other keys
DroppedRows simPlaylistRows(NSPasteboard *pasteboard) {
    NSData *data = [pasteboard dataForType:kSimPlaylistRows];
    if (!data) return {};
    NSSet *classes = [NSSet setWithObjects:[NSDictionary class], [NSArray class], [NSNumber class], [NSString class], nil];
    id read = [NSKeyedUnarchiver unarchivedObjectOfClasses:classes fromData:data error:nil];
    if (![read isKindOfClass:[NSDictionary class]]) return {};
    id source = ((NSDictionary *)read)[@"sourcePlaylist"], indices = ((NSDictionary *)read)[@"indices"];
    if (![indices isKindOfClass:[NSArray class]]) return {};
    DroppedRows out;
    if ([source isKindOfClass:[NSNumber class]]) out.playlist = [source unsignedLongLongValue];
    for (id row in (NSArray *)indices) {
        if ([row isKindOfClass:[NSNumber class]]) out.rows.push_back([row unsignedLongLongValue]);
    }
    return out;
}

void addLocation(id entry, std::vector<DroppedTrack> &out) {
    if (![entry isKindOfClass:[NSArray class]] || [(NSArray *)entry count] < 2) return;
    id path = ((NSArray *)entry)[0], subsong = ((NSArray *)entry)[1];
    if (![path isKindOfClass:[NSString class]] || [(NSString *)path length] == 0 || ![subsong isKindOfClass:[NSNumber class]]) return;
    out.push_back({jl::str(path), [(NSNumber *)subsong unsignedIntValue]});
}

std::vector<DroppedTrack> foobarLocations(NSPasteboard *pasteboard) {
    const BOOL several = [pasteboard.types containsObject:kFoobarLocations];
    NSData *data = [pasteboard dataForType:several ? kFoobarLocations : kFoobarLocation];
    id read = data ? [NSPropertyListSerialization propertyListWithData:data options:NSPropertyListImmutable format:nil error:nil] : nil;
    std::vector<DroppedTrack> out;
    if (!several) addLocation(read, out);
    else if ([read isKindOfClass:[NSArray class]]) for (id entry in (NSArray *)read) addLocation(entry, out);
    return out;
}

}  // namespace

NSArray<NSPasteboardType> *PlaylistTabsDropTypes(void) {
    return @[ kSimPlaylistRows, jl_pb::kEntities, kFoobarLocations, kFoobarLocation, NSPasteboardTypeFileURL ];
}

Drop PlaylistTabsReadDrop(NSPasteboard *pasteboard) {
    Drop out;
    out.rows = simPlaylistRows(pasteboard);
    if (!out.rows.rows.empty()) return out;
    if (const auto list = jl_pb::readEntities(pasteboard); list && list->locations.count > 0) {
        for (NSUInteger i = 0; i < list->locations.count; i++) {
            if (list->allLocal) out.tracks.push_back({jl::str(list->locations[i]), list->subsongs[i].unsignedIntValue});
            else out.places.push_back(jl::str(list->locations[i]));
        }
        return out;
    }
    out.tracks = foobarLocations(pasteboard);
    if (!out.tracks.empty()) return out;
    NSArray<NSURL *> *urls = [pasteboard readObjectsForClasses:@[ [NSURL class] ] options:@{NSPasteboardURLReadingFileURLsOnlyKey : @YES}];
    for (NSURL *url in urls) {
        if (url.path.length > 0) out.places.push_back(jl::str(url.path));
    }
    return out;
}
