//
//  DragSourceBuilder.mm
//  foo_simplaylist_mac
//
//  See DragSourceBuilder.h. core/simplaylist/DragPlan.h decides what goes in; the pasteboard's objects are made here.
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
#include "simplaylist/fb2k/DragTracks.h"
#include "../Core/CoreNames.h"

#include <vector>

namespace {

std::string textOf(NSString *text) { return text.UTF8String ?: ""; }
NSString *stringFrom(const std::string &text) { return [NSString stringWithUTF8String:text.c_str()]; }

// nil for none, so the drag's item declares no kEntities.
NSArray *plistOf(const std::vector<jl::drag::Entity> &entities) {
    if (entities.empty()) return nil;
    std::vector<jl_pb::Entity> written;
    written.reserve(entities.size());
    for (const jl::drag::Entity &from : entities) {
        jl_pb::Entity entity;
        entity.source = stringFrom(from.source);
        entity.kind = stringFrom(from.kind);
        if (from.identifier) entity.identifier = stringFrom(*from.identifier);
        if (from.location) entity.location = stringFrom(*from.location);
        entity.subsong = from.subsong;
        entity.ordinal = from.ordinal;
        written.push_back(entity);
    }
    return jl_pb::entitiesPlist(jl_pb::newDragId(), written);
}

}  // namespace

NSArray *simplaylist::dragTrackEntities(NSString *source, NSString *kind, NSArray<NSString *> *locations,
                                        const std::vector<uint32_t> &subsongs, NSArray<NSString *> *ids) {
    if (locations.count != subsongs.size()) return nil;
    std::vector<DragTrack> tracks;
    for (NSString *location in locations) tracks.push_back({textOf(location), {}, subsongs[tracks.size()]});
    std::vector<std::string> names;
    for (NSString *name in ids) names.push_back(textOf(name));
    return plistOf(dragEntities(textOf(source), textOf(kind), tracks, ids ? &names : nullptr));
}

SimPlaylistDragSource *simplaylist::buildDragSource(NSIndexSet *indices, SimPlaylistDragCapture *capture,
                                                    NSInteger sourcePlaylist, NSString *sourceRef, bool archivesIndices,
                                                    bool debugRendering) {
    const bool read = capture && [capture capture].tracks;
    return buildDragSource(indices, read ? std::optional(dragTracksOf(*[capture capture].tracks)) : std::nullopt, capture,
                           sourcePlaylist, sourceRef, archivesIndices, debugRendering);
}

SimPlaylistDragSource *simplaylist::buildDragSource(NSIndexSet *indices, std::optional<std::vector<DragTrack>> read, id capture,
                                                    NSInteger sourcePlaylist, NSString *sourceRef, bool archivesIndices,
                                                    bool debugRendering) {
    // Capture file paths for Finder and for readers of the archived payload, and what the host keeps for each file
    std::vector<DragTrack> tracks;
    NSMutableArray<NSString *> *paths = nil;
    if (read) {
        tracks = std::move(*read);
        paths = [NSMutableArray arrayWithCapacity:tracks.size()];
        for (const DragTrack &track : tracks) [paths addObject:stringFrom(track.path)];
    }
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
    BOOL promisesFileURLs = NO;
    SimPlaylistDragReads *dragReads = [[SimPlaylistDragReads alloc] init];
    std::vector<DragFile> files;
    std::vector<DragFile> *planned = &files;
    simplaylist::runGuarded("Drag path resolution", ^{
        const std::vector<MountedVolume> volumes = simplaylist::mountedVolumes();
        const auto reuse = std::make_shared<filesystem::ptr>();
        planDragFiles(
            tracks,
            [&](const std::string &path) -> std::optional<std::string> {
                pfc::string8 native;
                if (!dragNativePath(path.c_str(), native, *reuse)) return std::nullopt;
                return std::string(native.c_str());
            },
            [&](const std::string &path, const std::string &native) {
                return simplaylist::dragOfferForTrack(path.c_str(), native.c_str(), volumes);
            },
            *planned);
    });
    for (const DragFile &file : files) {
        // Without isDirectory:, NSURL stats the path to find out.
        NSURL *url = [NSURL fileURLWithPath:stringFrom(file.nativePath) isDirectory:NO];
        if (!url) continue;
        if (!file.promised) {
            [fileWriters addObject:url];
        } else {
            [fileWriters addObject:simplaylist::dragPromise(paths[file.track], url, tracks[file.track].stats, dragReads)];
            promisesFileURLs = YES;
        }
    }

    // The same tracks as the JL entity list, for the drag's one item: another component's drop keeps their order and
    // exact subsongs (D219). Every path the payload has, as a drop in this process takes the capture instead.
    // SimPlaylist's layout element is the writer.
    NSArray *entitiesPlist = plistOf(dragEntities(componentGuidText(), "track", tracks, nullptr));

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
