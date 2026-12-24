//
//  LinkPickerController.h
//  foo_plorg_mac
//
//  A sheet with Traktor's folders and playlists: to link a foobar2000 playlist
//  to one of them, or to import one.
//

#pragma once

#import <Cocoa/Cocoa.h>

NS_ASSUME_NONNULL_BEGIN

// Stays alive until its sheet is closed.
@interface PlorgLinkPickerController : NSWindowController

// playlistName: foobar2000's (path-encoded); title: the name people see.
// linkId: the link that gets another Traktor playlist; nil = a new link.
+ (void)linkPlaylist:(NSString *)playlistName
               title:(NSString *)title
           relinking:(nullable NSString *)linkId
            inWindow:(NSWindow *)window;

// Into a folder of the tree ([] = top level). completion: foobar2000's name of
// the new playlist; not called when none was made.
+ (void)importToFolder:(NSArray<NSString *> *)folder
              inWindow:(NSWindow *)window
            completion:(void (^)(NSString *newName))completion;

@end

NS_ASSUME_NONNULL_END
