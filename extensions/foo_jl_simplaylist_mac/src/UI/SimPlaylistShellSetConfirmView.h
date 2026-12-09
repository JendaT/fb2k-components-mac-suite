//
//  SimPlaylistShellSetConfirmView.h
//  foo_simplaylist_mac
//
//  Try JL Shell's install confirmation (P17): the NSAlert's accessory view, in place of a long informative text. A table
//  of what the click installs, Core/ShellDependencyRules.h's shellSetConfirmRows, one row per member in three columns:
//  the name (13 pt, label colour), the version (13 pt, monospaced digits) and the size (right-aligned, secondary label
//  colour, monospaced digits), 16 pt apart. Each cell's tooltip is its row's detail, the asset and the release's tag (an
//  NSGridRow can't hold one, R7). A skipped member's row spans the version and size columns, in secondary label colour.
//  Under the table, 10 pt below, the note (shellSetConfirmNote), 11 pt in secondary label colour: where the downloads
//  come from, wrapping; where they go, on one line truncated in the middle, the whole line as its tooltip (R7); the
//  restart, wrapping. The wrapping lines never break after a hyphen or a slash, so the repository's name and "SHA-256"
//  stay whole (the mid-word breaks this view replaces): a word joiner follows each, and the note isn't selectable, so
//  none reaches the clipboard.
//
//  Frame-based, as NSAlert takes an accessory view: the width is the table's fitting width, at least 340 and at most 420;
//  the note wraps to that width (its fields' preferredMaxLayoutWidth set before they are measured, R7) and the height
//  fits everything. Widths are of the text (alignment rects): a text field's frame overhangs its text by its insets.
//
//  No SDK (Scripts/check_sdk_free.sh): AppKit and pure Core headers only. Tested offscreen, with no window, by
//  Tests/SimPlaylistShellSetConfirmViewTests.mm.
//

#pragma once

#import <Cocoa/Cocoa.h>

#include "../Core/ShellDependencyRules.h"

#include <vector>

NS_ASSUME_NONNULL_BEGIN

extern const CGFloat SimPlaylistShellSetConfirmMinWidth;  // 340
extern const CGFloat SimPlaylistShellSetConfirmMaxWidth;  // 420

// The text as the note's wrapping lines show it: a word joiner (U+2060) after each hyphen and slash.
NSString *SimPlaylistShellSetConfirmUnbroken(NSString *text);

@interface SimPlaylistShellSetConfirmView : NSView
+ (instancetype)viewWithRows:(const std::vector<simplaylist::ShellSetConfirmRow> &)rows
                        note:(const simplaylist::ShellSetConfirmNote &)note;
// The table: a row per member, three columns.
@property (nonatomic, readonly) NSGridView *grid;
// The note's lines, top to bottom: where from, where to, the restart.
@property (nonatomic, readonly) NSTextField *sourceField;
@property (nonatomic, readonly) NSTextField *folderField;
@property (nonatomic, readonly) NSTextField *restartField;
@end

NS_ASSUME_NONNULL_END
