//
//  LinkService.h
//  foo_plorg_mac
//
//  Keeps foobar2000 playlists in step with the Traktor playlists they are
//  linked to. A change made in foobar2000 is written to Traktor by itself once
//  Traktor is closed; anything else becomes a review the user decides about.
//  See FOUNDATION.md, "Playlist links".
//
//  Playlists are named by their foobar2000 (path-encoded) names. A method that
//  returns a sentence returns nil when it worked. Completions come on the main
//  thread, but not once links were switched off or foobar2000 quits.
//

#pragma once

#import "LinkTypes.h"

#include "../Core/TraktorPathMap.h"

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

@property (nonatomic, readonly) NSArray<PlorgLinkInfo *> *links;
// Cheap enough for drawing a row.
- (nullable PlorgLinkInfo *)linkForPlaylist:(NSString *)playlistName;

// The tracks of a link that only one side can have, with the reasons.
- (NSArray<PlorgLinkRow *> *)waitingRowsForLink:(NSString *)linkId;

// Why this playlist can't be linked to Traktor; nil = it can.
- (nullable NSString *)whyNotLinkable:(NSString *)playlistName;

// Traktor's folders and playlists, for a picker.
- (void)loadTraktorTree:(void (^)(PlorgRemoteNode *_Nullable root, NSString *_Nullable error))completion;
// Why a new Traktor playlist or folder can't have this name; nil = it can.
- (nullable NSString *)problemWithTraktorName:(NSString *)name;

// A new link is first reviewed, see PlorgLinkReviewSuggestedNotification.
- (nullable NSString *)linkPlaylist:(NSString *)playlistName
                         toPlaylist:(PlorgRemoteNode *)playlist
                              start:(PlorgLinkStart)start;
// To a playlist that is made when Traktor is next written. Folders that don't
// exist are made too.
- (nullable NSString *)linkPlaylist:(NSString *)playlistName
                   toNewPlaylist:(NSString *)name
                        inFolder:(NSArray<NSString *> *)folder;

// Neither playlist is changed.
- (void)unlink:(NSString *)linkId;

// Gives a link another foobar2000 playlist or another Traktor playlist (pass
// the one that changes). It starts over, with a review.
- (nullable NSString *)relink:(NSString *)linkId
              foobarPlaylist:(nullable NSString *)playlistName
             traktorPlaylist:(nullable PlorgRemoteNode *)playlist
                       start:(PlorgLinkStart)start;

// Makes a foobar2000 playlist with the tracks of a Traktor playlist in a folder
// of the tree ([] = top level). message: a sentence, "" = all of it went well;
// newName is nil when there is no playlist.
- (void)importTraktorPlaylist:(PlorgRemoteNode *)playlist
                     toFolder:(NSArray<NSString *> *)folder
                       linked:(BOOL)linked
                   completion:(void (^)(NSString *_Nullable newName, NSString *message))completion;

#pragma mark Review

@property (nonatomic, readonly) NSArray<PlorgLinkReview *> *reviews;

// Reads both sides again, changes foobar2000's playlists, and Traktor's if it
// is closed. One result per choice.
- (void)apply:(NSArray<PlorgLinkChoice *> *)choices
    completion:(void (^)(NSArray<PlorgLinkResult *> *results))completion;

// No review of these links until one of their playlists changes again.
- (void)skip:(NSArray<NSString *> *)linkIds;

// Reads everything again now. Also worth it when the reviews are opened.
- (void)checkNow;

#pragma mark Preferences

// One or two sentences: the collection that was found, whether Traktor runs.
@property (nonatomic, readonly) NSString *statusText;
// Looks at the collection for statusText, if it has not been read yet.
- (void)refreshStatus;

// NO: none saved, suggested ones are used.
- (BOOL)getSavedFolderRules:(std::vector<plorg_link::FolderRule> &)rules;
- (void)saveFolderRules:(const std::vector<plorg_link::FolderRule> &)rules;
- (void)suggestFolderRules:(void (^)(std::vector<plorg_link::FolderRule> rules, NSString *_Nullable error))completion;

@end

#pragma mark - For foobar2000's callbacks

// Return at once unless the playlist is linked. Main thread.
void PlorgLinksPlaylistEdited(t_size playlist);
void PlorgLinksItemsReplaced(t_size playlist,
                             const pfc::list_base_const_t<playlist_callback::t_on_items_replaced_entry> &items);
void PlorgLinksPlaylistRenamed(t_size playlist, const char *name, t_size length);
void PlorgLinksPlaylistsRemoved();

NS_ASSUME_NONNULL_END
