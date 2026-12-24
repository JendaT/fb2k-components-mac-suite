//
//  SyncMap.mm
//  foo_jl_tidal_mac
//

#import "SyncMap.h"

static NSString * const kUUIDToNameKey = @"uuidToName";
static NSString * const kNameToUUIDKey = @"nameToUUID";
static NSString * const kUUIDToGUIDKey = @"uuidToGUID";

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
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _names = [NSMutableDictionary dictionary];
        _uuids = [NSMutableDictionary dictionary];
        _guids = [NSMutableDictionary dictionary];
    }
    return self;
}

- (id)copyWithZone:(NSZone *)zone {
    JLTidalSyncMap *map = [[JLTidalSyncMap alloc] init];
    [map->_names setDictionary:_names];
    [map->_uuids setDictionary:_uuids];
    [map->_guids setDictionary:_guids];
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

- (void)adoptPlaylistGUIDs:(NSDictionary<NSString *, NSString *> *)guidByUUID {
    NSDictionary<NSString *, NSString *> *names = [JLTidalSyncMap namesForUUIDToName:_names nameToUUID:_uuids];
    for (NSString *uuid in guidByUUID) {
        NSString *guid = guidByUUID[uuid];
        if (_guids[uuid] || !names[uuid] || [_guids allKeysForObject:guid].count > 0) continue;
        _names[uuid] = names[uuid];
        _guids[uuid] = guid;
    }
}

- (void)removeUUID:(NSString *)uuid {
    [_names removeObjectForKey:uuid];
    [_guids removeObjectForKey:uuid];
    [_uuids removeObjectsForKeys:[_uuids allKeysForObject:uuid]];
}

- (NSData *)archivedDataWithError:(NSError **)error {
    NSDictionary *combined = @{
        kUUIDToNameKey: [_names copy],
        kNameToUUIDKey: [_uuids copy],
        kUUIDToGUIDKey: [_guids copy],
    };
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

    JLTidalSyncMap *map = [[self alloc] init];
    [map->_names setDictionary:stringPairs(combined[kUUIDToNameKey])];
    [map->_uuids setDictionary:stringPairs(combined[kNameToUUIDKey])];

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
    return map;
}

@end
