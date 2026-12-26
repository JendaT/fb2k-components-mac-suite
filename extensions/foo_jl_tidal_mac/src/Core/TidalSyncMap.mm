//
//  TidalSyncMap.mm
//  foo_jl_tidal_mac
//

#import "TidalSyncMap.h"
#import "TidalConvert.h"

using jl::ns;
using jl::optStr;
using jl::str;

// A mutable dictionary holding immutable ones, as the file has always had it.
static NSMutableDictionary *propertyList(const jl::Json &object) {
    NSMutableDictionary *result = [NSMutableDictionary dictionary];
    for (const auto &member : *object.asObject()) {
        const std::string *text = member.value.asString();
        result[ns(member.key)] = text ? ns(*text) : [propertyList(member.value) copy];
    }
    return result;
}

static jl::CivilTime localTime(NSDate *date) {
    NSCalendar *calendar = [NSCalendar calendarWithIdentifier:NSCalendarIdentifierGregorian];
    NSDateComponents *parts = [calendar components:NSCalendarUnitYear | NSCalendarUnitMonth | NSCalendarUnitDay |
                                                   NSCalendarUnitHour | NSCalendarUnitMinute | NSCalendarUnitSecond
                                          fromDate:date];
    return {{(int)parts.year, (int)parts.month, (int)parts.day}, (int)parts.hour, (int)parts.minute, (int)parts.second};
}

@implementation JLTidalSyncMap {
    tidal::SyncMap _core;
}

- (id)copyWithZone:(NSZone *)zone {
    JLTidalSyncMap *map = [[JLTidalSyncMap alloc] init];
    map->_core = _core;
    return map;
}

- (tidal::SyncMap &)core { return _core; }

- (NSDictionary<NSString *, NSString *> *)uuidToGUID { return tidal::dictionary(_core.entries().uuidToGuid); }
- (BOOL)needsPull { return _core.needsPull; }
- (void)setNeedsPull:(BOOL)needsPull { _core.needsPull = needsPull; }

- (void)takeUserID:(NSString *)userID { _core.takeUserId(str(userID)); }

- (NSString *)refusalForUserID:(NSString *)userID push:(BOOL)push {
    return tidal::nsOrNil(_core.refusal(str(userID), push));
}

- (void)setName:(NSString *)name playlistGUID:(NSString *)guid forUUID:(NSString *)uuid {
    _core.setName(str(name), optStr(guid), str(uuid));
}

- (void)removeUUID:(NSString *)uuid { _core.remove(str(uuid)); }
- (void)unlinkUUID:(NSString *)uuid { _core.unlink(str(uuid)); }

- (NSData *)archivedDataWithError:(NSError **)error {
    return [NSKeyedArchiver archivedDataWithRootObject:propertyList(_core.stored())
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
    auto core = tidal::SyncMap::fromStored(tidal::jsonFrom(combined));
    if (!core) return nil;
    JLTidalSyncMap *map = [[self alloc] init];
    map->_core = std::move(*core);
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

    const std::string name = str(path.lastPathComponent);
    const std::string aside = tidal::unreadableFileName(name, localTime(date));
    NSString *asidePath = [[path stringByDeletingLastPathComponent] stringByAppendingPathComponent:ns(aside)];
    NSError *moveError = nil;
    const bool moved = [[NSFileManager defaultManager] moveItemAtPath:path toPath:asidePath error:&moveError];
    if (message) {
        *message = ns(tidal::unreadableFileMessage(name, str(error.localizedDescription), aside,
                                                   moved ? std::nullopt : std::optional(str(moveError.localizedDescription))));
    }
    JLTidalSyncMap *empty = [[self alloc] init];
    empty->_core = tidal::SyncMap::ofUnreadableFile(!moved);
    return empty;
}

- (BOOL)writeToFile:(NSString *)path error:(NSError **)error {
    if (_core.keepsFile()) {
        if (error) {
            *error = [NSError errorWithDomain:NSCocoaErrorDomain code:NSFileWriteUnknownError userInfo:@{
                NSLocalizedDescriptionKey: ns(tidal::kSyncMapNotWritten),
            }];
        }
        return NO;
    }
    NSData *data = [self archivedDataWithError:error];
    return data && [data writeToFile:path options:NSDataWritingAtomic error:error];
}

@end
