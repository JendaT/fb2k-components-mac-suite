//
//  LinkFoldersController.h
//  foo_plorg_mac
//
//  A sheet to edit which folder in foobar2000 a folder on one of Traktor's
//  disks is.
//

#pragma once

#import <Cocoa/Cocoa.h>

NS_ASSUME_NONNULL_BEGIN

// Stays alive until its sheet is closed.
@interface PlorgLinkFoldersController : NSWindowController

+ (void)presentIn:(NSWindow *)window;

@end

NS_ASSUME_NONNULL_END
