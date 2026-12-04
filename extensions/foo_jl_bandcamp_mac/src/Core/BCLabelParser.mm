//
//  BCLabelParser.mm
//

#import "BCLabelParser.h"

@implementation BCLabelParser

+ (bclabel::Answer)answerFromData:(NSData *)data host:(NSString *)host {
    using bclabel::Answer;
    if (data.length == 0 || host.length == 0) return Answer::Unreadable;
    id root = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
    if (![root isKindOfClass:NSDictionary.class]) return Answer::Unreadable;
    id autoObj = ((NSDictionary *)root)[@"auto"];
    if (![autoObj isKindOfClass:NSDictionary.class]) return Answer::Unreadable;
    id results = ((NSDictionary *)autoObj)[@"results"];
    if (![results isKindOfClass:NSArray.class]) return Answer::Unreadable;

    const std::string wanted = host.UTF8String ?: "";
    for (id item in (NSArray *)results) {
        if (![item isKindOfClass:NSDictionary.class]) continue;
        id rootUrl = ((NSDictionary *)item)[@"item_url_root"];
        if (![rootUrl isKindOfClass:NSString.class]) continue;
        const std::string got = bclabel::hostOf([(NSString *)rootUrl UTF8String] ?: "");
        if (got.empty() || got != wanted) continue;
        id flag = ((NSDictionary *)item)[@"is_label"];
        if (![flag isKindOfClass:NSNumber.class] || CFGetTypeID((__bridge CFTypeRef)flag) != CFBooleanGetTypeID())
            return Answer::Unreadable;
        return [flag boolValue] ? Answer::Label : Answer::NotLabel;
    }
    return Answer::NotFound;
}

@end
