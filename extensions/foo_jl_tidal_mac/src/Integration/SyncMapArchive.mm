//
//  SyncMapArchive.mm
//  foo_jl_tidal_mac
//

#import "SyncMapArchive.h"
#import "../Core/TidalConvert.h"
#include "tidal/TidalLog.h"

using jl::ns;
using jl::str;

namespace tidal {

static jl::Error errorFrom(NSError *error) { return {jl::ErrorKind::Failed, static_cast<int>(error.code), str(error.localizedDescription)}; }

// A mutable dictionary holding immutable ones, as the file has always had it.
static NSMutableDictionary *propertyList(const jl::Json &object) {
    NSMutableDictionary *result = [NSMutableDictionary dictionary];
    for (const auto &member : *object.asObject()) {
        const std::string *text = member.value.asString();
        result[ns(member.key)] = text ? ns(*text) : [propertyList(member.value) copy];
    }
    return result;
}

static jl::CivilTime localTime() {
    NSCalendar *calendar = [NSCalendar calendarWithIdentifier:NSCalendarIdentifierGregorian];
    NSDateComponents *parts = [calendar components:NSCalendarUnitYear | NSCalendarUnitMonth | NSCalendarUnitDay |
                                                   NSCalendarUnitHour | NSCalendarUnitMinute | NSCalendarUnitSecond
                                          fromDate:[NSDate date]];
    return {{(int)parts.year, (int)parts.month, (int)parts.day}, (int)parts.hour, (int)parts.minute, (int)parts.second};
}

static jl::Result<std::optional<jl::Json>> readArchive(const std::string &path) {
    @autoreleasepool {
        NSError *error = nil;
        NSData *data = [NSData dataWithContentsOfFile:ns(path) options:0 error:&error];
        if (!data) {
            const bool isMissing = [error.domain isEqualToString:NSCocoaErrorDomain] && error.code == NSFileReadNoSuchFileError;
            if (isMissing) return std::optional<jl::Json>();
            return errorFrom(error);
        }
        // More classes than the map uses: a bad value must cost its own entry,
        // not the whole file.
        NSSet *allowedClasses = [NSSet setWithObjects:
                                 [NSDictionary class], [NSString class], [NSArray class], [NSNumber class],
                                 [NSData class], [NSDate class], [NSNull class], [NSUUID class], nil];
        id map = [NSKeyedUnarchiver unarchivedObjectOfClasses:allowedClasses fromData:data error:&error];
        if (!map && error) return errorFrom(error);
        return std::optional(jsonFrom(map));
    }
}

static jl::Status writeArchive(const std::string &path, const jl::Json &map) {
    @autoreleasepool {
        NSError *error = nil;
        NSData *data = [NSKeyedArchiver archivedDataWithRootObject:propertyList(map) requiringSecureCoding:YES error:&error];
        if (data && [data writeToFile:ns(path) options:NSDataWritingAtomic error:&error]) return std::monostate{};
        return errorFrom(error);
    }
}

static jl::Status renameFile(const std::string &from, const std::string &to) {
    @autoreleasepool {
        NSError *error = nil;
        if ([[NSFileManager defaultManager] moveItemAtPath:ns(from) toPath:ns(to) error:&error]) return std::monostate{};
        return errorFrom(error);
    }
}

SyncMapFile archivedSyncMapFile(std::function<std::string()> path) {
    return {.path = std::move(path), .read = readArchive, .write = writeArchive, .rename = renameFile, .localTime = localTime};
}

std::string syncMapPath(NSString *library, NSString *applicationSupport) {
    // The fb2k v2 profile is ~/Library/foobar2000-v2, not
    // ~/Library/Application Support/foobar2000-v2, and only what is in it
    // travels with a copied or restored profile.
    NSString *profile = [library stringByAppendingPathComponent:@"foobar2000-v2"];
    NSString *path = [profile stringByAppendingPathComponent:@"tidal_sync_map.plist"];
    NSFileManager *files = [NSFileManager defaultManager];
    if ([files fileExistsAtPath:path]) return str(path);

    NSString *legacyPath = [[applicationSupport stringByAppendingPathComponent:@"foobar2000-v2"]
                            stringByAppendingPathComponent:@"tidal_sync_map.plist"];
    if (![files fileExistsAtPath:legacyPath]) return str(path);
    [files createDirectoryAtPath:profile withIntermediateDirectories:YES attributes:nil error:nil];
    NSError *error = nil;
    if ([files copyItemAtPath:legacyPath toPath:path error:&error]) {
        logInfo("PlaylistSync: migrated sync map into the foobar2000 profile");
        return str(path);
    }
    logError([[NSString stringWithFormat:@"PlaylistSync: could not migrate sync map (%@); using the old location",
               error.localizedDescription ?: @"unknown error"] UTF8String]);
    return str(legacyPath);
}

SyncMapFile syncMapFile() {
    return archivedSyncMapFile([] {
        @autoreleasepool {
            const auto folder = [](NSSearchPathDirectory which) {
                return NSSearchPathForDirectoriesInDomains(which, NSUserDomainMask, YES).firstObject;
            };
            return syncMapPath(folder(NSLibraryDirectory), folder(NSApplicationSupportDirectory));
        }
    });
}

} // namespace tidal
