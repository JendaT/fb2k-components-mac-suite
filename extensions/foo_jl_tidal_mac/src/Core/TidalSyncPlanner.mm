//
//  TidalSyncPlanner.mm
//  foo_jl_tidal_mac
//
//  Also hosts the JLTidalSyncChange / JLTidalSyncReport value classes
//  (declared in TidalPlaylistSync.h) so the planner and its tests link
//  without the SDK-coupled sync engine.
//

#import "TidalSyncPlanner.h"
#import "TidalSyncMap.h"

#pragma mark - JLTidalSyncChange

@implementation JLTidalSyncChange

- (instancetype)initWithType:(JLTidalSyncChangeType)type
                        name:(NSString *)name
                 tracksAdded:(NSInteger)added
               tracksRemoved:(NSInteger)removed
                   tidalUUID:(NSString *)uuid {
    self = [super init];
    if (self) {
        _changeType = type;
        _playlistName = [name copy];
        _tracksAdded = added;
        _tracksRemoved = removed;
        _tidalUUID = [uuid copy];
    }
    return self;
}

- (instancetype)initRenameFromName:(NSString *)previousName
                            toName:(NSString *)name
                       tracksAdded:(NSInteger)added
                     tracksRemoved:(NSInteger)removed
                         tidalUUID:(NSString *)uuid {
    self = [self initWithType:JLTidalSyncChangeTypeRename
                         name:name
                  tracksAdded:added
                tracksRemoved:removed
                    tidalUUID:uuid];
    if (self) {
        _previousName = [previousName copy];
    }
    return self;
}

- (instancetype)initSkipWithReason:(JLTidalSyncSkipReason)reason
                              name:(NSString *)name
                         tidalUUID:(NSString *)uuid {
    self = [self initWithType:JLTidalSyncChangeTypeSkip name:name tracksAdded:0 tracksRemoved:0 tidalUUID:uuid];
    if (self) {
        _skipReason = reason;
    }
    return self;
}

- (NSString *)skipDescription {
    switch (_skipReason) {
        case JLTidalSyncSkipReasonNone: return @"";
        case JLTidalSyncSkipReasonUnclearName: return @"several playlists have this name";
        case JLTidalSyncSkipReasonEmptyOnTidal: return @"empty on TIDAL, your tracks stay";
        case JLTidalSyncSkipReasonSameTracks: return @"another playlist already has the same tracks";
        case JLTidalSyncSkipReasonSameTitle: return @"TIDAL already has one with this title, pull first";
        case JLTidalSyncSkipReasonNoLongerSynced: return @"was removed on TIDAL, no longer synced";
    }
    return @"";
}

@end

#pragma mark - JLTidalSyncReport

@implementation JLTidalSyncReport

- (instancetype)initWithChanges:(NSArray<JLTidalSyncChange *> *)changes {
    return [self initWithChanges:changes unreadCount:0];
}

- (instancetype)initWithChanges:(NSArray<JLTidalSyncChange *> *)changes unreadCount:(NSInteger)unreadCount {
    self = [super init];
    if (self) {
        _unreadCount = unreadCount;
        _changes = [changes copy];
        NSInteger created = 0, renamed = 0, updated = 0, deleted = 0, unlinked = 0, skipped = 0, unchanged = 0;
        for (JLTidalSyncChange *c in changes) {
            switch (c.changeType) {
                case JLTidalSyncChangeTypeCreate: created++; break;
                case JLTidalSyncChangeTypeRename: renamed++; break;
                case JLTidalSyncChangeTypeUpdate: updated++; break;
                case JLTidalSyncChangeTypeDelete: deleted++; break;
                case JLTidalSyncChangeTypeUnlink: unlinked++; break;
                case JLTidalSyncChangeTypeSkip: skipped++; break;
                case JLTidalSyncChangeTypeUnchanged: unchanged++; break;
            }
        }
        _totalCreated = created;
        _totalRenamed = renamed;
        _totalUpdated = updated;
        _totalDeleted = deleted;
        _totalUnlinked = unlinked;
        _totalSkipped = skipped;
        _totalUnchanged = unchanged;
    }
    return self;
}

- (NSString *)summary {
    NSMutableString *s = [NSMutableString string];
    if (_totalCreated > 0) [s appendFormat:@"%ld new", (long)_totalCreated];
    if (_totalRenamed > 0) {
        if (s.length > 0) [s appendString:@", "];
        [s appendFormat:@"%ld moved", (long)_totalRenamed];
    }
    if (_totalUpdated > 0) {
        if (s.length > 0) [s appendString:@", "];
        [s appendFormat:@"%ld updated", (long)_totalUpdated];
    }
    if (_totalDeleted > 0) {
        if (s.length > 0) [s appendString:@", "];
        [s appendFormat:@"%ld removed", (long)_totalDeleted];
    }
    if (_totalUnlinked > 0) {
        if (s.length > 0) [s appendString:@", "];
        [s appendFormat:@"%ld no longer synced", (long)_totalUnlinked];
    }
    if (_totalSkipped > 0) {
        if (s.length > 0) [s appendString:@", "];
        [s appendFormat:@"%ld skipped", (long)_totalSkipped];
    }
    if (_totalUnchanged > 0) {
        if (s.length > 0) [s appendString:@", "];
        [s appendFormat:@"%ld unchanged", (long)_totalUnchanged];
    }
    if (s.length == 0) [s appendString:@"No changes"];
    if (_unreadCount > 0) [s appendFormat:@", %ld could not be read from TIDAL", (long)_unreadCount];
    return [s copy];
}

- (NSString *)messageForNoChanges:(NSString *)message {
    NSMutableString *s = [(_unreadCount > 0 ? @"No changes in what could be read" : message) mutableCopy];
    if (_unreadCount > 0) {
        [s appendFormat:@". %ld playlist(s) or favorites could not be read from TIDAL", (long)_unreadCount];
    }
    for (JLTidalSyncChange *change in _changes) {
        if (change.changeType != JLTidalSyncChangeTypeSkip) continue;
        [s appendFormat:@". Skipped %@ (%@)", change.playlistName, change.skipDescription];
        if (_totalSkipped > 1) [s appendFormat:@" and %ld more, see the console", (long)_totalSkipped - 1];
        break;
    }
    return [s copy];
}

@end

#pragma mark - JLTidalLocalPlaylist

@implementation JLTidalLocalPlaylist

- (instancetype)initWithIndex:(NSUInteger)index
                 playlistGUID:(NSString *)playlistGUID
                         name:(NSString *)name
                    itemCount:(NSInteger)itemCount {
    self = [super init];
    if (self) {
        _index = index;
        _playlistGUID = [playlistGUID copy];
        _name = [name copy];
        _itemCount = itemCount;
    }
    return self;
}

@end

#pragma mark - JLTidalPullSnapshot

@implementation JLTidalPullSnapshot

- (instancetype)init {
    self = [super init];
    if (self) {
        _playlists = @[];
        _nameByUUID = @{};
        _tracksByUUID = @{};
        _failedUUIDs = [NSSet set];
        _favoriteTracks = @[];
        _favoriteAlbums = @[];
        _localPlaylists = @[];
        _nameToUUID = @{};
        _uuidToName = @{};
        _uuidToGUID = @{};
    }
    return self;
}

@end

#pragma mark - JLTidalPlaylistLookup

/// The local playlists as the sync map sees them: which one belongs to which
/// entry, and which ones are free to be found by name.
@interface JLTidalPlaylistLookup : NSObject
- (instancetype)initWithLocalPlaylists:(NSArray<JLTidalLocalPlaylist *> *)localPlaylists
                            uuidToName:(NSDictionary<NSString *, NSString *> *)uuidToName
                            nameToUUID:(NSDictionary<NSString *, NSString *> *)nameToUUID
                            uuidToGUID:(NSDictionary<NSString *, NSString *> *)uuidToGUID;
/// UUID -> name sync gave, for every entry.
@property (nonatomic, copy, readonly) NSDictionary<NSString *, NSString *> *names;
/// YES: the entry is the playlist with its GUID or none, never one by name.
- (BOOL)hasGUIDForUUID:(NSString *)uuid;
- (JLTidalLocalPlaylist *)ownPlaylistForUUID:(NSString *)uuid;
- (NSString *)ownerOfPlaylist:(JLTidalLocalPlaylist *)playlist;
/// The first playlist with that name that no entry owns by GUID.
- (JLTidalLocalPlaylist *)freePlaylistNamed:(NSString *)name;
/// Every playlist with that name, owned or not.
- (NSUInteger)countOfPlaylistsNamed:(NSString *)name;
/// The entry's own playlist has another name than sync gave it.
- (BOOL)isRenamedByUser:(NSString *)uuid;
@end

@implementation JLTidalPlaylistLookup {
    NSDictionary<NSString *, NSString *> *_guidByUUID;
    NSMutableDictionary<NSString *, NSString *> *_uuidByGUID;
    NSMutableDictionary<NSString *, JLTidalLocalPlaylist *> *_playlistByGUID;
    NSMutableDictionary<NSString *, JLTidalLocalPlaylist *> *_freeByName;
    NSCountedSet<NSString *> *_localNames;
}

- (instancetype)initWithLocalPlaylists:(NSArray<JLTidalLocalPlaylist *> *)localPlaylists
                            uuidToName:(NSDictionary<NSString *, NSString *> *)uuidToName
                            nameToUUID:(NSDictionary<NSString *, NSString *> *)nameToUUID
                            uuidToGUID:(NSDictionary<NSString *, NSString *> *)uuidToGUID {
    self = [super init];
    if (self) {
        _names = [JLTidalSyncMap namesForUUIDToName:uuidToName nameToUUID:nameToUUID];
        _uuidByGUID = [NSMutableDictionary dictionary];
        _playlistByGUID = [NSMutableDictionary dictionary];
        _freeByName = [NSMutableDictionary dictionary];
        _localNames = [NSCountedSet set];

        for (JLTidalLocalPlaylist *playlist in localPlaylists) {
            [_localNames addObject:playlist.name];
            if (playlist.playlistGUID) _playlistByGUID[playlist.playlistGUID] = playlist;
        }
        // A host without playlist GUIDs can't resolve the ones in the map:
        // every entry goes by name there, instead of looking deleted.
        _guidByUUID = _playlistByGUID.count > 0 ? [uuidToGUID copy] : @{};
        for (NSString *uuid in _guidByUUID) _uuidByGUID[_guidByUUID[uuid]] = uuid;

        for (JLTidalLocalPlaylist *playlist in localPlaylists) {
            if (!_freeByName[playlist.name] && ![self ownerOfPlaylist:playlist]) {
                _freeByName[playlist.name] = playlist;
            }
        }
    }
    return self;
}

- (BOOL)hasGUIDForUUID:(NSString *)uuid {
    return _guidByUUID[uuid] != nil;
}

- (JLTidalLocalPlaylist *)ownPlaylistForUUID:(NSString *)uuid {
    NSString *guid = _guidByUUID[uuid];
    return guid ? _playlistByGUID[guid] : nil;
}

- (NSString *)ownerOfPlaylist:(JLTidalLocalPlaylist *)playlist {
    return playlist.playlistGUID ? _uuidByGUID[playlist.playlistGUID] : nil;
}

- (JLTidalLocalPlaylist *)freePlaylistNamed:(NSString *)name {
    return _freeByName[name];
}

- (NSUInteger)countOfPlaylistsNamed:(NSString *)name {
    return [_localNames countForObject:name];
}

- (BOOL)isRenamedByUser:(NSString *)uuid {
    JLTidalLocalPlaylist *own = [self ownPlaylistForUUID:uuid];
    return own != nil && ![own.name isEqualToString:_names[uuid]];
}

@end

#pragma mark - JLTidalSyncPlanner

@implementation JLTidalSyncPlanner

#pragma mark Naming

+ (NSString *)foobarNameForTitle:(NSString *)title
                      folderPath:(NSString *)folderPath {
    if (folderPath.length > 0) {
        return [NSString stringWithFormat:@"%@%@%@%@%@",
                kTidalSyncPrefix, kTidalSyncDelimiter,
                folderPath, kTidalSyncDelimiter,
                title];
    }
    return [NSString stringWithFormat:@"%@%@%@",
            kTidalSyncPrefix, kTidalSyncDelimiter,
            title];
}

+ (NSString *)tidalTitleFromFoobarName:(NSString *)foobarName {
    if (![self isTidalSyncedName:foobarName]) return nil;

    // Split by delimiter, last component is the playlist title
    NSArray<NSString *> *parts = [foobarName componentsSeparatedByString:kTidalSyncDelimiter];
    return parts.lastObject;
}

+ (BOOL)isTidalSyncedName:(NSString *)foobarName {
    NSString *prefix = [kTidalSyncPrefix stringByAppendingString:kTidalSyncDelimiter];
    return [foobarName hasPrefix:prefix];
}

+ (NSString *)favoriteTracksName {
    return [self foobarNameForTitle:kTidalSyncFavoriteTracks folderPath:nil];
}

+ (NSString *)favoriteAlbumNameForTitle:(NSString *)albumTitle {
    return [self foobarNameForTitle:albumTitle folderPath:kTidalSyncFavoriteAlbums];
}

+ (NSString *)favoriteAlbumKeyForAlbumID:(NSString *)albumID {
    return [NSString stringWithFormat:@"__favalbum_%@__", albumID];
}

+ (BOOL)isFavoriteAlbumKey:(NSString *)uuid {
    return [uuid hasPrefix:@"__favalbum_"];
}

+ (NSString *)albumIDFromFavoriteAlbumKey:(NSString *)key {
    NSString *albumID = [key stringByReplacingOccurrencesOfString:@"__favalbum_" withString:@""];
    return [albumID stringByReplacingOccurrencesOfString:@"__" withString:@""];
}

#pragma mark Folder hierarchy

+ (void)buildFolderPaths:(NSArray<JLTidalPlaylistFolder *> *)folders
              parentPath:(NSString *)parentPath
                    into:(NSMutableDictionary<NSString *, NSString *> *)paths {
    for (JLTidalPlaylistFolder *folder in folders) {
        NSString *path = parentPath.length > 0
            ? [NSString stringWithFormat:@"%@%@%@", parentPath, kTidalSyncDelimiter, folder.name]
            : folder.name;
        paths[folder.folderID] = path;

        if (folder.subfolders.count > 0) {
            [self buildFolderPaths:folder.subfolders parentPath:path into:paths];
        }
    }
}

+ (NSDictionary<NSString *, NSString *> *)folderPathsForFolders:
    (NSArray<JLTidalPlaylistFolder *> *)folders {
    NSMutableDictionary<NSString *, NSString *> *paths = [NSMutableDictionary dictionary];
    [self buildFolderPaths:folders parentPath:nil into:paths];
    return [paths copy];
}

+ (void)mapPlaylistsToFolders:(NSArray<JLTidalPlaylistFolder *> *)folders
                        paths:(NSDictionary<NSString *, NSString *> *)folderPaths
                         into:(NSMutableDictionary<NSString *, NSString *> *)playlistFolderPaths {
    for (JLTidalPlaylistFolder *folder in folders) {
        NSString *folderPath = folderPaths[folder.folderID];
        for (NSString *uuid in folder.playlistUUIDs) {
            playlistFolderPaths[uuid] = folderPath;
        }
        if (folder.subfolders.count > 0) {
            [self mapPlaylistsToFolders:folder.subfolders paths:folderPaths into:playlistFolderPaths];
        }
    }
}

+ (NSDictionary<NSString *, NSString *> *)playlistFolderPathsForFolders:
        (NSArray<JLTidalPlaylistFolder *> *)folders
                                                            folderPaths:
        (NSDictionary<NSString *, NSString *> *)folderPaths {
    NSMutableDictionary<NSString *, NSString *> *result = [NSMutableDictionary dictionary];
    [self mapPlaylistsToFolders:folders paths:folderPaths into:result];
    return [result copy];
}

#pragma mark Local playlists of the sync map

+ (NSDictionary<NSString *, NSString *> *)playlistGUIDsToAdoptFrom:(NSArray<JLTidalLocalPlaylist *> *)localPlaylists
                                                        uuidToName:(NSDictionary<NSString *, NSString *> *)uuidToName
                                                        nameToUUID:(NSDictionary<NSString *, NSString *> *)nameToUUID
                                                        uuidToGUID:(NSDictionary<NSString *, NSString *> *)uuidToGUID
                                                       wantedNames:(NSDictionary<NSString *, NSString *> *)wantedNames {
    JLTidalPlaylistLookup *lookup = [[JLTidalPlaylistLookup alloc] initWithLocalPlaylists:localPlaylists
                                                                               uuidToName:uuidToName
                                                                               nameToUUID:nameToUUID
                                                                               uuidToGUID:uuidToGUID];
    NSCountedSet<NSString *> *nameClaims = [NSCountedSet set];
    for (NSString *uuid in lookup.names) {
        if (!uuidToGUID[uuid]) [nameClaims addObject:lookup.names[uuid]];
    }

    NSMutableDictionary<NSString *, NSString *> *adopted = [NSMutableDictionary dictionary];
    for (NSString *uuid in lookup.names) {
        if (uuidToGUID[uuid]) continue;
        NSString *name = lookup.names[uuid];
        NSString *nameOwner = nameToUUID[name];
        if ([self isFavoritesName:name] != [self isFavoritesKey:uuid]) continue;
        if ([nameClaims countForObject:name] != 1) continue;
        if (nameOwner && ![nameOwner isEqualToString:uuid]) continue;
        if ([lookup countOfPlaylistsNamed:name] != 1) continue;
        NSString *guid = [lookup freePlaylistNamed:name].playlistGUID;
        if (guid) adopted[uuid] = guid;
    }

    // Without an entry. Every entry that goes by name has a claim on its name.
    NSCountedSet<NSString *> *wantedClaims = [NSCountedSet set];
    for (NSString *uuid in wantedNames) {
        if (!uuidToGUID[uuid]) [wantedClaims addObject:wantedNames[uuid]];
    }
    for (NSString *uuid in wantedNames) {
        if (uuidToGUID[uuid] || lookup.names[uuid]) continue;
        NSString *name = wantedNames[uuid];
        if ([self isFavoritesName:name] != [self isFavoritesKey:uuid]) continue;
        if ([wantedClaims countForObject:name] != 1) continue;
        if ([nameClaims countForObject:name] > 0 || nameToUUID[name]) continue;
        if ([lookup countOfPlaylistsNamed:name] != 1) continue;
        NSString *guid = [lookup freePlaylistNamed:name].playlistGUID;
        if (guid) adopted[uuid] = guid;
    }
    return [adopted copy];
}

+ (NSDictionary<NSString *, NSString *> *)wantedNamesForSnapshot:(JLTidalPullSnapshot *)s {
    NSMutableDictionary<NSString *, NSString *> *names = [s.nameByUUID mutableCopy];
    names[[self favoriteTracksKey]] = [self favoriteTracksName];
    if (!s.favoriteAlbumsFailed) {
        for (JLTidalAlbum *album in s.favoriteAlbums) {
            names[[self favoriteAlbumKeyForAlbumID:album.albumID]] = [self favoriteAlbumNameForTitle:album.title];
        }
    }
    return [names copy];
}

+ (BOOL)linkLocalPlaylists:(NSArray<JLTidalLocalPlaylist *> *)localPlaylists
               wantedNames:(NSDictionary<NSString *, NSString *> *)wantedNames
                     inMap:(JLTidalSyncMap *)map {
    BOOL changed = [map adoptPlaylistGUIDs:[self playlistGUIDsToAdoptFrom:localPlaylists
                                                               uuidToName:map.uuidToName
                                                               nameToUUID:map.nameToUUID
                                                               uuidToGUID:map.uuidToGUID
                                                              wantedNames:wantedNames]
                                     names:wantedNames];
    JLTidalPlaylistLookup *lookup = [[JLTidalPlaylistLookup alloc] initWithLocalPlaylists:localPlaylists
                                                                               uuidToName:map.uuidToName
                                                                               nameToUUID:map.nameToUUID
                                                                               uuidToGUID:map.uuidToGUID];
    for (NSString *uuid in wantedNames) {
        JLTidalLocalPlaylist *own = [lookup ownPlaylistForUUID:uuid];
        if (![lookup isRenamedByUser:uuid] || ![own.name isEqualToString:wantedNames[uuid]]) continue;
        [map setName:own.name playlistGUID:own.playlistGUID forUUID:uuid];
        changed = YES;
    }
    return changed;
}

#pragma mark Pull planning

+ (NSSet<NSString *> *)trackIDSetFromTracks:(NSArray<JLTidalTrack *> *)tracks {
    NSMutableSet *set = [NSMutableSet setWithCapacity:tracks.count];
    for (JLTidalTrack *t in tracks) {
        [set addObject:t.trackID];
    }
    return set;
}

+ (NSString *)normalizedISRC:(NSString *)value {
    NSString *text = [[value componentsSeparatedByCharactersInSet:
                       [[NSCharacterSet alphanumericCharacterSet] invertedSet]] componentsJoinedByString:@""];
    return text.length > 0 ? text.uppercaseString : nil;
}

+ (NSDictionary<NSString *, NSString *> *)trackIDsByISRCForTracks:(NSArray<JLTidalTrack *> *)tracks {
    NSMutableDictionary<NSString *, NSString *> *ids = [NSMutableDictionary dictionary];
    for (JLTidalTrack *track in tracks) {
        NSString *isrc = [self normalizedISRC:track.isrc];
        if (isrc && !ids[isrc]) ids[isrc] = track.trackID;
    }
    return [ids copy];
}

/// The playlist's track IDs, with each of its own files that has the ISRC of
/// one of `tracks` as that track. `otherRows`: the rows that are neither.
+ (NSSet<NSString *> *)trackIDsOfPlaylist:(JLTidalLocalPlaylist *)playlist
                             comparedWith:(NSArray<JLTidalTrack *> *)tracks
                                otherRows:(NSInteger *)otherRows {
    NSMutableSet<NSString *> *ids = [NSMutableSet setWithSet:playlist.trackIDs ?: [NSSet set]];
    NSInteger others = playlist.otherRowCount;
    if (playlist.otherRowISRCs.count > 0) {
        NSDictionary<NSString *, NSString *> *byISRC = [self trackIDsByISRCForTracks:tracks];
        for (NSString *isrc in playlist.otherRowISRCs) {
            NSString *trackID = byISRC[isrc];
            if (!trackID) continue;
            [ids addObject:trackID];
            others--;
        }
    }
    if (otherRows) *otherRows = others;
    return ids;
}

/// Whether both have the same tracks, and any at all.
+ (BOOL)playlist:(JLTidalLocalPlaylist *)playlist hasTracks:(NSArray<JLTidalTrack *> *)tracks {
    if (!playlist.trackIDs || tracks.count == 0) return NO;
    return [[self trackIDsOfPlaylist:playlist comparedWith:tracks otherRows:NULL]
            isEqualToSet:[self trackIDSetFromTracks:tracks]];
}

+ (BOOL)isAnyOf:(NSArray<JLTidalLocalPlaylist *> *)playlists withTracks:(NSArray<JLTidalTrack *> *)tracks {
    for (JLTidalLocalPlaylist *playlist in playlists) {
        if ([self playlist:playlist hasTracks:tracks]) return YES;
    }
    return NO;
}

+ (JLTidalSyncChange *)pullChangeForName:(NSString *)foobarName
                                    uuid:(NSString *)uuid
                             tidalTracks:(NSArray<JLTidalTrack *> *)tidalTracks
                          foobarTrackIDs:(NSSet<NSString *> *)foobarTrackIDs {
    if (!foobarTrackIDs) {
        return [[JLTidalSyncChange alloc] initWithType:JLTidalSyncChangeTypeCreate
                                                  name:foobarName
                                           tracksAdded:tidalTracks.count
                                         tracksRemoved:0
                                             tidalUUID:uuid];
    }

    NSSet<NSString *> *tidalTrackIDs = [self trackIDSetFromTracks:tidalTracks];
    NSMutableSet *toAdd = [tidalTrackIDs mutableCopy];
    [toAdd minusSet:foobarTrackIDs];
    NSMutableSet *toRemove = [foobarTrackIDs mutableCopy];
    [toRemove minusSet:tidalTrackIDs];

    if (toAdd.count > 0 || toRemove.count > 0) {
        return [[JLTidalSyncChange alloc] initWithType:JLTidalSyncChangeTypeUpdate
                                                  name:foobarName
                                           tracksAdded:toAdd.count
                                         tracksRemoved:toRemove.count
                                             tidalUUID:uuid];
    }
    return [[JLTidalSyncChange alloc] initWithType:JLTidalSyncChangeTypeUnchanged
                                              name:foobarName
                                       tracksAdded:0
                                     tracksRemoved:0
                                         tidalUUID:uuid];
}

+ (JLTidalSyncChange *)favoriteAlbumPullChangeForAlbum:(JLTidalAlbum *)album
                                                exists:(BOOL)exists {
    NSString *albumName = [self favoriteAlbumNameForTitle:album.title];
    NSString *albumKey = [self favoriteAlbumKeyForAlbumID:album.albumID];

    if (!exists) {
        return [[JLTidalSyncChange alloc] initWithType:JLTidalSyncChangeTypeCreate
                                                  name:albumName
                                           tracksAdded:album.numberOfTracks
                                         tracksRemoved:0
                                             tidalUUID:albumKey];
    }
    return [[JLTidalSyncChange alloc] initWithType:JLTidalSyncChangeTypeUnchanged
                                              name:albumName
                                       tracksAdded:0
                                     tracksRemoved:0
                                         tidalUUID:albumKey];
}

/// Update for an album whose playlist is still empty because its tracks could
/// not be fetched when it was created; nil when it has rows or needs none.
+ (JLTidalSyncChange *)refillChangeForAlbum:(JLTidalAlbum *)album playlist:(JLTidalLocalPlaylist *)playlist {
    if (playlist.itemCount > 0 || album.numberOfTracks <= 0) return nil;
    return [[JLTidalSyncChange alloc] initWithType:JLTidalSyncChangeTypeUpdate
                                              name:playlist.name
                                       tracksAdded:album.numberOfTracks
                                     tracksRemoved:0
                                         tidalUUID:[self favoriteAlbumKeyForAlbumID:album.albumID]];
}

+ (NSString *)favoriteTracksKey {
    return @"__favorites__";
}

+ (BOOL)isFavoritesKey:(NSString *)uuid {
    return [uuid isEqualToString:[self favoriteTracksKey]] || [self isFavoriteAlbumKey:uuid];
}

+ (BOOL)isFavoritesName:(NSString *)foobarName {
    if ([foobarName isEqualToString:[self favoriteTracksName]]) return YES;
    return [foobarName hasPrefix:[self favoriteAlbumNameForTitle:@""]];
}

+ (NSString *)moveCandidateForTargetName:(NSString *)targetName
                                   title:(NSString *)title
                              mappedName:(NSString *)mappedName {
    if (mappedName.length > 0 && ![mappedName isEqualToString:targetName]) {
        return mappedName;
    }
    NSString *legacy = [self foobarNameForTitle:title folderPath:nil];
    return [legacy isEqualToString:targetName] ? nil : legacy;
}

+ (JLTidalPlaylistLookup *)lookupForSnapshot:(JLTidalPullSnapshot *)s {
    return [[JLTidalPlaylistLookup alloc] initWithLocalPlaylists:s.localPlaylists
                                                      uuidToName:s.uuidToName
                                                      nameToUUID:s.nameToUUID
                                                      uuidToGUID:s.uuidToGUID];
}

/// Local playlists that neither an entry nor a playlist on TIDAL leads to. One
/// of them may be a synced playlist that was renamed before it had a GUID here.
+ (NSArray<JLTidalLocalPlaylist *> *)unlinkedPlaylistsForSnapshot:(JLTidalPullSnapshot *)s
                                                          lookup:(JLTidalPlaylistLookup *)lookup {
    NSMutableSet<NSString *> *names = [NSMutableSet setWithArray:lookup.names.allValues];
    [names addObjectsFromArray:[self wantedNamesForSnapshot:s].allValues];
    NSMutableArray<JLTidalLocalPlaylist *> *unlinked = [NSMutableArray array];
    for (JLTidalLocalPlaylist *playlist in s.localPlaylists) {
        if (![lookup ownerOfPlaylist:playlist] && ![names containsObject:playlist.name]) [unlinked addObject:playlist];
    }
    return unlinked;
}

+ (NSArray<JLTidalLocalPlaylist *> *)localPlaylistsToDiffForSnapshot:(JLTidalPullSnapshot *)s {
    JLTidalPlaylistLookup *lookup = [self lookupForSnapshot:s];
    NSMutableOrderedSet<JLTidalLocalPlaylist *> *result = [NSMutableOrderedSet orderedSet];
    // The fewest tracks of a playlist that has none here yet; 0 for no such one.
    __block NSUInteger fewest = 0;
    void (^noteMissing)(NSArray<JLTidalTrack *> *) = ^(NSArray<JLTidalTrack *> *tracks) {
        const NSUInteger count = [self trackIDSetFromTracks:tracks].count;
        if (count > 0 && (fewest == 0 || count < fewest)) fewest = count;
    };
    for (JLTidalPlaylist *playlist in s.playlists) {
        NSString *uuid = playlist.playlistUUID;
        NSString *target = s.nameByUUID[uuid];
        if (!target || !s.tracksByUUID[uuid]) continue;

        if ([lookup hasGUIDForUUID:uuid]) {
            JLTidalLocalPlaylist *own = [lookup ownPlaylistForUUID:uuid];
            if (own) [result addObject:own];
            else noteMissing(s.tracksByUUID[uuid]);
            continue;
        }
        JLTidalLocalPlaylist *atTarget = [lookup freePlaylistNamed:target];
        if (atTarget) [result addObject:atTarget];
        else noteMissing(s.tracksByUUID[uuid]);
        // A Move diffs against the old playlist's tracks.
        NSString *candidate = [self moveCandidateForTargetName:target
                                                         title:playlist.title
                                                    mappedName:lookup.names[uuid]];
        JLTidalLocalPlaylist *atCandidate = candidate ? [lookup freePlaylistNamed:candidate] : nil;
        if (atCandidate) [result addObject:atCandidate];
    }
    if (!s.favoriteTracksFailed && s.favoriteTracks.count > 0) {
        JLTidalLocalPlaylist *favorites = [self favoriteTracksPlaylistInLookup:lookup];
        if (favorites) [result addObject:favorites];
        else noteMissing(s.favoriteTracks);
    }
    if (fewest > 0) {
        for (JLTidalLocalPlaylist *playlist in [self unlinkedPlaylistsForSnapshot:s lookup:lookup]) {
            if (playlist.itemCount >= (NSInteger)fewest) [result addObject:playlist];
        }
    }
    return result.array;
}

+ (JLTidalLocalPlaylist *)favoriteTracksPlaylistInLookup:(JLTidalPlaylistLookup *)lookup {
    NSString *key = [self favoriteTracksKey];
    return [lookup hasGUIDForUUID:key] ? [lookup ownPlaylistForUUID:key]
                                       : [lookup freePlaylistNamed:[self favoriteTracksName]];
}

/// Update or Unchanged for a local playlist that exists, or a Rename to
/// `newName` when that is set. Skip when TIDAL's list is empty and the local
/// one isn't: a Push that failed halfway leaves such a playlist on TIDAL.
+ (JLTidalSyncChange *)pullChangeForLocalPlaylist:(JLTidalLocalPlaylist *)playlist
                                          newName:(NSString *)newName
                                             uuid:(NSString *)uuid
                                      tidalTracks:(NSArray<JLTidalTrack *> *)tidalTracks {
    if (tidalTracks.count == 0 && playlist.itemCount > 0) {
        JLTidalSyncChange *skip = [[JLTidalSyncChange alloc] initSkipWithReason:JLTidalSyncSkipReasonEmptyOnTidal
                                                                           name:playlist.name
                                                                      tidalUUID:uuid];
        skip.playlistGUID = playlist.playlistGUID;
        return skip;
    }
    NSInteger otherRows = 0;
    NSSet<NSString *> *trackIDs = [self trackIDsOfPlaylist:playlist comparedWith:tidalTracks otherRows:&otherRows];
    JLTidalSyncChange *change = [self pullChangeForName:playlist.name
                                                   uuid:uuid
                                            tidalTracks:tidalTracks
                                         foobarTrackIDs:trackIDs];
    if (change.changeType == JLTidalSyncChangeTypeUpdate && otherRows > 0) {
        change = [[JLTidalSyncChange alloc] initWithType:JLTidalSyncChangeTypeUpdate
                                                    name:playlist.name
                                             tracksAdded:change.tracksAdded
                                           tracksRemoved:change.tracksRemoved + otherRows
                                               tidalUUID:uuid];
    }
    if (newName) {
        // Identical tracks make a pure rename.
        change = [[JLTidalSyncChange alloc] initRenameFromName:playlist.name
                                                        toName:newName
                                                   tracksAdded:change.tracksAdded
                                                 tracksRemoved:change.tracksRemoved
                                                     tidalUUID:uuid];
    }
    change.playlistGUID = playlist.playlistGUID;
    return change;
}

+ (JLTidalSyncChange *)unclearChangeForName:(NSString *)name uuid:(NSString *)uuid {
    return [[JLTidalSyncChange alloc] initSkipWithReason:JLTidalSyncSkipReasonUnclearName name:name tidalUUID:uuid];
}

/// Create for a playlist that has none here, or Skip when an unlinked local
/// playlist has its tracks.
+ (JLTidalSyncChange *)pullCreateForName:(NSString *)name
                                    uuid:(NSString *)uuid
                             tidalTracks:(NSArray<JLTidalTrack *> *)tidalTracks
                                unlinked:(NSArray<JLTidalLocalPlaylist *> *)unlinked {
    if ([self isAnyOf:unlinked withTracks:tidalTracks]) {
        return [[JLTidalSyncChange alloc] initSkipWithReason:JLTidalSyncSkipReasonSameTracks name:name tidalUUID:uuid];
    }
    // nil foobarTrackIDs = playlist absent -> Create
    return [self pullChangeForName:name uuid:uuid tidalTracks:tidalTracks foobarTrackIDs:nil];
}

/// The name an entry's own playlist (found by GUID) is renamed to, or nil to
/// keep the one it has.
+ (NSString *)newNameForUUID:(NSString *)uuid
                      target:(NSString *)target
                      lookup:(JLTidalPlaylistLookup *)lookup
                targetClaims:(NSCountedSet<NSString *> *)targetClaims {
    JLTidalLocalPlaylist *own = [lookup ownPlaylistForUUID:uuid];
    if (!own || [lookup isRenamedByUser:uuid] || [own.name isEqualToString:target]) return nil;
    if ([lookup countOfPlaylistsNamed:target] > 0 || [targetClaims countForObject:target] != 1) return nil;
    return target;
}

+ (NSArray<JLTidalSyncChange *> *)pullChangesForSnapshot:(JLTidalPullSnapshot *)s {
    NSMutableArray<JLTidalSyncChange *> *changes = [NSMutableArray array];
    JLTidalPlaylistLookup *lookup = [self lookupForSnapshot:s];
    NSArray<JLTidalLocalPlaylist *> *unlinked = [self unlinkedPlaylistsForSnapshot:s lookup:lookup];
    // Local names whose remote state could not be verified (fetch failed):
    // never modified, never proposed for delete.
    NSMutableSet<NSString *> *protectedNames = [NSMutableSet set];
    // Old names a Rename takes over: the playlist lives on under its new name.
    NSMutableSet<NSString *> *consumedNames = [NSMutableSet set];
    // Every map key TIDAL still has, fetched or not.
    NSMutableSet<NSString *> *remoteKeys = [NSMutableSet setWithObject:[self favoriteTracksKey]];

    // Who wants which local name in this pull. Failed playlists count too:
    // their claim is unknown, not absent, so both their mapped and their
    // legacy name count as claimed. An entry with a GUID never takes over
    // another playlist by name, so it has no candidate.
    NSCountedSet<NSString *> *targetClaims = [NSCountedSet set];
    NSCountedSet<NSString *> *candidateClaims = [NSCountedSet set];
    NSMutableDictionary<NSString *, NSString *> *candidateByUUID = [NSMutableDictionary dictionary];
    for (JLTidalPlaylist *playlist in s.playlists) {
        NSString *uuid = playlist.playlistUUID;
        [remoteKeys addObject:uuid];
        NSString *target = s.nameByUUID[uuid];
        if (!target) continue;
        if ([lookup hasGUIDForUUID:uuid]) {
            if (![lookup isRenamedByUser:uuid]) [targetClaims addObject:target];
            continue;
        }
        [targetClaims addObject:target];
        NSString *candidate = [self moveCandidateForTargetName:target
                                                         title:playlist.title
                                                    mappedName:lookup.names[uuid]];
        NSMutableSet<NSString *> *claimed = [NSMutableSet set];
        if (candidate) {
            candidateByUUID[uuid] = candidate;
            [claimed addObject:candidate];
        }
        if ([s.failedUUIDs containsObject:uuid]) {
            NSString *legacy = [self foobarNameForTitle:playlist.title folderPath:nil];
            if (![legacy isEqualToString:target]) [claimed addObject:legacy];
        }
        for (NSString *name in claimed) [candidateClaims addObject:name];
    }
    // What TIDAL has and goes by name here, per target and per entry name.
    NSCountedSet<NSString *> *wantedUsers = [NSCountedSet set];
    NSCountedSet<NSString *> *mappedUsers = [NSCountedSet set];
    NSDictionary<NSString *, NSString *> *wantedNames = [self wantedNamesForSnapshot:s];
    for (NSString *uuid in wantedNames) {
        if ([lookup hasGUIDForUUID:uuid]) continue;
        [wantedUsers addObject:wantedNames[uuid]];
        if (lookup.names[uuid]) [mappedUsers addObject:lookup.names[uuid]];
    }
    BOOL (^isUnclear)(NSString *) = ^BOOL(NSString *name) {
        return [lookup countOfPlaylistsNamed:name] > 1 ||
            [wantedUsers countForObject:name] > 1 || [mappedUsers countForObject:name] > 1;
    };
    if (!s.favoriteAlbumsFailed) {
        for (JLTidalAlbum *album in s.favoriteAlbums) {
            NSString *key = [self favoriteAlbumKeyForAlbumID:album.albumID];
            [remoteKeys addObject:key];
            if (![lookup isRenamedByUser:key]) {
                [targetClaims addObject:[self favoriteAlbumNameForTitle:album.title]];
            }
        }
    }

    for (JLTidalPlaylist *playlist in s.playlists) {
        NSString *uuid = playlist.playlistUUID;
        NSString *target = s.nameByUUID[uuid];
        if (!target) continue;

        if ([s.failedUUIDs containsObject:uuid]) {
            // Unknown remote state: protect every name this playlist may
            // still have locally, so a flat-named playlist is never deleted
            // because its folder move could not be verified.
            [protectedNames addObject:target];
            NSString *mapped = lookup.names[uuid];
            if (mapped) [protectedNames addObject:mapped];
            [protectedNames addObject:[self foobarNameForTitle:playlist.title folderPath:nil]];
            continue;
        }

        NSArray<JLTidalTrack *> *tracks = s.tracksByUUID[uuid] ?: @[];

        JLTidalLocalPlaylist *local = nil;
        NSString *newName = nil;
        if ([lookup hasGUIDForUUID:uuid]) {
            local = [lookup ownPlaylistForUUID:uuid];
            newName = [self newNameForUUID:uuid target:target lookup:lookup targetClaims:targetClaims];
        } else {
            local = [lookup freePlaylistNamed:target];
            NSString *mapped = lookup.names[uuid];
            if (local && isUnclear(target)) {
                [changes addObject:[self unclearChangeForName:target uuid:uuid]];
                continue;
            }
            if (!local && mapped && [lookup freePlaylistNamed:mapped] && [lookup countOfPlaylistsNamed:mapped] > 1) {
                [changes addObject:[self unclearChangeForName:mapped uuid:uuid]];
                continue;
            }
            NSString *candidate = candidateByUUID[uuid];
            if (candidate && [lookup countOfPlaylistsNamed:target] == 0) {
                JLTidalLocalPlaylist *old = [lookup freePlaylistNamed:candidate];
                NSString *candidateOwner = s.nameToUUID[candidate];
                BOOL canMove = old != nil
                    && [lookup countOfPlaylistsNamed:candidate] == 1
                    // Only the flat name leads there: it may be the user's own.
                    && ([candidate isEqualToString:mapped] || [self playlist:old hasTracks:tracks])
                    && (candidateOwner == nil || [candidateOwner isEqualToString:uuid])
                    && [candidateClaims countForObject:candidate] == 1
                    && [targetClaims countForObject:candidate] == 0
                    && [targetClaims countForObject:target] == 1
                    && ![self isFavoritesName:candidate]
                    && ![consumedNames containsObject:candidate];
                if (canMove) {
                    local = old;
                    newName = target;
                    [consumedNames addObject:candidate];
                }
            }
        }

        if (local) {
            [changes addObject:[self pullChangeForLocalPlaylist:local
                                                        newName:newName
                                                           uuid:uuid
                                                    tidalTracks:tracks]];
        } else {
            [changes addObject:[self pullCreateForName:target uuid:uuid tidalTracks:tracks unlinked:unlinked]];
        }
    }

    // Favorite tracks (skipped entirely when the fetch failed). Their name on
    // TIDAL never changes, so there is nothing to rename.
    NSString *favName = [self favoriteTracksName];
    NSString *favKey = [self favoriteTracksKey];
    if (s.favoriteTracksFailed) {
        [protectedNames addObject:favName];
    } else {
        JLTidalLocalPlaylist *local = [self favoriteTracksPlaylistInLookup:lookup];
        if (local && ![lookup hasGUIDForUUID:favKey] && isUnclear(favName)) {
            [changes addObject:[self unclearChangeForName:favName uuid:favKey]];
        } else {
            [changes addObject:local
                ? [self pullChangeForLocalPlaylist:local newName:nil uuid:favKey tidalTracks:s.favoriteTracks]
                : [self pullCreateForName:favName uuid:favKey tidalTracks:s.favoriteTracks unlinked:unlinked]];
        }
    }

    // Favorite albums (skipped entirely when the fetch failed)
    if (!s.favoriteAlbumsFailed) {
        for (JLTidalAlbum *album in s.favoriteAlbums) {
            NSString *albumName = [self favoriteAlbumNameForTitle:album.title];
            NSString *key = [self favoriteAlbumKeyForAlbumID:album.albumID];
            if (![lookup hasGUIDForUUID:key]) {
                JLTidalLocalPlaylist *local = [lookup freePlaylistNamed:albumName];
                // Mapped, on a host without GUIDs.
                JLTidalSyncChange *change = lookup.names[key] && local && !local.playlistGUID && !isUnclear(albumName)
                    ? [self refillChangeForAlbum:album playlist:local] : nil;
                if (!change) change = [self favoriteAlbumPullChangeForAlbum:album exists:local != nil];
                change.playlistGUID = local.playlistGUID;
                [changes addObject:change];
                continue;
            }
            JLTidalLocalPlaylist *own = [lookup ownPlaylistForUUID:key];
            if (!own) {
                [changes addObject:[self favoriteAlbumPullChangeForAlbum:album exists:NO]];
                continue;
            }
            JLTidalSyncChange *refill = [self refillChangeForAlbum:album playlist:own];
            if (refill) {
                refill.playlistGUID = own.playlistGUID;
                [changes addObject:refill];
                continue;
            }
            // An album's tracks are not compared: only its name can change.
            NSString *newName = [self newNameForUUID:key target:albumName lookup:lookup targetClaims:targetClaims];
            JLTidalSyncChange *change = newName
                ? [[JLTidalSyncChange alloc] initRenameFromName:own.name toName:newName
                                                    tracksAdded:0 tracksRemoved:0 tidalUUID:key]
                : [[JLTidalSyncChange alloc] initWithType:JLTidalSyncChangeTypeUnchanged name:own.name
                                              tracksAdded:0 tracksRemoved:0 tidalUUID:key];
            change.playlistGUID = own.playlistGUID;
            [changes addObject:change];
        }
    }

    // Map entries whose playlist no longer exists on TIDAL.
    NSMutableSet<NSString *> *knownNames = [NSMutableSet setWithArray:[changes valueForKey:@"playlistName"]];
    [knownNames unionSet:protectedNames];
    [knownNames unionSet:consumedNames];
    NSMutableArray<JLTidalSyncChange *> *gone = [NSMutableArray array];
    for (NSString *uuid in lookup.names) {
        if ([remoteKeys containsObject:uuid]) continue;
        // With the album list unfetched, any album may still exist remotely -
        // do not propose deleting it.
        if (s.favoriteAlbumsFailed && [self isFavoriteAlbumKey:uuid]) continue;

        JLTidalLocalPlaylist *local = nil;
        if ([lookup hasGUIDForUUID:uuid]) {
            local = [lookup ownPlaylistForUUID:uuid];
        } else {
            NSString *name = lookup.names[uuid];
            NSString *nameOwner = s.nameToUUID[name];
            if ([knownNames containsObject:name]) continue;
            if (nameOwner && ![nameOwner isEqualToString:uuid]) continue;
            if ([lookup countOfPlaylistsNamed:name] != 1) continue;
            local = [lookup freePlaylistNamed:name];
            if (local) [knownNames addObject:name];  // at most one Delete for it
        }
        if (!local) continue;

        BOOL keep = [lookup isRenamedByUser:uuid];
        JLTidalSyncChange *change = [[JLTidalSyncChange alloc]
            initWithType:keep ? JLTidalSyncChangeTypeUnlink : JLTidalSyncChangeTypeDelete
                    name:local.name
             tracksAdded:0
           tracksRemoved:keep ? 0 : local.itemCount
               tidalUUID:uuid];
        change.playlistGUID = local.playlistGUID;
        [gone addObject:change];
    }
    // Sorted so the preview lists them in a stable order.
    [gone sortUsingDescriptors:@[
        [NSSortDescriptor sortDescriptorWithKey:@"playlistName" ascending:YES],
        [NSSortDescriptor sortDescriptorWithKey:@"tidalUUID" ascending:YES],
    ]];
    [changes addObjectsFromArray:gone];

    return [changes copy];
}

+ (BOOL)isEveryPlaylistOfSnapshot:(JLTidalPullSnapshot *)s explainedByChanges:(NSArray<JLTidalSyncChange *> *)changes {
    NSDictionary<NSString *, NSString *> *entries = [JLTidalSyncMap namesForUUIDToName:s.uuidToName nameToUUID:s.nameToUUID];
    NSMutableSet<NSString *> *open = [NSMutableSet set];
    for (JLTidalPlaylist *playlist in s.playlists) {
        if (!entries[playlist.playlistUUID]) [open addObject:playlist.playlistUUID];
    }
    for (JLTidalSyncChange *change in changes) {
        if (change.tidalUUID && change.changeType != JLTidalSyncChangeTypeCreate) [open removeObject:change.tidalUUID];
    }
    return open.count == 0;
}

+ (NSInteger)unreadCountForSnapshot:(JLTidalPullSnapshot *)s {
    return (NSInteger)s.failedUUIDs.count + (s.favoriteTracksFailed ? 1 : 0) + (s.favoriteAlbumsFailed ? 1 : 0);
}

#pragma mark Push planning

+ (BOOL)shouldSkipPushForName:(NSString *)foobarName {
    if (![self isTidalSyncedName:foobarName]) return YES;
    // Skip special playlists (favorites)
    if ([foobarName containsString:kTidalSyncFavoriteTracks]) return YES;
    if ([foobarName containsString:kTidalSyncFavoriteAlbums]) return YES;
    return NO;
}

+ (JLTidalSyncChange *)pushChangeForName:(NSString *)foobarName
                                    uuid:(NSString *)uuid
                         knownTidalUUIDs:(NSSet<NSString *> *)knownTidalUUIDs
                               itemCount:(NSInteger)itemCount {
    if (!uuid || ![knownTidalUUIDs containsObject:uuid]) {
        // New playlist (not on Tidal yet)
        return [[JLTidalSyncChange alloc] initWithType:JLTidalSyncChangeTypeCreate
                                                  name:foobarName
                                           tracksAdded:itemCount
                                         tracksRemoved:0
                                             tidalUUID:nil];
    }
    // Existing - track diff would require fetching Tidal tracks; mark as
    // potential update for the preview
    return [[JLTidalSyncChange alloc] initWithType:JLTidalSyncChangeTypeUpdate
                                              name:foobarName
                                       tracksAdded:0
                                     tracksRemoved:0
                                         tidalUUID:uuid];
}

+ (NSArray<JLTidalPlaylist *> *)unlinkedPlaylistsOf:(NSArray<JLTidalPlaylist *> *)tidalPlaylists
                                     localPlaylists:(NSArray<JLTidalLocalPlaylist *> *)localPlaylists
                                         uuidToName:(NSDictionary<NSString *, NSString *> *)uuidToName
                                         nameToUUID:(NSDictionary<NSString *, NSString *> *)nameToUUID
                                         uuidToGUID:(NSDictionary<NSString *, NSString *> *)uuidToGUID {
    JLTidalPlaylistLookup *lookup = [[JLTidalPlaylistLookup alloc] initWithLocalPlaylists:localPlaylists
                                                                               uuidToName:uuidToName
                                                                               nameToUUID:nameToUUID
                                                                               uuidToGUID:uuidToGUID];
    NSMutableArray<JLTidalPlaylist *> *unlinked = [NSMutableArray array];
    for (JLTidalPlaylist *playlist in tidalPlaylists) {
        NSString *uuid = playlist.playlistUUID;
        NSString *name = lookup.names[uuid];
        const BOOL linked = [lookup hasGUIDForUUID:uuid]
            ? [lookup ownPlaylistForUUID:uuid] != nil : name && [lookup freePlaylistNamed:name];
        if (!linked) [unlinked addObject:playlist];
    }
    return [unlinked copy];
}

+ (NSArray<JLTidalSyncChange *> *)pushChangesForLocalPlaylists:(NSArray<JLTidalLocalPlaylist *> *)localPlaylists
                                                    uuidToName:(NSDictionary<NSString *, NSString *> *)uuidToName
                                                    nameToUUID:(NSDictionary<NSString *, NSString *> *)nameToUUID
                                                    uuidToGUID:(NSDictionary<NSString *, NSString *> *)uuidToGUID
                                                    keptGUIDs:(NSSet<NSString *> *)keptGUIDs
                                               tidalPlaylists:(NSArray<JLTidalPlaylist *> *)tidalPlaylists
                                               unlinkedTracks:(NSArray<NSArray<JLTidalTrack *> *> *)unlinkedTracks {
    NSSet<NSString *> *knownTidalUUIDs = [NSSet setWithArray:[tidalPlaylists valueForKey:@"playlistUUID"]];
    JLTidalPlaylistLookup *lookup = [[JLTidalPlaylistLookup alloc] initWithLocalPlaylists:localPlaylists
                                                                               uuidToName:uuidToName
                                                                               nameToUUID:nameToUUID
                                                                               uuidToGUID:uuidToGUID];
    // Name -> UUID as Push has always read it, plus entries that lost their
    // name to another UUID.
    NSMutableDictionary<NSString *, NSString *> *uuidByName = [nameToUUID mutableCopy];
    for (NSString *uuid in [lookup.names.allKeys sortedArrayUsingSelector:@selector(compare:)]) {
        NSString *name = lookup.names[uuid];
        NSString *mapped = uuidByName[name];
        if (!mapped || (![knownTidalUUIDs containsObject:mapped] && [knownTidalUUIDs containsObject:uuid])) {
            uuidByName[name] = uuid;
        }
    }

    // Entries still on TIDAL that go by name, per name.
    NSCountedSet<NSString *> *nameUsers = [NSCountedSet set];
    for (NSString *uuid in lookup.names) {
        if ([knownTidalUUIDs containsObject:uuid] && ![lookup hasGUIDForUUID:uuid]) {
            [nameUsers addObject:lookup.names[uuid]];
        }
    }
    NSMutableSet<NSString *> *unlinkedTitles = [NSMutableSet set];
    for (JLTidalPlaylist *playlist in tidalPlaylists) {
        if (!lookup.names[playlist.playlistUUID]) [unlinkedTitles addObject:playlist.title];
    }

    NSMutableArray<JLTidalSyncChange *> *changes = [NSMutableArray array];
    for (JLTidalLocalPlaylist *playlist in localPlaylists) {
        NSString *name = playlist.name;
        NSString *uuid = [lookup ownerOfPlaylist:playlist];
        JLTidalSyncSkipReason reason = JLTidalSyncSkipReasonNone;
        if (uuid) {
            if ([self isFavoritesKey:uuid]) continue;
            // Still on TIDAL: the name sync gave decides, so a renamed
            // playlist pushes exactly when it did before the rename. Gone
            // from TIDAL: its own name would become a title there.
            NSString *deciding = [knownTidalUUIDs containsObject:uuid] ? lookup.names[uuid] : name;
            if ([self shouldSkipPushForName:deciding]) continue;
        } else {
            if ([self shouldSkipPushForName:name]) continue;
            uuid = uuidByName[name];
            if (playlist.playlistGUID && [keptGUIDs containsObject:playlist.playlistGUID]) {
                reason = JLTidalSyncSkipReasonNoLongerSynced;
            } else if (uuid && [knownTidalUUIDs containsObject:uuid]) {
                if ([lookup hasGUIDForUUID:uuid]) continue;  // another playlist's name
                if ([lookup countOfPlaylistsNamed:name] > 1 || [nameUsers countForObject:name] > 1) {
                    reason = JLTidalSyncSkipReasonUnclearName;
                }
            }
        }
        JLTidalSyncChange *change = [self pushChangeForName:name
                                                       uuid:uuid
                                            knownTidalUUIDs:knownTidalUUIDs
                                                  itemCount:playlist.itemCount];
        if (reason == JLTidalSyncSkipReasonNone && change.changeType == JLTidalSyncChangeTypeCreate) {
            if ([unlinkedTitles containsObject:[self tidalTitleFromFoobarName:name]]) {
                reason = JLTidalSyncSkipReasonSameTitle;
            }
            for (NSArray<JLTidalTrack *> *tracks in unlinkedTracks) {
                if ([self playlist:playlist hasTracks:tracks]) reason = JLTidalSyncSkipReasonSameTracks;
            }
        }
        if (reason != JLTidalSyncSkipReasonNone) {
            change = [[JLTidalSyncChange alloc] initSkipWithReason:reason name:name tidalUUID:uuid];
        }
        change.playlistGUID = playlist.playlistGUID;
        [changes addObject:change];
    }
    return [changes copy];
}

+ (BOOL)mayReplaceTrackIDs:(NSSet<NSString *> *)currentIDs
             withDelivered:(NSArray<NSString *> *)deliveredIDs
                 requested:(NSArray<NSString *> *)requestedIDs {
    if (deliveredIDs.count == 0) return NO;
    NSMutableSet<NSString *> *lost = [NSMutableSet setWithArray:requestedIDs];
    [lost intersectSet:currentIDs];
    [lost minusSet:[NSSet setWithArray:deliveredIDs]];
    return lost.count == 0;
}

+ (NSArray<NSString *> *)trackIDsToAddFromLocalIDs:(NSArray<NSString *> *)localIDs
                                       tidalTracks:(NSArray<JLTidalTrack *> *)tidalTracks {
    NSSet<NSString *> *tidalSet = [self trackIDSetFromTracks:tidalTracks];
    NSMutableSet *toAdd = [[NSSet setWithArray:localIDs] mutableCopy];
    [toAdd minusSet:tidalSet];
    return [toAdd allObjects];
}

@end
