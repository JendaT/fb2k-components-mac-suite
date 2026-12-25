//
//  JLFileInfoView.h
//  foo_simplaylist_mac
//
//  The File Info element's view (display-profiles design B.5): a top row with the caption ("Selected", "Selected: 3 of
//  12", "Playing"), [Copy All] and [Show in Finder], then a scroll view with one non-editable, selectable text view that
//  holds the three sections as an attributed string. Section titles are semibold at the header font's size, names in the
//  secondary label colour, values in the label colour at the row font of display_size, as SimPlaylist's rows. A name and
//  its value share a line through a tab stop; a value's further lines (several values, a value's own line breaks) are line
//  separators in the same paragraph, so they wrap under the value column. With no track the top row hides and
//  "No track selected or playing" is centred, as Biography's empty state.
//
//  Copy (Cmd+C or the context menu) copies the selected text with each cut value whole: a value longer than
//  kShownValueLimit shows its first characters and "(N more characters)", and the run carries the whole value, which the
//  copy puts in its place. The context menu: Copy, Copy All, Copy Path, Show in Finder (enabled for a file only).
//
//  The backdrop is the controller's call (core/simplaylist/PanelHostParams.h, panelBackground): fill draws SimPlaylist's background
//  colour, ownBlur puts the shared glass container behind everything, neither leaves the host's backdrop showing (JL
//  Shell's card). The root has no intrinsic size, hugs at 1 and lays out by frames, so nothing inside sizes the element.
//
//  No foobar2000 SDK: AppKit and core/simplaylist/FileInfoModel.h only (Scripts/check_sdk_free.sh). Tested by
//  Tests/JLFileInfoViewTests.mm.
//

#import <Cocoa/Cocoa.h>

#ifdef __cplusplus
#include "simplaylist/FileInfoModel.h"
#include "../Core/CoreNames.h"
#endif

NS_ASSUME_NONNULL_BEGIN

// The attribute a cut value's run carries: the whole value, an NSString.
extern NSAttributedStringKey const JLFileInfoWholeValueAttribute;

@interface JLFileInfoTextView : NSTextView
// Copy, Copy All, Copy Path and Show in Finder; nil items are left out.
@property (nonatomic, copy, nullable) void (^onCopyAll)(void);
@property (nonatomic, copy, nullable) void (^onCopyPath)(void);
@property (nonatomic, copy, nullable) void (^onShowInFinder)(void);
@property (nonatomic) BOOL showInFinderEnabled;
// The text Copy puts on the pasteboard for the selection: each cut value whole, line separators as line breaks.
- (NSString *)copyTextForSelection;
// The context menu as it would show now.
- (NSMenu *)contextMenu;
@end

@interface JLFileInfoView : NSView

@property (nonatomic, readonly) NSTextField *captionLabel;
@property (nonatomic, readonly) NSButton *clipboardButton;  // [Copy All]
@property (nonatomic, readonly) NSButton *finderButton;
@property (nonatomic, readonly) NSScrollView *scrollView;
@property (nonatomic, readonly) JLFileInfoTextView *textView;
@property (nonatomic, readonly) NSTextField *emptyLabel;

// 0 compact, 1 normal, 2 large: display_size. Takes effect at the next showInfo:.
@property (nonatomic) NSInteger sizeVariant;
// SimPlaylist's background colour drawn behind everything.
@property (nonatomic) BOOL fill;
// The shared glass container behind everything.
@property (nonatomic) BOOL ownBlur;
// The top row (caption, [Copy All], [Show in Finder]); jl_chrome=none hides it, as it hides SimPlaylist's header. The
// context menu still has every action.
@property (nonatomic) BOOL showsTopRow;

@property (nonatomic, copy, nullable) void (^onCopyAll)(void);
@property (nonatomic, copy, nullable) void (^onCopyPath)(void);
@property (nonatomic, copy, nullable) void (^onShowInFinder)(void);
// The view was hidden or shown, or moved to or out of a window: the controller checks whether it shows.
@property (nonatomic, copy, nullable) void (^onVisibilityChanged)(void);

// Its window is set and nothing hides it.
@property (nonatomic, readonly) BOOL isShowing;

#ifdef __cplusplus
// The view as the model gives it; a cut value keeps its whole text in JLFileInfoWholeValueAttribute.
- (void)showInfo:(const simplaylist::fileinfo::FileInfoView &)info;
// The text showInfo: would put in the text view.
+ (NSAttributedString *)attributedTextFor:(const simplaylist::fileinfo::FileInfoView &)info
                              sizeVariant:(NSInteger)sizeVariant;
#endif
// Only the caption, for a pass whose track is the one shown.
- (void)setCaption:(NSString *)caption;

@end

NS_ASSUME_NONNULL_END
