//
//  DownloadLink.mm
//  foo_jl_tidal_mac
//

#import "DownloadLink.h"
#import "URLUtils.h"

@implementation JLTidalDownloadLink

+ (NSString *)saveKeyForPath:(NSString *)path {
    if (path.length == 0) return nil;
    auto parsed = tidal::parseURL(std::string(path.UTF8String));
    if (!parsed.has_value() || parsed->type != tidal::TidalContentType::Track) return nil;
    NSString *trackID = [NSString stringWithUTF8String:parsed->id.c_str()];
    if (trackID.length == 0) return nil;
    if (!parsed->quality) return trackID;
    return [NSString stringWithFormat:@"%@|%@", trackID, JLTidalQualityToString(*parsed->quality)];
}

@end
