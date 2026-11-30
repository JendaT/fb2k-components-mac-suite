//
//  ActivateSelfTest.h
//  foo_plorg_mac
//
//  [plorg activate selftest] TEMPORARY live check that the tree follows
//  foobar2000's active playlist. Revert the commit that added this file before
//  merging (then run build.sh --regenerate: the Xcode project is generated from src/).
//

#pragma once

#import <Cocoa/Cocoa.h>
#import "../UI/PlaylistOrganizerController.h"

#include <cstddef>

NS_ASSUME_NONNULL_BEGIN

// The first plorg panel's viewDidLoad; schedules the test once per start
void PlorgActivateSelfTestControllerReady(PlaylistOrganizerController *controller);
// Every on_playlist_activate callback
void PlorgActivateSelfTestCallback(size_t from, size_t to);
// Every activatePlaylistNamed: call
void PlorgActivateSelfTestActivateNamed(void);
// revealNode: selected a row to follow the active playlist
void PlorgActivateSelfTestFollowSelected(void);
// outlineViewSelectionDidChange: ignored a change made by the follow
void PlorgActivateSelfTestSelectionIgnored(void);

@interface PlaylistOrganizerController (PlorgActivateSelfTest)
// nil when the tree would follow an activation, else why it would not
- (nullable NSString *)plorgSelfTestBusyReason;
@end

NS_ASSUME_NONNULL_END
