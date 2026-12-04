//
//  BCLabelParser.h
//  Bandcamp's search answer reduced to: is the page of a given host a label (Foundation only).
//

#pragma once

#import <Foundation/Foundation.h>
#include "LabelCore.h"

NS_ASSUME_NONNULL_BEGIN

@interface BCLabelParser : NSObject
// The result of `auto.results[]` whose `item_url_root` host equals `host` (lower case) decides: Label or NotLabel by
// `is_label`; NotFound when no result has that host. Unreadable when the answer is not JSON of that shape, or the
// matching result has no boolean `is_label`. Names are never used.
+ (bclabel::Answer)answerFromData:(NSData *)data host:(NSString *)host;
@end

NS_ASSUME_NONNULL_END
