//
//  DragSourceBuilder.mm
//  foo_simplaylist_mac
//
//  See DragSourceBuilder.h. Moved from SimPlaylistView.mm's -buildDragStart: and SimPlaylistController.mm's
//  -playlistView:filePathsForPlaylistIndices:hostStats:.
//

#import "DragSourceBuilder.h"

#include "../fb2k_sdk.h"
#import "../Core/PlaylistCommands.h"
#include "../Core/VolumeLocality.h"
#import "../UI/SimPlaylistDragItem.h"
#import "../UI/SimPlaylistDropPayload.h"
#include "../../../../shared/jl_pasteboard.h"
#include "ComponentInfo.h"
#include "DragNativePath.h"
#include "SDKGuard.h"
#include "SdkPlaylistHost.h"

#include <vector>

namespace {

// The file paths of the capture's tracks, in its order, and what the host keeps in memory for each one's file, its size
// and modification time, and each one's subsong, in the same order. A track with no path, or one that isn't valid UTF-8,
// is left out, with its stats and subsong. The capture holds the tracks at the given indices that were in range when the
// drag began, which are the ones the controller read again for the paths before: one walk of them now gives all three.
NSArray<NSString *> *dragPathsOf(const simplaylist::DragCapture &capture, std::vector<simplaylist::HostFileStats> &stats,
                                 std::vector<uint32_t> &subsongs) {
    stats.clear();
    subsongs.clear();
    if (!capture.tracks) return nil;
    const metadb_handle_list &handles = simplaylist::handlesOf(*capture.tracks);
    const t_size count = handles.get_count();

    NSMutableArray<NSString *> *paths = [NSMutableArray arrayWithCapacity:count];
    stats.reserve(count);
    subsongs.reserve(count);

    for (t_size i = 0; i < count; i++) {
        const metadb_handle_ptr &handle = handles[i];
        const char* path = handle->get_path();
        if (path) {
            // nil on invalid UTF-8 — addObject:nil would throw at drag start
            NSString *pathStr = [NSString stringWithUTF8String:path];
            if (pathStr) {
                [paths addObject:pathStr];
                // What the host last saw of the file, from memory: no file access.
                const t_filestats seen = handle->get_filestats();
                stats.push_back({seen.m_size, seen.m_timestamp});
                subsongs.push_back(handle->get_subsong_index());
            }
        }
    }

    return paths;
}

// The drag's entity list: one track per path, in the capture's order, its location the host's path and its exact subsong,
// SimPlaylist's layout element GUID as the writer (dragTrackEntities). nil with no path, so the drag's item declares no
// kEntities.
NSArray *dragEntitiesOf(NSArray<NSString *> *paths, const std::vector<uint32_t> &subsongs) {
    NSString *source = [NSString stringWithUTF8String:simplaylist::componentGuidText().c_str()];
    return simplaylist::dragTrackEntities(source, @"track", paths, subsongs, nil);
}

}  // namespace

NSArray *simplaylist::dragTrackEntities(NSString *source, NSString *kind, NSArray<NSString *> *locations,
                                        const std::vector<uint32_t> &subsongs, NSArray<NSString *> *ids) {
    if (locations.count == 0 || locations.count != subsongs.size() || (ids && ids.count != locations.count)) return nil;
    std::vector<jl_pb::Entity> entities;
    entities.reserve(locations.count);
    for (NSUInteger at = 0; at < locations.count; at++) {
        jl_pb::Entity entity;
        entity.source = source;
        entity.kind = kind;
        if (ids && ids[at].length > 0) entity.identifier = ids[at];
        entity.location = locations[at];
        entity.subsong = subsongs[at];
        entity.ordinal = at;
        entities.push_back(entity);
    }
    return jl_pb::entitiesPlist(jl_pb::newDragId(), entities);
}

SimPlaylistDragSource *simplaylist::buildDragSource(NSIndexSet *indices, SimPlaylistDragCapture *capture,
                                                    NSInteger sourcePlaylist, NSString *sourceRef, bool archivesIndices,
                                                    bool debugRendering) {
    // Capture file paths for Finder and for readers of the archived payload, and what the host keeps for each file
    std::vector<simplaylist::HostFileStats> hostStats;
    std::vector<uint32_t> subsongs;
    NSArray<NSString *> *paths = capture ? dragPathsOf([capture capture], hostStats, subsongs) : nil;
    if (debugRendering) {
        FB2K_console_formatter() << "[SimPlaylist] DRAG START: sourcePlaylist=" << sourcePlaylist
                                 << ", indices=" << indices.count
                                 << ", paths=" << (paths ? paths.count : 0);
    }

    // The selected row indices, the source playlist, AND the file paths (SimPlaylistDropPayload). The indices as an empty
    // array from a bound panel off the active playlist (D220).
    NSDictionary *dragData = [SimPlaylistDropPayload dragDataWithSourcePlaylist:sourcePlaylist
                                                                      sourceRef:sourceRef
                                                                        indices:indices
                                                                          paths:paths
                                                                archivesIndices:archivesIndices];

    // Build file URLs for Finder compatibility. This loop walks the entire selection on the main
    // thread, and a share that isn't answering doesn't let a stat come back, so nothing here touches
    // a volume that isn't local, or follows a symlink that may lead to one: Finder reports a file
    // that's gone. dragNativePath says why it's not g_get_native_path here, and docs/DEVLOG.md what
    // else was found to stat a file.
    NSMutableArray<id<NSPasteboardWriting>> *fileWriters = [NSMutableArray array];
    __block BOOL promisesFileURLs = NO;
    SimPlaylistDragReads *dragReads = [[SimPlaylistDragReads alloc] init];
    NSArray<NSString *> *dragPaths = dragData[@"paths"];
    if (dragPaths) {
        // Each path's stats, by its place: none for one the delegate gave no stats for.
        const std::vector<simplaylist::HostFileStats> *statsByPath = hostStats.size() == dragPaths.count ? &hostStats : nullptr;
        simplaylist::runGuarded("Drag path resolution", ^{
            const std::vector<simplaylist::MountedVolume> volumes = simplaylist::mountedVolumes();
            filesystem::ptr reuse;
            for (NSUInteger at = 0; at < dragPaths.count; at++) {
                NSString *path = dragPaths[at];
                pfc::string8 nativePath;
                if (!simplaylist::dragNativePath(path.UTF8String, nativePath, reuse)) continue;
                const simplaylist::DragOffer offer = simplaylist::dragOfferForTrack(path.UTF8String, nativePath.c_str(), volumes);
                // Missing entries cost no NSString or NSURL.
                if (offer == simplaylist::DragOffer::leaveOut) continue;
                NSString *posix = [NSString stringWithUTF8String:nativePath.c_str()];
                if (!posix) continue;
                // Without isDirectory:, NSURL stats the path to find out.
                NSURL *url = [NSURL fileURLWithPath:posix isDirectory:NO];
                if (!url) continue;
                if (offer == simplaylist::DragOffer::url) {
                    [fileWriters addObject:url];
                } else {
                    const simplaylist::HostFileStats stats = statsByPath ? (*statsByPath)[at] : simplaylist::HostFileStats();
                    [fileWriters addObject:simplaylist::dragPromise(path, url, stats, dragReads)];
                    promisesFileURLs = YES;
                }
            }
        });
    }

    // The same tracks as the JL entity list, for the drag's one item: another component's drop keeps their order and
    // exact subsongs (D219). Every path the payload has, as a drop in this process takes the capture instead.
    NSArray *entitiesPlist = dragEntitiesOf(paths, subsongs);

    // Archive internal data for pasteboard
    NSError *archiveError = nil;
    NSData *internalData = [SimPlaylistDropPayload internalDataForDragData:dragData error:&archiveError];
    if (!internalData) {
        FB2K_console_formatter() << "[SimPlaylist] Drag data archive failed: "
                                 << (archiveError.localizedDescription.UTF8String ?: "unknown");
    }

    return [[SimPlaylistDragSource alloc] initWithDragData:dragData
                                              internalData:internalData
                                             entitiesPlist:entitiesPlist
                                               fileWriters:fileWriters
                                                     reads:dragReads
                                                  promised:promisesFileURLs
                                                   capture:capture];
}
