//
//  TidalSyncPlanner.mm
//  foo_jl_tidal_mac
//
//  Also hosts the JLTidalSyncChange / JLTidalSyncReport value classes
//  (declared in TidalPlaylistSync.h) so the planner and its tests link
//  without the SDK-coupled sync engine.
//

#import "TidalSyncPlanner.h"
#import "TidalConvert.h"
#import "TidalSyncMap.h"

using jl::ns;
using jl::optStr;
using jl::str;

template <class Facade> static auto cores(NSArray *facades) {
    std::vector<std::remove_cvref_t<decltype(((Facade *)nil).core)>> result;
    result.reserve(facades.count);
    for (Facade *facade in facades) result.push_back(facade.core);
    return result;
}

static NSArray<JLTidalSyncChange *> *facades(const std::vector<tidal::SyncChange> &changes) {
    NSMutableArray<JLTidalSyncChange *> *result = [NSMutableArray arrayWithCapacity:changes.size()];
    for (const tidal::SyncChange &change : changes) [result addObject:[[JLTidalSyncChange alloc] initWithCore:change]];
    return [result copy];
}

static NSArray *objectsAt(const std::vector<std::size_t> &indexes, NSArray *objects) {
    NSMutableArray *result = [NSMutableArray arrayWithCapacity:indexes.size()];
    for (const std::size_t i : indexes) [result addObject:objects[i]];
    return [result copy];
}

#pragma mark - JLTidalSyncChange

@implementation JLTidalSyncChange {
    tidal::SyncChange _core;
}

- (instancetype)initWithCore:(tidal::SyncChange)core {
    self = [super init];
    if (self) _core = std::move(core);
    return self;
}

- (const tidal::SyncChange &)core { return _core; }

- (JLTidalSyncChangeType)changeType { return static_cast<JLTidalSyncChangeType>(_core.type); }
- (NSString *)playlistName { return ns(_core.playlistName); }
- (NSString *)previousName { return tidal::nsOrNil(_core.previousName); }
- (NSInteger)tracksAdded { return _core.tracksAdded; }
- (NSInteger)tracksRemoved { return _core.tracksRemoved; }
- (NSString *)tidalUUID { return tidal::nsOrNil(_core.tidalUuid); }
- (NSString *)playlistGUID { return tidal::nsOrNil(_core.playlistGuid); }
- (NSString *)skipDescription { return ns(tidal::skipDescription(_core.skipReason)); }

@end

#pragma mark - JLTidalSyncReport

@implementation JLTidalSyncReport {
    tidal::SyncReport _core;
}

- (instancetype)initWithChanges:(NSArray<JLTidalSyncChange *> *)changes unreadCount:(NSInteger)unreadCount {
    self = [super init];
    if (self) {
        _changes = [changes copy];
        _core = {cores<JLTidalSyncChange>(changes), unreadCount};
    }
    return self;
}

- (NSInteger)totalCreated { return _core.count(tidal::SyncChangeType::Create); }
- (NSInteger)totalRenamed { return _core.count(tidal::SyncChangeType::Rename); }
- (NSInteger)totalUpdated { return _core.count(tidal::SyncChangeType::Update); }
- (NSInteger)totalDeleted { return _core.count(tidal::SyncChangeType::Delete); }
- (NSInteger)totalUnlinked { return _core.count(tidal::SyncChangeType::Unlink); }
- (NSInteger)totalSkipped { return _core.count(tidal::SyncChangeType::Skip); }
- (NSInteger)totalUnchanged { return _core.count(tidal::SyncChangeType::Unchanged); }
- (NSInteger)unreadCount { return _core.unreadCount; }

- (NSString *)summary { return ns(_core.summary()); }
- (NSString *)messageForNoChanges:(NSString *)message { return ns(_core.messageForNoChanges(str(message))); }

@end

#pragma mark - JLTidalLocalPlaylist

@implementation JLTidalLocalPlaylist {
    tidal::LocalPlaylist _core;
}

- (instancetype)initWithIndex:(NSUInteger)index
                 playlistGUID:(NSString *)playlistGUID
                         name:(NSString *)name
                    itemCount:(NSInteger)itemCount {
    self = [super init];
    if (self) _core = {.index = index, .guid = optStr(playlistGUID), .name = str(name), .itemCount = itemCount};
    return self;
}

- (const tidal::LocalPlaylist &)core { return _core; }

- (NSUInteger)index { return _core.index; }
- (NSString *)playlistGUID { return tidal::nsOrNil(_core.guid); }
- (NSString *)name { return ns(_core.name); }
- (NSInteger)itemCount { return _core.itemCount; }

- (void)setTrackIDs:(NSSet<NSString *> *)trackIDs
      otherRowCount:(NSInteger)otherRowCount
      otherRowISRCs:(NSArray<NSString *> *)otherRowISRCs {
    _core.trackIds = tidal::textSet(trackIDs);
    _core.otherRowCount = otherRowCount;
    _core.otherRowIsrcs = jl::strs(otherRowISRCs);
}

@end

#pragma mark - JLTidalPullSnapshot

@implementation JLTidalPullSnapshot

- (tidal::PullSnapshot)core {
    tidal::PullSnapshot core{
        .playlists = cores<JLTidalPlaylist>(_playlists),
        .nameByUuid = tidal::textMap(_nameByUUID),
        .failedUuids = tidal::textSet(_failedUUIDs),
        .favoriteTracks = cores<JLTidalTrack>(_favoriteTracks),
        .favoriteTracksFailed = _favoriteTracksFailed ? true : false,
        .favoriteAlbums = cores<JLTidalAlbum>(_favoriteAlbums),
        .favoriteAlbumsFailed = _favoriteAlbumsFailed ? true : false,
        .localPlaylists = cores<JLTidalLocalPlaylist>(_localPlaylists),
    };
    for (NSString *uuid in _tracksByUUID) core.tracksByUuid[str(uuid)] = cores<JLTidalTrack>(_tracksByUUID[uuid]);
    if (_syncMap) core.entries = _syncMap.core.entries();
    return core;
}

@end

#pragma mark - JLTidalSyncPlanner

@implementation JLTidalSyncPlanner

+ (NSDictionary<NSString *, NSString *> *)playlistFolderPathsForTree:(JLTidalFolderTree *)tree {
    return tree ? tidal::dictionary(tidal::playlistFolderPaths(tree.core.folders)) : @{};
}

+ (NSDictionary<NSString *, NSString *> *)wantedNamesForSnapshot:(JLTidalPullSnapshot *)snapshot {
    return tidal::dictionary(tidal::wantedNames([snapshot core]));
}

+ (BOOL)linkLocalPlaylists:(NSArray<JLTidalLocalPlaylist *> *)localPlaylists
               wantedNames:(NSDictionary<NSString *, NSString *> *)wantedNames
                     inMap:(JLTidalSyncMap *)map {
    return tidal::linkLocalPlaylists(cores<JLTidalLocalPlaylist>(localPlaylists), tidal::textMap(wantedNames), map.core);
}

+ (NSDictionary<NSString *, NSString *> *)trackIDsByISRCForTracks:(NSArray<JLTidalTrack *> *)tracks {
    return tidal::dictionary(tidal::trackIdsByIsrc(cores<JLTidalTrack>(tracks)));
}

+ (NSArray<JLTidalLocalPlaylist *> *)localPlaylistsToDiffForSnapshot:(JLTidalPullSnapshot *)snapshot {
    return objectsAt(tidal::localPlaylistsToDiff([snapshot core]), snapshot.localPlaylists);
}

+ (NSArray<JLTidalSyncChange *> *)pullChangesForSnapshot:(JLTidalPullSnapshot *)snapshot {
    return facades(tidal::pullChanges([snapshot core]));
}

+ (BOOL)isEveryPlaylistOfSnapshot:(JLTidalPullSnapshot *)snapshot
               explainedByChanges:(NSArray<JLTidalSyncChange *> *)changes {
    return tidal::isEveryPlaylistExplained([snapshot core], cores<JLTidalSyncChange>(changes));
}

+ (NSInteger)unreadCountForSnapshot:(JLTidalPullSnapshot *)snapshot { return tidal::unreadCount([snapshot core]); }

+ (NSArray<JLTidalSyncChange *> *)pushChangesForLocalPlaylists:(NSArray<JLTidalLocalPlaylist *> *)localPlaylists
                                                       syncMap:(JLTidalSyncMap *)syncMap
                                                tidalPlaylists:(NSArray<JLTidalPlaylist *> *)tidalPlaylists
                                                unlinkedTracks:(NSArray<NSArray<JLTidalTrack *> *> *)unlinkedTracks {
    std::vector<tidal::ListOf<tidal::Track>> tracks;
    for (NSArray<JLTidalTrack *> *list in unlinkedTracks) tracks.push_back(cores<JLTidalTrack>(list));
    return facades(tidal::pushChanges(cores<JLTidalLocalPlaylist>(localPlaylists), syncMap.core.entries(),
                                      syncMap.core.keptGuids(), cores<JLTidalPlaylist>(tidalPlaylists), tracks));
}

+ (NSArray<JLTidalPlaylist *> *)unlinkedPlaylistsOf:(NSArray<JLTidalPlaylist *> *)tidalPlaylists
                                     localPlaylists:(NSArray<JLTidalLocalPlaylist *> *)localPlaylists
                                            syncMap:(JLTidalSyncMap *)syncMap {
    return objectsAt(tidal::unlinkedPlaylists(cores<JLTidalPlaylist>(tidalPlaylists),
                                              cores<JLTidalLocalPlaylist>(localPlaylists), syncMap.core.entries()),
                     tidalPlaylists);
}

+ (BOOL)mayReplaceTrackIDs:(NSSet<NSString *> *)currentIDs
             withDelivered:(NSArray<NSString *> *)deliveredIDs
                 requested:(NSArray<NSString *> *)requestedIDs {
    return tidal::mayReplaceTracks(tidal::textSet(currentIDs), jl::strs(deliveredIDs), jl::strs(requestedIDs));
}

+ (NSArray<NSString *> *)trackIDsToAddFromLocalIDs:(NSArray<NSString *> *)localIDs
                                       tidalTracks:(NSArray<JLTidalTrack *> *)tidalTracks {
    const std::vector<std::string> ids = tidal::trackIdsToAdd(jl::strs(localIDs), cores<JLTidalTrack>(tidalTracks));
    return ns(std::span<const std::string>(ids));
}

@end
