//
//  PlorgPathCodec.mm
//  foo_plorg_mac
//

#import "PlorgPathCodec.h"

#include "Bridge.h"
#include "plorg/PathCodec.h"

NSString * const PlorgPathSeparator = @" \u00BB ";

@implementation PlorgPathCodec

+ (NSArray<NSString *> *)splitEncodedName:(NSString *)encodedName {
    NSMutableArray<NSString *> *out = [NSMutableArray array];
    for (const std::string &part : jl::plorg::splitEncodedName(jl::str(encodedName))) [out addObject:PlorgNameText(part)];
    return out;
}

@end

NSString *PlorgNameText(std::string_view name) {
    NSString *mark = @"";
    while (name.starts_with("\uFEFF")) {
        mark = [mark stringByAppendingString:@"\uFEFF"];
        name.remove_prefix(3);
    }
    return mark.length > 0 ? [mark stringByAppendingString:jl::ns(name)] : jl::ns(name);
}
