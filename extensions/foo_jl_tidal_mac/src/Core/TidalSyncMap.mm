//
//  TidalSyncMap.mm
//  foo_jl_tidal_mac
//

#import "TidalSyncMap.h"

static NSString * const kUUIDToNameKey = @"uuidToName";
static NSString * const kNameToUUIDKey = @"nameToUUID";
static NSString * const kUUIDToGUIDKey = @"uuidToGUID";
// Strings: an older build refuses a file with any other class in it.
static NSString * const kUserIDKey = @"userID";
static NSString * const kNeedsPullKey = @"needsPull";
static NSString * const kKeptGUIDsKey = @"keptGUIDs";  // GUID -> "yes"

// The string -> string pairs of `value`; empty when it is no dictionary.
static NSMutableDictionary<NSString *, NSString *> *stringPairs(id value) {
    NSMutableDictionary<NSString *, NSString *> *pairs = [NSMutableDictionary dictionary];
    if (![value isKindOfClass:[NSDictionary class]]) return pairs;
    NSDictionary *dictionary = value;
    for (id key in dictionary) {
        id object = dictionary[key];
        if ([key isKindOfClass:[NSString class]] && [object isKindOfClass:[NSString class]]) {
            pairs[key] = object;
        }
    }
    return pairs;
}

@implementation JLTidalSyncMap {
    NSMutableDictionary<NSString *, NSString *> *_names;
    NSMutableDictionary<NSString *, NSString *> *_uuids;
    NSMutableDictionary<NSString *, NSString *> *_guids;
    NSMutableSet<NSString *> *_kept;
    BOOL _keepsFile;  // the file on disk is unreadable and could not be moved
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _names = [NSMutableDictionary dictionary];
        _uuids = [NSMutableDictionary dictionary];
        _guids = [NSMutableDictionary dictionary];
        _kept = [NSMutableSet set];
    }
    return self;
}

- (id)copyWithZone:(NSZone *)zone {
    JLTidalSyncMap *map = [[JLTidalSyncMap alloc] init];
    [map->_names setDictionary:_names];
    [map->_uuids setDictionary:_uuids];
    [map->_guids setDictionary:_guids];
    [map->_kept setSet:_kept];
    map->_userID = _userID;
    map->_needsPull = _needsPull;
    map->_keepsFile = _keepsFile;
    return map;
}

- (NSDictionary<NSString *, NSString *> *)uuidToName {
    return [_names copy];
}

- (NSDictionary<NSString *, NSString *> *)nameToUUID {
    return [_uuids copy];
}

- (NSDictionary<NSString *, NSString *> *)uuidToGUID {
    return [_guids copy];
}

- (NSSet<NSString *> *)keptGUIDs {
    return [_kept copy];
}

- (void)unlinkUUID:(NSString *)uuid {
    NSString *guid = _guids[uuid];
    [self removeUUID:uuid];
    if (guid) [_kept addObject:guid];
}

- (void)takeUserID:(NSString *)userID {
    if (!_userID && userID.length > 0) _userID = [userID copy];
}

- (NSString *)refusalForUserID:(NSString *)userID push:(BOOL)push {
    if (userID.length == 0) return @"Not signed in to TIDAL";
    if (_userID && ![_userID isEqualToString:userID]) {
        return @"The synced playlists belong to another TIDAL account. Sign in to that one to sync; nothing was changed.";
    }
    if (push && _keepsFile) {
        return @"The list of synced playlists can't be read or replaced, so a push could create every playlist again. "
               @"See the console; nothing was changed.";
    }
    if (push && _needsPull) {
        return @"The list of synced playlists could not be read. Run Pull from TIDAL first, so that a push doesn't "
               @"create every playlist again; nothing was changed.";
    }
    return nil;
}

+ (NSDictionary<NSString *, NSString *> *)namesForUUIDToName:(NSDictionary<NSString *, NSString *> *)uuidToName
                                                  nameToUUID:(NSDictionary<NSString *, NSString *> *)nameToUUID {
    NSMutableDictionary<NSString *, NSString *> *names = [uuidToName mutableCopy];
    NSCountedSet<NSString *> *namesPerUUID = [NSCountedSet set];
    for (NSString *name in nameToUUID) [namesPerUUID addObject:nameToUUID[name]];
    for (NSString *name in nameToUUID) {
        NSString *uuid = nameToUUID[name];
        if (!uuidToName[uuid] && [namesPerUUID countForObject:uuid] == 1) names[uuid] = name;
    }
    return [names copy];
}

+ (NSString *)playlistGUIDFromValue:(id)value {
    if (![value isKindOfClass:[NSString class]]) return nil;
    NSString *text = [[[NSUUID alloc] initWithUUIDString:value] UUIDString];
    if ([text isEqualToString:@"00000000-0000-0000-0000-000000000000"]) return nil;
    return text;
}

- (void)setName:(NSString *)name playlistGUID:(NSString *)guid forUUID:(NSString *)uuid {
    if (guid) {
        [_kept removeObject:guid];
        for (NSString *other in [_guids allKeysForObject:guid]) {
            if (![other isEqualToString:uuid]) [self removeUUID:other];
        }
    }
    NSString *previousName = _names[uuid];
    if (previousName && [_uuids[previousName] isEqualToString:uuid]) {
        [_uuids removeObjectForKey:previousName];
    }
    _names[uuid] = name;
    _uuids[name] = uuid;
    _guids[uuid] = guid;  // nil removes: the old GUID was another playlist's
}

- (BOOL)adoptPlaylistGUIDs:(NSDictionary<NSString *, NSString *> *)guidByUUID
                     names:(NSDictionary<NSString *, NSString *> *)newNames {
    NSDictionary<NSString *, NSString *> *names = [JLTidalSyncMap namesForUUIDToName:_names nameToUUID:_uuids];
    BOOL added = NO;
    for (NSString *uuid in guidByUUID) {
        NSString *guid = guidByUUID[uuid];
        NSString *name = names[uuid] ?: newNames[uuid];
        if (_guids[uuid] || !name || [_guids allKeysForObject:guid].count > 0) continue;
        _names[uuid] = name;
        if (!_uuids[name]) _uuids[name] = uuid;
        _guids[uuid] = guid;
        [_kept removeObject:guid];
        added = YES;
    }
    return added;
}

- (void)removeUUID:(NSString *)uuid {
    [_names removeObjectForKey:uuid];
    [_guids removeObjectForKey:uuid];
    [_uuids removeObjectsForKeys:[_uuids allKeysForObject:uuid]];
}

- (NSData *)archivedDataWithError:(NSError **)error {
    NSMutableDictionary *combined = [@{
        kUUIDToNameKey: [_names copy],
        kNameToUUIDKey: [_uuids copy],
        kUUIDToGUIDKey: [_guids copy],
    } mutableCopy];
    combined[kUserIDKey] = _userID;
    if (_kept.count > 0) {
        NSMutableDictionary<NSString *, NSString *> *kept = [NSMutableDictionary dictionary];
        for (NSString *guid in _kept) kept[guid] = @"yes";
        combined[kKeptGUIDsKey] = [kept copy];
    }
    if (_needsPull) combined[kNeedsPullKey] = @"yes";
    return [NSKeyedArchiver archivedDataWithRootObject:combined
                                 requiringSecureCoding:YES
                                                 error:error];
}

+ (instancetype)mapWithArchivedData:(NSData *)data error:(NSError **)error {
    // More classes than the map uses: a bad value must cost its own entry,
    // not the whole file.
    NSSet *allowedClasses = [NSSet setWithObjects:
                             [NSDictionary class], [NSString class], [NSArray class], [NSNumber class],
                             [NSData class], [NSDate class], [NSNull class], [NSUUID class], nil];
    id combined = [NSKeyedUnarchiver unarchivedObjectOfClasses:allowedClasses fromData:data error:error];
    if (![combined isKindOfClass:[NSDictionary class]]) return nil;
    if (![combined[kUUIDToNameKey] isKindOfClass:[NSDictionary class]] &&
        ![combined[kNameToUUIDKey] isKindOfClass:[NSDictionary class]]) return nil;

    JLTidalSyncMap *map = [[self alloc] init];
    [map->_names setDictionary:stringPairs(combined[kUUIDToNameKey])];
    [map->_uuids setDictionary:stringPairs(combined[kNameToUUIDKey])];

    id userID = combined[kUserIDKey];
    if ([userID isKindOfClass:[NSString class]]) [map takeUserID:userID];
    map.needsPull = combined[kNeedsPullKey] != nil;

    NSDictionary<NSString *, NSString *> *names = [self namesForUUIDToName:map->_names nameToUUID:map->_uuids];
    NSDictionary<NSString *, NSString *> *stored = stringPairs(combined[kUUIDToGUIDKey]);
    NSCountedSet<NSString *> *claims = [NSCountedSet set];
    for (NSString *uuid in stored) {
        NSString *guid = [self playlistGUIDFromValue:stored[uuid]];
        if (!guid || !names[uuid]) continue;
        map->_guids[uuid] = guid;
        [claims addObject:guid];
    }
    for (NSString *uuid in [map->_guids allKeys]) {
        if ([claims countForObject:map->_guids[uuid]] > 1) [map->_guids removeObjectForKey:uuid];
    }
    for (NSString *value in stringPairs(combined[kKeptGUIDsKey])) {
        NSString *guid = [self playlistGUIDFromValue:value];
        if (guid && [claims countForObject:guid] == 0) [map->_kept addObject:guid];
    }
    return map;
}

+ (instancetype)mapFromFile:(NSString *)path date:(NSDate *)date message:(NSString **)message {
    NSError *error = nil;
    NSData *data = [NSData dataWithContentsOfFile:path options:0 error:&error];
    if (!data && [error.domain isEqualToString:NSCocoaErrorDomain] && error.code == NSFileReadNoSuchFileError) {
        return [[self alloc] init];
    }
    if (data) {
        JLTidalSyncMap *map = [self mapWithArchivedData:data error:&error];
        if (map) return map;
    }

    JLTidalSyncMap *empty = [[self alloc] init];
    empty.needsPull = YES;
    NSDateFormatter *formatter = [[NSDateFormatter alloc] init];
    formatter.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
    formatter.dateFormat = @"yyyyMMdd-HHmmss";
    NSString *aside = [NSString stringWithFormat:@"%@.unreadable-%@", path, [formatter stringFromDate:date]];
    NSError *moveError = nil;
    empty->_keepsFile = ![[NSFileManager defaultManager] moveItemAtPath:path toPath:aside error:&moveError];
    if (message) {
        NSString *reason = error.localizedDescription ?: @"not a sync map";
        *message = empty->_keepsFile
            ? [NSString stringWithFormat:@"%@ can't be read (%@) or moved aside (%@); it is left as it is and nothing is saved",
               path.lastPathComponent, reason, moveError.localizedDescription]
            : [NSString stringWithFormat:@"%@ can't be read (%@); kept as %@",
               path.lastPathComponent, reason, aside.lastPathComponent];
    }
    return empty;
}

- (BOOL)writeToFile:(NSString *)path error:(NSError **)error {
    if (_keepsFile) {
        if (error) {
            *error = [NSError errorWithDomain:NSCocoaErrorDomain code:NSFileWriteUnknownError userInfo:@{
                NSLocalizedDescriptionKey: @"the unreadable file could not be moved aside",
            }];
        }
        return NO;
    }
    NSData *data = [self archivedDataWithError:error];
    return data && [data writeToFile:path options:NSDataWritingAtomic error:error];
}

@end
