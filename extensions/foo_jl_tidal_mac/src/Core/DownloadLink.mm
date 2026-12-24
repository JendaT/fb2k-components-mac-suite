//
//  DownloadLink.mm
//  foo_jl_tidal_mac
//

#import "DownloadLink.h"
#import "URLUtils.h"

// Only tidal:// and https:// paths can be TIDAL locations. Checking first
// keeps local files away from the URL parser, which logs (at debug level)
// every path NSURL cannot read, such as a file:// path with spaces.
static BOOL mayBeTidalLocation(NSString *path) {
    if (path.length == 0) return NO;
    NSRange head = NSMakeRange(0, MIN(path.length, (NSUInteger)8));
    return [path rangeOfString:@"tidal:" options:NSCaseInsensitiveSearch | NSAnchoredSearch range:head].location != NSNotFound ||
           [path rangeOfString:@"https:" options:NSCaseInsensitiveSearch | NSAnchoredSearch range:head].location != NSNotFound;
}

@implementation JLTidalDownloadLink

+ (NSString *)saveKeyForPath:(NSString *)path {
    if (!mayBeTidalLocation(path)) return nil;
    auto parsed = tidal::parseURL(std::string(path.UTF8String));
    if (!parsed.has_value() || parsed->type != tidal::TidalContentType::Track) return nil;
    NSString *trackID = [NSString stringWithUTF8String:parsed->id.c_str()];
    if (trackID.length == 0) return nil;
    if (!parsed->quality) return trackID;
    return [NSString stringWithFormat:@"%@|%@", trackID, JLTidalQualityToString(*parsed->quality)];
}

+ (NSString *)trackIDForPath:(NSString *)path tagValue:(NSString *)tagValue {
    if (mayBeTidalLocation(path)) {
        auto parsed = tidal::parseURL(std::string(path.UTF8String));
        if (parsed.has_value()) {
            if (parsed->type != tidal::TidalContentType::Track) return nil;
            return [NSString stringWithUTF8String:parsed->id.c_str()];
        }
    }
    NSString *value = [tagValue stringByTrimmingCharactersInSet:
                       [NSCharacterSet whitespaceAndNewlineCharacterSet]];
    // TIDAL track ids are numeric; the same rule the URL parser applies
    // before an id goes into an API path.
    if (value.length == 0 || value.length > 20) return nil;
    for (NSUInteger i = 0; i < value.length; i++) {
        unichar c = [value characterAtIndex:i];
        if (c < '0' || c > '9') return nil;
    }
    return value;
}

+ (NSArray<NSNumber *> *)substitutionIndicesForImportedIDs:(NSArray<NSString *> *)importedIDs
                                                   localIDs:(NSArray<NSString *> *)localIDs {
    NSMutableDictionary<NSString *, NSNumber *> *firstLocal = [NSMutableDictionary dictionary];
    for (NSUInteger k = 0; k < localIDs.count; k++) {
        NSString *trackID = localIDs[k];
        if (trackID.length > 0 && !firstLocal[trackID]) firstLocal[trackID] = @(k);
    }
    NSMutableArray<NSNumber *> *out = [NSMutableArray arrayWithCapacity:importedIDs.count];
    for (NSString *trackID in importedIDs) {
        NSNumber *k = trackID.length > 0 ? firstLocal[trackID] : nil;
        [out addObject:k ?: @(NSNotFound)];
    }
    return out;
}

@end
