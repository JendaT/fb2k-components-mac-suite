//
//  QueueDropParser.mm
//  foo_jl_queue_manager
//

#import "QueueDropParser.h"

JL_COMPONENT_BEGIN(queue_manager)

std::optional<PlaylistRows> playlistRowsFromDrag(NSData* data) {
    if (!data) return std::nullopt;

    NSSet* classes = [NSSet setWithObjects:[NSDictionary class], [NSArray class],
                      [NSNumber class], [NSString class], nil];
    NSError* error = nil;
    id decoded = [NSKeyedUnarchiver unarchivedObjectOfClasses:classes
                                                     fromData:data
                                                        error:&error];
    if (![decoded isKindOfClass:[NSDictionary class]]) return std::nullopt;
    NSDictionary* dragData = decoded;

    id indices = dragData[@"indices"];
    if (![indices isKindOfClass:[NSArray class]] || [indices count] == 0) return std::nullopt;

    PlaylistRows dragged;
    for (id entry in (NSArray*)indices) {
        if (![entry isKindOfClass:[NSNumber class]]) return std::nullopt;
        dragged.rows.push_back([entry unsignedLongValue]);
    }

    id sourcePlaylist = dragData[@"sourcePlaylist"];
    if ([sourcePlaylist isKindOfClass:[NSNumber class]]) {
        dragged.playlist = [sourcePlaylist unsignedLongValue];
    }
    return dragged;
}

JL_COMPONENT_END
