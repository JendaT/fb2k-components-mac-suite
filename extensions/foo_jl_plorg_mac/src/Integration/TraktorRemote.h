//
//  TraktorRemote.h
//  foo_plorg_mac
//
//  Traktor as the other side of playlist links: reads its collection, matches
//  its tracks with foobar2000's, and changes its playlists while it is closed.
//

#pragma once

#import "LinkTypes.h"

#include "../Core/TraktorPathMap.h"

NS_ASSUME_NONNULL_BEGIN

// Main thread only. Files are touched on one background queue, so a share that
// hangs can hold up links but never foobar2000.
@interface PlorgTraktorRemote : NSObject <PlorgLinkRemote>

// After a traktor_* or mirror_* setting changed.
- (void)settingsChanged;

// Looks at the collection anew for statusText.
- (void)refreshStatus:(void (^)(void))completion;

// The folder rules used while none are saved, or an error. Uses job's library.
- (void)suggestRules:(LinkReadJobPtr)job
          completion:(void (^)(std::vector<plorg_link::FolderRule> rules, NSString *_Nullable error))completion;

@end

NS_ASSUME_NONNULL_END
