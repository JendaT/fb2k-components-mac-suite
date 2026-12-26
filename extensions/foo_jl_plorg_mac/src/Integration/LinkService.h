//
//  LinkService.h
//  foo_plorg_mac
//
//  Playlist links for the UI, see core/plorg/LinkEngine.h. Playlists are named
//  by their foobar2000 (path-encoded) names. The dialogs use playlistLinks().
//

#pragma once

#import <Foundation/Foundation.h>

#include "plorg/LinkModel.h"

#include <optional>
#include <vector>

NS_ASSUME_NONNULL_BEGIN

// Main thread. Links, their state, the reviews or the status text changed.
extern NSNotificationName const PlorgLinksChangedNotification;
// Main thread. There is something new to review: right after a playlist was
// linked, or after Traktor was closed (if the user wants that).
extern NSNotificationName const PlorgLinkReviewSuggestedNotification;

// Main thread only.
@interface PlorgLinkService : NSObject

+ (instancetype)shared;

// Called from initquit.
- (void)start;
- (void)stop;

// After a traktor_* or mirror_* setting changed.
- (void)settingsChanged;

// Links are switched on and can be used.
@property (nonatomic, readonly) BOOL active;
// Switched on, but: why they can't be used, as a sentence.
@property (nonatomic, readonly, copy, nullable) NSString *problem;

#pragma mark Links

- (std::vector<jl::plorg::LinkInfo>)links;
// Cheap enough for drawing a row.
- (std::optional<jl::plorg::LinkInfo>)linkForPlaylist:(NSString *)playlistName;

// Why this playlist can't be linked to Traktor; nil = it can.
- (nullable NSString *)whyNotLinkable:(NSString *)playlistName;

#pragma mark Preferences

// One or two sentences: the collection that was found, whether Traktor runs.
@property (nonatomic, readonly) NSString *statusText;
// Looks at the collection for statusText, if it has not been read yet.
- (void)refreshStatus;

@end

// For the dialogs. A new link is first reviewed, see PlorgLinkReviewSuggestedNotification.
JL_HIDDEN jl::plorg::PlaylistLinks &playlistLinks();

NS_ASSUME_NONNULL_END
