//
//  SimPlaylistController+TagEdit.h
//  foo_simplaylist_mac
//
//  In-place tag editing, the controller's side (S47): whether a text the user clicked can be edited, what its tag holds,
//  and the save. The rules are core/simplaylist/TagEditRules.h's, the write Integration/TagWriter.h's, the view's side
//  SimPlaylistView+Edit.h. docs/TAG_EDITING.md has the whole path. Main thread.
//

#pragma once

#import "SimPlaylistController.h"
#import "SimPlaylistTagEdit.h"

NS_ASSUME_NONNULL_BEGIN

@interface SimPlaylistController (TagEdit)

// SimPlaylistViewDelegate's three methods, as it has them. A new request ends the one before it, which answers nil.
- (void)prepareTagEditOfColumnId:(NSString *)columnId
                         pattern:(NSString *)pattern
                         atIndex:(NSInteger)index
                      completion:(void (^)(SimPlaylistTagEdit *_Nullable edit))completion;
- (BOOL)tagEdit:(SimPlaylistTagEdit *)edit isAtIndex:(NSInteger)index;
- (BOOL)saveTagEdit:(SimPlaylistTagEdit *)edit text:(NSString *)text;

// At quit: the request in flight and the open edit let go of the host's handles. Nothing is saved after it.
- (void)releaseTagEditsForQuit;

@end

NS_ASSUME_NONNULL_END
