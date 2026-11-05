//
//  DragPayload.h
//  foo_simplaylist_mac
//
//  Shape check for the TIDAL browser's drag payload. Foundation only; unit
//  tested in Tests/DragPayloadTests.mm.
//

#pragma once

#import <Foundation/Foundation.h>

namespace simplaylist {

// The unarchiver's class allowlist restricts which classes may appear, not
// where: a crafted pasteboard can still deliver an array root, a string under
// "urls" or a non-string entry, and the typed sends in the drop handler would
// then throw. Returns the URL strings only for a dictionary root holding an
// array of strings, otherwise nil. Keys other than "urls" are ignored, because
// the producer also sends "type". The size cap bounds the handler's work.
inline NSArray<NSString *> *validatedTidalDragURLs(id unarchived) {
    static const NSUInteger kMaxDragEntries = 1000000;
    if (![unarchived isKindOfClass:[NSDictionary class]]) return nil;
    id urls = ((NSDictionary *)unarchived)[@"urls"];
    if (![urls isKindOfClass:[NSArray class]]) return nil;
    if ([(NSArray *)urls count] > kMaxDragEntries) return nil;
    for (id url in (NSArray *)urls) {
        if (![url isKindOfClass:[NSString class]]) return nil;
    }
    return urls;
}

}  // namespace simplaylist
