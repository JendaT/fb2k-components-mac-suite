//
//  BiographyEmptyMessage.mm
//  foo_jl_biography_mac
//
//  The text of the panel's empty state
//

#import "BiographyEmptyMessage.h"

@implementation BiographyEmptyMessage

+ (NSString *)messageForArtist:(NSString *)artistName {
    if (artistName.length == 0) {
        return @"No track playing";
    }
    return [NSString stringWithFormat:@"No biography found for %@", artistName];
}

@end
