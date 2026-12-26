//
//  SimPlaylistNoteEditor.h
//  foo_simplaylist_mac
//
//  The dialog a note is written in (docs/NOTES.md): its text, on as many lines as the user likes, and its style. Return
//  saves and Option+Return starts a line. SDK-free (Scripts/check_sdk_free.sh), so Tests/SimPlaylistNoteEditorTests.mm
//  builds it window-less. Main thread.
//

#pragma once

#import <Cocoa/Cocoa.h>

NS_ASSUME_NONNULL_BEGIN

@interface SimPlaylistNoteEditor : NSObject

// problem: why the last try was not saved, nil for the first. A style that isn't one of ours stays unless another is picked.
- (instancetype)initWithTitle:(NSString *)title
                         text:(NSString *)text
                        style:(NSString *)style
                      problem:(nullable NSString *)problem NS_DESIGNATED_INITIALIZER;
- (instancetype)init NS_UNAVAILABLE;

// Runs the run loop until the user is done. NO for Cancel.
- (BOOL)run;

@property (nonatomic, readonly) NSString *text;
@property (nonatomic, readonly) NSString *style;

// For the tests.
@property (nonatomic, readonly) NSAlert *alert;
@property (nonatomic, readonly) NSTextView *textView;
@property (nonatomic, readonly) NSPopUpButton *stylePopUp;

@end

NS_ASSUME_NONNULL_END
