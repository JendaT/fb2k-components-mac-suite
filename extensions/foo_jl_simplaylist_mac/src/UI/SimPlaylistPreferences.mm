//
//  SimPlaylistPreferences.mm
//  foo_simplaylist_mac
//
//  Preferences page for SimPlaylist
//

#import "SimPlaylistPreferences.h"
#import "../Core/AlbumArtCache.h"
#import "../Core/ConfigHelper.h"
#import "../Core/SimPlaylistNotifications.h"
#import "../Core/GroupPreset.h"
#import "../Core/GroupPresetStore.h"
#import "../Core/ColumnDefinition.h"
#include "../Core/DisplayStyleOptions.h"
#import "../Core/TitleFormatHelper.h"
#import "../fb2k_sdk.h"
#import "../../../../shared/PreferencesCommon.h"
#include "../Core/BrowsingPrefs.h"
#include "../Core/PanelHostParams.h"
#include "../Core/PlaylistRef.h"
#include "../Integration/ComponentInfo.h"
#include "../Integration/LibrarySelectionSort.h"
#include "../Integration/PlayRouterService.h"
#include "../Integration/SDKGuard.h"
#include "../Integration/SdkPlaylistHost.h"
#include "../Integration/SimPlaylistSettingsLoader.h"
#import "../Integration/WelcomeCoordinator.h"

// What artDragBaseColumnWidth holds between drags. No width is below 0.
static const double kNoArtDrag = -1;

// Flipped view for top-to-bottom layout (unique class name per extension)
@interface SimPlaylistFlippedView : NSView
@end
@implementation SimPlaylistFlippedView
- (BOOL)isFlipped { return YES; }
@end

@interface SimPlaylistPreferencesController () <NSTextFieldDelegate>
@property (nonatomic, strong) NSPopUpButton *presetPopup;
@property (nonatomic, strong) NSTextField *headerPatternField;
@property (nonatomic, strong) NSTextField *subgroupPatternField;
@property (nonatomic, strong) NSTextField *headerPatternWarning;
@property (nonatomic, strong) NSTextField *subgroupPatternWarning;
@property (nonatomic, strong) NSTextField *headerPatternPreview;
@property (nonatomic, strong) NSTextField *subgroupPatternPreview;
@property (nonatomic, strong) NSSlider *albumArtSizeSlider;
@property (nonatomic, strong) NSTextField *albumArtSizeLabel;
@property (nonatomic, strong) NSTextField *artCacheSizeLabel;
@property (nonatomic, strong) NSPopUpButton *headerStylePopup;
@property (nonatomic, strong) NSButton *nowPlayingShadingCheckbox;
@property (nonatomic, strong) NSButton *showFirstSubgroupCheckbox;
@property (nonatomic, strong) NSButton *hideSingleSubgroupCheckbox;
@property (nonatomic, strong) NSButton *dimParenthesesCheckbox;
@property (nonatomic, strong) NSButton *showGroupDurationCheckbox;
@property (nonatomic, strong) NSPopUpButton *displaySizePopup;
@property (nonatomic, strong) NSPopUpButton *headerSizePopup;
@property (nonatomic, strong) NSPopUpButton *headerAccentPopup;
@property (nonatomic, strong) NSPopUpButton *groupHeaderSpacingPopup;
@property (nonatomic, strong) NSTextField *groupHeaderSpacingLabel;
@property (nonatomic, strong) NSPopUpButton *inlineAlbumSpacingPopup;  // shown instead of the above for Inline
@property (nonatomic, strong) NSTextField *inlineAlbumSpacingLabel;
@property (nonatomic, strong) NSButton *glassBackgroundCheckbox;
@property (nonatomic, strong) NSButton *debugRenderingCheckbox;
@property (nonatomic, strong) NSButton *dragToFinderMoveCheckbox;
@property (nonatomic, strong) NSButton *preserveQueueCheckbox;
@property (nonatomic, strong) NSButton *keepPlayingPlaylistCheckbox;
@property (nonatomic, strong) NSPopover *keepPlayingHelpPopover;
@property (nonatomic, strong) NSButton *sortLibrarySelectionCheckbox;
@property (nonatomic, strong) NSTextField *librarySortPatternField;
@property (nonatomic, strong) NSTextField *librarySortNote;  // shows a pattern warning instead when there is one
@property (nonatomic, strong) NSPopUpButton *queueDisplayStylePopup;
@property (nonatomic, strong) NSPopUpButton *displayStylePopup;
@property (nonatomic, strong) NSTextField *rowsGroupHeadersLabel;
@property (nonatomic, strong) NSPopUpButton *rowsGroupHeadersPopup;  // enabled in Rows only
@property (nonatomic, strong) NSTextField *gridTileSizeLabel;
@property (nonatomic, strong) NSPopUpButton *gridTileSizePopup;  // enabled in Grid only
@property (nonatomic, strong) NSPopUpButton *finderOpenBehaviorPopup;
@property (nonatomic, strong) NSPopUpButton *finderOpenTargetPopup;
@property (nonatomic, assign) NSRect finderOpenTargetPopupFrame;
@property (nonatomic, weak)   NSView *finderOpenTargetPopupParent;
@property (nonatomic, strong) NSPopUpButton *layoutLinePlaylistPopup;  // every playlist, its GUID as each item's object
@property (nonatomic, strong) NSButton *layoutLineCopyButton;
@property (nonatomic, strong) NSButton *browsingCheckbox;  // jl.browsing.mode (W14, Core/BrowsingPrefs.h)
@property (nonatomic, strong) NSArray<GroupPreset *> *presets;
@property (nonatomic, assign) NSInteger currentPresetIndex;
@property (nonatomic, assign) double artDragBaseColumnWidth;  // From before the slider drag, kNoArtDrag between drags
@end

@implementation SimPlaylistPreferencesController

- (void)dealloc {
    // performSelector:afterDelay: keeps a pending save or preview alive on the
    // run loop; firing it after the page closes would touch dead fields.
    [NSObject cancelPreviousPerformRequestsWithTarget:self];
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (void)loadView {
    // Build the preferences inside a flipped container, then wrap it in a scroll view
    // so users can scroll if their preferences window is shorter than the content.
    NSView *container = [[SimPlaylistFlippedView alloc] initWithFrame:NSMakeRect(0, 0, 820, 1075)];
    container.autoresizingMask = 0;  // Fixed size so side-by-side layout stays intact

    NSScrollView *scrollView = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, 0, 820, 600)];
    scrollView.hasVerticalScroller = YES;
    scrollView.hasHorizontalScroller = YES;
    scrollView.autohidesScrollers = YES;
    scrollView.borderType = NSNoBorder;
    scrollView.drawsBackground = NO;
    scrollView.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;  // fill host's allocated area
    scrollView.documentView = container;
    self.view = scrollView;

    CGFloat y = 20;  // Start from top
    CGFloat labelWidth = 130;
    CGFloat fieldWidth = 280;
    CGFloat leftMargin = 20;
    CGFloat boxMargin = 15;
    CGFloat rowHeight = 26;

    // Title (non-bold, matches foobar2000 style)
    NSTextField *title = JLCreatePreferencesTitle(@"SimPlaylist Settings");
    title.frame = NSMakeRect(leftMargin, y, 400, 20);
    [container addSubview:title];
    JLAddPreferencesInfoButton(container, title, self, @selector(showComponentInfo:));
    y += 35;

    // ==================== GROUPING SETTINGS ====================
    CGFloat groupingBoxY = y;
    CGFloat groupingContentY = 22;  // Inside box, relative to box

    NSBox *groupingBox = [[NSBox alloc] initWithFrame:NSMakeRect(leftMargin, groupingBoxY, 460, 185)];
    groupingBox.title = @"Grouping Settings";
    groupingBox.titlePosition = NSAtTop;
    [container addSubview:groupingBox];

    NSView *groupingContent = [[SimPlaylistFlippedView alloc] initWithFrame:NSMakeRect(0, 0, 440, 165)];
    groupingBox.contentView = groupingContent;

    // Preset selector
    NSTextField *presetLabel = [NSTextField labelWithString:@"Preset:"];
    presetLabel.frame = NSMakeRect(boxMargin, groupingContentY + 3, labelWidth, 20);
    [groupingContent addSubview:presetLabel];

    _presetPopup = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(boxMargin + labelWidth, groupingContentY, fieldWidth, 26) pullsDown:NO];
    _presetPopup.target = self;
    _presetPopup.action = @selector(presetChanged:);
    [groupingContent addSubview:_presetPopup];
    groupingContentY += rowHeight + 4;

    // Header Pattern
    NSTextField *headerLabel = [NSTextField labelWithString:@"Header Pattern:"];
    headerLabel.frame = NSMakeRect(boxMargin, groupingContentY + 2, labelWidth, 20);
    [groupingContent addSubview:headerLabel];

    _headerPatternField = [[NSTextField alloc] initWithFrame:NSMakeRect(boxMargin + labelWidth, groupingContentY, fieldWidth, 22)];
    _headerPatternField.placeholderString = @"[%album artist% - ][%album%]";
    _headerPatternField.delegate = self;
    [groupingContent addSubview:_headerPatternField];
    groupingContentY += rowHeight;

    // Subgroup Pattern
    NSTextField *subgroupLabel = [NSTextField labelWithString:@"Subgroup Pattern:"];
    subgroupLabel.frame = NSMakeRect(boxMargin, groupingContentY + 2, labelWidth, 20);
    [groupingContent addSubview:subgroupLabel];

    _subgroupPatternField = [[NSTextField alloc] initWithFrame:NSMakeRect(boxMargin + labelWidth, groupingContentY, fieldWidth, 22)];
    _subgroupPatternField.placeholderString = @"[Disc %discnumber%]";
    _subgroupPatternField.delegate = self;
    [groupingContent addSubview:_subgroupPatternField];
    groupingContentY += rowHeight;

    // Show First Subgroup Header
    _showFirstSubgroupCheckbox = [NSButton checkboxWithTitle:@"Show first subgroup header (e.g., Disc 1)"
                                                     target:self
                                                     action:@selector(showFirstSubgroupChanged:)];
    _showFirstSubgroupCheckbox.frame = NSMakeRect(boxMargin + labelWidth, groupingContentY, 280, 20);
    [groupingContent addSubview:_showFirstSubgroupCheckbox];
    groupingContentY += rowHeight;

    // Hide Single Subgroup
    _hideSingleSubgroupCheckbox = [NSButton checkboxWithTitle:@"Hide subgroups if only one in album"
                                                       target:self
                                                       action:@selector(hideSingleSubgroupChanged:)];
    _hideSingleSubgroupCheckbox.frame = NSMakeRect(boxMargin + labelWidth, groupingContentY, 280, 20);
    [groupingContent addSubview:_hideSingleSubgroupCheckbox];

    // ==================== PATTERN HELP (side box) ====================
    {
        CGFloat helpX = leftMargin + 460 + 20;  // right of grouping box
        CGFloat helpW = 320;
        NSBox *helpBox = [[NSBox alloc] initWithFrame:NSMakeRect(helpX, groupingBoxY, helpW, 215)];
        helpBox.title = @"Pattern Help";
        helpBox.titlePosition = NSAtTop;
        [container addSubview:helpBox];

        NSView *helpContent = [[SimPlaylistFlippedView alloc] initWithFrame:NSMakeRect(0, 0, helpW - 20, 195)];
        helpBox.contentView = helpContent;

        CGFloat hy = 8;
        CGFloat hMargin = 10;
        CGFloat hW = helpW - 20 - 2 * hMargin;

        // Header pattern section
        NSTextField *hLabel = [NSTextField labelWithString:@"Header Pattern:"];
        hLabel.frame = NSMakeRect(hMargin, hy, hW, 16);
        hLabel.font = [NSFont boldSystemFontOfSize:11];
        [helpContent addSubview:hLabel];
        hy += 18;

        _headerPatternWarning = [NSTextField wrappingLabelWithString:@""];
        _headerPatternWarning.frame = NSMakeRect(hMargin, hy, hW, 28);
        _headerPatternWarning.font = [NSFont systemFontOfSize:10];
        _headerPatternWarning.textColor = [NSColor systemOrangeColor];
        _headerPatternWarning.hidden = YES;
        [helpContent addSubview:_headerPatternWarning];
        hy += 32;

        NSTextField *hPreviewLabel = [NSTextField labelWithString:@"Preview:"];
        hPreviewLabel.frame = NSMakeRect(hMargin, hy, hW, 14);
        hPreviewLabel.font = [NSFont systemFontOfSize:10];
        hPreviewLabel.textColor = [NSColor secondaryLabelColor];
        [helpContent addSubview:hPreviewLabel];
        hy += 14;

        _headerPatternPreview = [NSTextField wrappingLabelWithString:@""];
        _headerPatternPreview.frame = NSMakeRect(hMargin, hy, hW, 28);
        _headerPatternPreview.font = [NSFont systemFontOfSize:11];
        _headerPatternPreview.textColor = [NSColor labelColor];
        [helpContent addSubview:_headerPatternPreview];
        hy += 32;

        // Subgroup pattern section
        NSTextField *sLabel = [NSTextField labelWithString:@"Subgroup Pattern:"];
        sLabel.frame = NSMakeRect(hMargin, hy, hW, 16);
        sLabel.font = [NSFont boldSystemFontOfSize:11];
        [helpContent addSubview:sLabel];
        hy += 18;

        _subgroupPatternWarning = [NSTextField wrappingLabelWithString:@""];
        _subgroupPatternWarning.frame = NSMakeRect(hMargin, hy, hW, 14);
        _subgroupPatternWarning.font = [NSFont systemFontOfSize:10];
        _subgroupPatternWarning.textColor = [NSColor systemOrangeColor];
        _subgroupPatternWarning.hidden = YES;
        [helpContent addSubview:_subgroupPatternWarning];
        hy += 16;

        NSTextField *sPreviewLabel = [NSTextField labelWithString:@"Preview:"];
        sPreviewLabel.frame = NSMakeRect(hMargin, hy, hW, 14);
        sPreviewLabel.font = [NSFont systemFontOfSize:10];
        sPreviewLabel.textColor = [NSColor secondaryLabelColor];
        [helpContent addSubview:sPreviewLabel];
        hy += 14;

        _subgroupPatternPreview = [NSTextField wrappingLabelWithString:@""];
        _subgroupPatternPreview.frame = NSMakeRect(hMargin, hy, hW, 14);
        _subgroupPatternPreview.font = [NSFont systemFontOfSize:11];
        _subgroupPatternPreview.textColor = [NSColor labelColor];
        [helpContent addSubview:_subgroupPatternPreview];
    }

    y = groupingBoxY + 195;

    // ==================== DISPLAY SETTINGS ====================
    CGFloat displayBoxY = y;
    CGFloat displayContentY = 22;

    NSBox *displayBox = [[NSBox alloc] initWithFrame:NSMakeRect(leftMargin, displayBoxY, 460, 455)];
    displayBox.title = @"Display Settings";
    displayBox.titlePosition = NSAtTop;
    [container addSubview:displayBox];

    NSView *displayContent = [[SimPlaylistFlippedView alloc] initWithFrame:NSMakeRect(0, 0, 440, 425)];
    displayBox.contentView = displayContent;

    // Header Display Style
    NSTextField *headerStyleLabel = [NSTextField labelWithString:@"Header Display:"];
    headerStyleLabel.frame = NSMakeRect(boxMargin, displayContentY + 3, labelWidth, 20);
    [displayContent addSubview:headerStyleLabel];

    _headerStylePopup = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(boxMargin + labelWidth, displayContentY, 200, 26) pullsDown:NO];
    [_headerStylePopup addItemWithTitle:@"Above tracks"];
    [_headerStylePopup addItemWithTitle:@"Album art aligned"];
    [_headerStylePopup addItemWithTitle:@"Inline (no header row)"];
    [_headerStylePopup addItemWithTitle:@"Under album art"];
    _headerStylePopup.target = self;
    _headerStylePopup.action = @selector(headerStyleChanged:);
    [displayContent addSubview:_headerStylePopup];
    displayContentY += rowHeight + 4;

    // Album Art Size
    NSTextField *artSizeLabel = [NSTextField labelWithString:@"Album Art Size:"];
    artSizeLabel.frame = NSMakeRect(boxMargin, displayContentY + 2, labelWidth, 20);
    [displayContent addSubview:artSizeLabel];

    _albumArtSizeSlider = [[NSSlider alloc] initWithFrame:NSMakeRect(boxMargin + labelWidth, displayContentY, 180, 20)];
    _albumArtSizeSlider.minValue = 40;
    _albumArtSizeSlider.maxValue = 300;
    _albumArtSizeSlider.target = self;
    _albumArtSizeSlider.action = @selector(albumArtSizeChanged:);
    _artDragBaseColumnWidth = kNoArtDrag;
    [displayContent addSubview:_albumArtSizeSlider];

    _albumArtSizeLabel = [NSTextField labelWithString:@"80 px"];
    _albumArtSizeLabel.frame = NSMakeRect(boxMargin + labelWidth + 190, displayContentY + 2, 60, 20);
    [displayContent addSubview:_albumArtSizeLabel];
    displayContentY += rowHeight + 4;

    // Album art cache: what the local store takes up, and the way to empty it
    NSTextField *artCacheLabel = [NSTextField labelWithString:@"Album Art Cache:"];
    artCacheLabel.frame = NSMakeRect(boxMargin, displayContentY + 3, labelWidth, 20);
    [displayContent addSubview:artCacheLabel];

    _artCacheSizeLabel = [NSTextField labelWithString:@""];
    _artCacheSizeLabel.frame = NSMakeRect(boxMargin + labelWidth, displayContentY + 3, 90, 20);
    [displayContent addSubview:_artCacheSizeLabel];

    NSButton *artCacheClearButton = [NSButton buttonWithTitle:@"Clear" target:self action:@selector(clearArtCache:)];
    artCacheClearButton.frame = NSMakeRect(boxMargin + labelWidth + 95, displayContentY, 70, 26);
    artCacheClearButton.toolTip = @"Covers kept on this disk, so they show without reaching the music volume. They come back as they're "
                                  @"shown. If you clear this while the volume is away, covers stay on placeholders until it's back.";
    [displayContent addSubview:artCacheClearButton];
    displayContentY += rowHeight + 4;

    // Now Playing Shading
    _nowPlayingShadingCheckbox = [NSButton checkboxWithTitle:@"Highlight now playing row"
                                                     target:self
                                                     action:@selector(nowPlayingShadingChanged:)];
    _nowPlayingShadingCheckbox.frame = NSMakeRect(boxMargin + labelWidth, displayContentY, 250, 20);
    [displayContent addSubview:_nowPlayingShadingCheckbox];
    displayContentY += rowHeight;

    // Dim Parentheses
    _dimParenthesesCheckbox = [NSButton checkboxWithTitle:@"Dim text in parentheses () and []"
                                                  target:self
                                                  action:@selector(dimParenthesesChanged:)];
    _dimParenthesesCheckbox.frame = NSMakeRect(boxMargin + labelWidth, displayContentY, 280, 20);
    [displayContent addSubview:_dimParenthesesCheckbox];
    displayContentY += rowHeight;

    // Show album duration in group header
    _showGroupDurationCheckbox = [NSButton checkboxWithTitle:@"Show album duration in group header"
                                                     target:self
                                                     action:@selector(showGroupDurationChanged:)];
    _showGroupDurationCheckbox.frame = NSMakeRect(boxMargin + labelWidth, displayContentY, 300, 20);
    [displayContent addSubview:_showGroupDurationCheckbox];
    displayContentY += rowHeight + 4;

    // Display Size
    NSTextField *displaySizeLabel = [NSTextField labelWithString:@"Row Size:"];
    displaySizeLabel.frame = NSMakeRect(boxMargin, displayContentY + 3, labelWidth, 20);
    [displayContent addSubview:displaySizeLabel];

    _displaySizePopup = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(boxMargin + labelWidth, displayContentY, 150, 26) pullsDown:NO];
    [_displaySizePopup addItemWithTitle:@"Compact"];
    [_displaySizePopup addItemWithTitle:@"Normal"];
    [_displaySizePopup addItemWithTitle:@"Large"];
    _displaySizePopup.target = self;
    _displaySizePopup.action = @selector(displaySizeChanged:);
    [displayContent addSubview:_displaySizePopup];
    displayContentY += rowHeight + 4;

    // Header Size
    NSTextField *headerSizeLabel = [NSTextField labelWithString:@"Header Size:"];
    headerSizeLabel.frame = NSMakeRect(boxMargin, displayContentY + 3, labelWidth, 20);
    [displayContent addSubview:headerSizeLabel];

    _headerSizePopup = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(boxMargin + labelWidth, displayContentY, 150, 26) pullsDown:NO];
    [_headerSizePopup addItemWithTitle:@"Compact"];
    [_headerSizePopup addItemWithTitle:@"Normal"];
    [_headerSizePopup addItemWithTitle:@"Large"];
    _headerSizePopup.target = self;
    _headerSizePopup.action = @selector(headerSizeChanged:);
    [displayContent addSubview:_headerSizePopup];
    displayContentY += rowHeight + 4;

    // Header Accent
    NSTextField *headerAccentLabel = [NSTextField labelWithString:@"Header Accent:"];
    headerAccentLabel.frame = NSMakeRect(boxMargin, displayContentY + 3, labelWidth, 20);
    [displayContent addSubview:headerAccentLabel];

    _headerAccentPopup = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(boxMargin + labelWidth, displayContentY, 150, 26) pullsDown:NO];
    [_headerAccentPopup addItemWithTitle:@"None"];
    [_headerAccentPopup addItemWithTitle:@"Tinted"];
    _headerAccentPopup.target = self;
    _headerAccentPopup.action = @selector(headerAccentChanged:);
    [displayContent addSubview:_headerAccentPopup];
    displayContentY += rowHeight + 4;

    // Group Header Spacing (Inline shows Album Spacing in the same place)
    _groupHeaderSpacingLabel = [NSTextField labelWithString:@"Group Header Spacing:"];
    _groupHeaderSpacingLabel.frame = NSMakeRect(boxMargin, displayContentY + 3, labelWidth, 20);
    [displayContent addSubview:_groupHeaderSpacingLabel];

    _groupHeaderSpacingPopup = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(boxMargin + labelWidth, displayContentY, 150, 26) pullsDown:NO];
    [_groupHeaderSpacingPopup addItemWithTitle:@"Compact"];
    [_groupHeaderSpacingPopup addItemWithTitle:@"Normal"];
    [_groupHeaderSpacingPopup addItemWithTitle:@"Larger"];
    _groupHeaderSpacingPopup.target = self;
    _groupHeaderSpacingPopup.action = @selector(groupHeaderSpacingChanged:);
    [displayContent addSubview:_groupHeaderSpacingPopup];

    _inlineAlbumSpacingLabel = [NSTextField labelWithString:@"Album Spacing:"];
    _inlineAlbumSpacingLabel.frame = _groupHeaderSpacingLabel.frame;
    [displayContent addSubview:_inlineAlbumSpacingLabel];

    _inlineAlbumSpacingPopup = [[NSPopUpButton alloc] initWithFrame:_groupHeaderSpacingPopup.frame pullsDown:NO];
    [_inlineAlbumSpacingPopup addItemWithTitle:@"Close"];
    [_inlineAlbumSpacingPopup addItemWithTitle:@"One row"];
    [_inlineAlbumSpacingPopup addItemWithTitle:@"Two rows"];
    _inlineAlbumSpacingPopup.toolTip = @"Empty rows between albums, after the tracks or the album art, whichever ends lower";
    _inlineAlbumSpacingPopup.target = self;
    _inlineAlbumSpacingPopup.action = @selector(inlineAlbumSpacingChanged:);
    [displayContent addSubview:_inlineAlbumSpacingPopup];
    displayContentY += rowHeight + 4;

    // Glass Background
    _glassBackgroundCheckbox = [NSButton checkboxWithTitle:@"Glass background"
                                                    target:self
                                                    action:@selector(glassBackgroundChanged:)];
    _glassBackgroundCheckbox.frame = NSMakeRect(boxMargin + labelWidth, displayContentY, 280, 20);
    [displayContent addSubview:_glassBackgroundCheckbox];
    displayContentY += rowHeight;

    // Debug Rendering
    _debugRenderingCheckbox = [NSButton checkboxWithTitle:@"Show debug rendering diagnostics"
                                                   target:self
                                                   action:@selector(debugRenderingChanged:)];
    _debugRenderingCheckbox.frame = NSMakeRect(boxMargin + labelWidth, displayContentY, 280, 20);
    [displayContent addSubview:_debugRenderingCheckbox];
    displayContentY += rowHeight + 8;

    // Drag to Finder: move by default
    _dragToFinderMoveCheckbox = [NSButton checkboxWithTitle:@"Drag to Finder moves files (hold OPT to copy)"
                                                     target:self
                                                     action:@selector(dragToFinderMoveChanged:)];
    _dragToFinderMoveCheckbox.frame = NSMakeRect(boxMargin + labelWidth, displayContentY, 300, 20);
    [displayContent addSubview:_dragToFinderMoveCheckbox];
    displayContentY += 18;

    NSTextField *dragWarning = [NSTextField labelWithString:@"Warning: moves files from their original location when dragging out of foobar2000"];
    dragWarning.frame = NSMakeRect(boxMargin + labelWidth, displayContentY, 300, 28);
    dragWarning.font = [NSFont systemFontOfSize:10];
    dragWarning.textColor = [NSColor secondaryLabelColor];
    dragWarning.lineBreakMode = NSLineBreakByWordWrapping;
    [displayContent addSubview:dragWarning];

    y = displayBoxY + 485;

    // ==================== BEHAVIOR SETTINGS ====================
    CGFloat behaviorBoxY = y;
    CGFloat behaviorContentY = 22;

    NSBox *behaviorBox = [[NSBox alloc] initWithFrame:NSMakeRect(leftMargin, behaviorBoxY, 460, 312)];
    behaviorBox.title = @"Behavior";
    behaviorBox.titlePosition = NSAtTop;
    [container addSubview:behaviorBox];

    NSView *behaviorContent = [[SimPlaylistFlippedView alloc] initWithFrame:NSMakeRect(0, 0, 440, 282)];
    behaviorBox.contentView = behaviorContent;

    // Double-click preserves queue
    _preserveQueueCheckbox = [NSButton checkboxWithTitle:@"Double-click preserves playback queue"
                                                  target:self
                                                  action:@selector(preserveQueueChanged:)];
    _preserveQueueCheckbox.frame = NSMakeRect(boxMargin + labelWidth, behaviorContentY, 300, 20);
    [behaviorContent addSubview:_preserveQueueCheckbox];
    behaviorContentY += rowHeight + 4;

    // Keep playback in its playlist while browsing the library
    _keepPlayingPlaylistCheckbox = [NSButton checkboxWithTitle:@"Keep playback in its playlist"
                                                        target:self
                                                        action:@selector(keepPlayingPlaylistChanged:)];
    [_keepPlayingPlaylistCheckbox sizeToFit];
    NSRect keepPlayingFrame = _keepPlayingPlaylistCheckbox.frame;
    keepPlayingFrame.origin = NSMakePoint(boxMargin + labelWidth, behaviorContentY);
    _keepPlayingPlaylistCheckbox.frame = keepPlayingFrame;
    [behaviorContent addSubview:_keepPlayingPlaylistCheckbox];

    NSButton *keepPlayingHelpButton = [[NSButton alloc] initWithFrame:
        NSMakeRect(NSMaxX(keepPlayingFrame) + 6, behaviorContentY - 1, 21, 21)];
    keepPlayingHelpButton.bezelStyle = NSBezelStyleHelpButton;
    keepPlayingHelpButton.title = @"";
    keepPlayingHelpButton.target = self;
    keepPlayingHelpButton.action = @selector(keepPlayingHelpClicked:);
    [behaviorContent addSubview:keepPlayingHelpButton];
    behaviorContentY += 18;

    NSTextField *keepPlayingNote = [NSTextField labelWithString:@"Prevents library browsing (ReFacets) from changing which playlist continues playing when the current track ends"];
    keepPlayingNote.frame = NSMakeRect(boxMargin + labelWidth, behaviorContentY, 300, 28);
    keepPlayingNote.font = [NSFont systemFontOfSize:10];
    keepPlayingNote.textColor = [NSColor secondaryLabelColor];
    keepPlayingNote.lineBreakMode = NSLineBreakByWordWrapping;
    [behaviorContent addSubview:keepPlayingNote];
    behaviorContentY += 32;

    // Sort the library viewer's selection playlist
    _sortLibrarySelectionCheckbox = [NSButton checkboxWithTitle:@"Sort library selection by:"
                                                         target:self
                                                         action:@selector(sortLibrarySelectionChanged:)];
    _sortLibrarySelectionCheckbox.frame = NSMakeRect(boxMargin + labelWidth, behaviorContentY, 280, 20);
    [behaviorContent addSubview:_sortLibrarySelectionCheckbox];
    behaviorContentY += 24;

    _librarySortPatternField = [[NSTextField alloc] initWithFrame:NSMakeRect(boxMargin + labelWidth, behaviorContentY, fieldWidth, 22)];
    _librarySortPatternField.placeholderString = @(simplaylist_config::kDefaultLibrarySelectionSortPattern);
    _librarySortPatternField.delegate = self;
    [behaviorContent addSubview:_librarySortPatternField];
    behaviorContentY += 26;

    _librarySortNote = [NSTextField labelWithString:@""];
    _librarySortNote.frame = NSMakeRect(boxMargin + labelWidth, behaviorContentY, 300, 28);
    _librarySortNote.font = [NSFont systemFontOfSize:10];
    _librarySortNote.lineBreakMode = NSLineBreakByWordWrapping;
    [behaviorContent addSubview:_librarySortNote];
    behaviorContentY += 32;

    // Queue column display style
    NSTextField *queueStyleLabel = [NSTextField labelWithString:@"Queue Column:"];
    queueStyleLabel.frame = NSMakeRect(boxMargin, behaviorContentY + 3, labelWidth, 20);
    [behaviorContent addSubview:queueStyleLabel];

    _queueDisplayStylePopup = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(boxMargin + labelWidth, behaviorContentY, 150, 26) pullsDown:NO];
    [_queueDisplayStylePopup addItemWithTitle:@"Brackets [1]"];
    [_queueDisplayStylePopup addItemWithTitle:@"Accent color"];
    _queueDisplayStylePopup.target = self;
    _queueDisplayStylePopup.action = @selector(queueDisplayStyleChanged:);
    [behaviorContent addSubview:_queueDisplayStylePopup];
    behaviorContentY += rowHeight + 4;

    // Finder-open behavior
    NSTextField *finderBehaviorLabel = [NSTextField labelWithString:@"Open from Finder:"];
    finderBehaviorLabel.frame = NSMakeRect(boxMargin, behaviorContentY + 3, labelWidth, 20);
    [behaviorContent addSubview:finderBehaviorLabel];

    _finderOpenBehaviorPopup = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(boxMargin + labelWidth, behaviorContentY, 220, 26) pullsDown:NO];
    [_finderOpenBehaviorPopup addItemWithTitle:@"Replace active playlist (default)"];
    [_finderOpenBehaviorPopup addItemWithTitle:@"Append to active playlist"];
    [_finderOpenBehaviorPopup addItemWithTitle:@"Send to named playlist"];
    _finderOpenBehaviorPopup.target = self;
    _finderOpenBehaviorPopup.action = @selector(finderOpenBehaviorChanged:);
    [behaviorContent addSubview:_finderOpenBehaviorPopup];
    behaviorContentY += rowHeight + 4;

    // Target playlist picker is currently disabled — see BACKLOG.md.
    // "Send to named playlist" mode still works with the default playlist name
    // (saved in kFinderOpenTargetPlaylist, default "Inbox"). Re-enable this
    // section once the unresponsive-popup issue is resolved.
    //
    // NSTextField *finderTargetLabel = [NSTextField labelWithString:@"Target playlist:"];
    // finderTargetLabel.frame = NSMakeRect(boxMargin, behaviorContentY + 3, labelWidth, 20);
    // [behaviorContent addSubview:finderTargetLabel];
    // _finderOpenTargetPopupFrame = NSMakeRect(boxMargin + labelWidth, behaviorContentY, 220, 26);
    // _finderOpenTargetPopupParent = behaviorContent;

    y = behaviorBoxY + 332;

    // Help text — placed under the Pattern Help box on the right side
    CGFloat helpTextX = leftMargin + 460 + 20;
    CGFloat helpTextY = groupingBoxY + 215 + 8;  // below Pattern Help box
    NSTextField *helpText = [[NSTextField alloc] initWithFrame:NSMakeRect(helpTextX, helpTextY, 320, 180)];
    helpText.stringValue =
        @"Title format patterns (note spaces in field names):\n"
        @"  %artist%, %album artist%, %album%, %title%,\n"
        @"  %tracknumber%, %date%, %length%, %discnumber%\n"
        @"\n"
        @"[ ... ] = conditional, hides if all fields inside are empty\n"
        @"  e.g. [%album artist% - ][%album%] gives:\n"
        @"     \"Beatles - Abbey Road\" with album artist\n"
        @"     \"Abbey Road\" without album artist\n"
        @"\n"
        @"$if2(%a%,%b%) = use %a%, fall back to %b% if empty\n"
        @"  e.g. $if2(%album artist%,%artist%)";
    helpText.editable = NO;
    helpText.bordered = NO;
    helpText.backgroundColor = [NSColor clearColor];
    helpText.font = [NSFont systemFontOfSize:11];
    helpText.textColor = [NSColor secondaryLabelColor];
    [container addSubview:helpText];

    // ==================== DISPLAY STYLE (side box, under the help text) ====================
    // The Display Style menu's options (p6-design Y15), one pop-up per key, from Core/DisplayStyleOptions.h. An option's
    // pop-up is enabled while its style is selected. Each stores its key and posts SettingsChanged, as Header Display does.
    // Read from the keys when the page opens (-loadSettings) and after the welcome sheet shown from here (Z7); not refreshed
    // otherwise while it's open, so a choice from a panel's Display Style menu shows here only after the page is opened again.
    {
        CGFloat styleX = leftMargin + 460 + 20;
        CGFloat styleW = 320;
        CGFloat styleBoxY = helpTextY + 180 + 12;  // below the help text
        NSBox *styleBox = [[NSBox alloc] initWithFrame:NSMakeRect(styleX, styleBoxY, styleW, 150)];
        styleBox.title = @"Display Style";
        styleBox.titlePosition = NSAtTop;
        [container addSubview:styleBox];

        NSView *styleContent = [[SimPlaylistFlippedView alloc] initWithFrame:NSMakeRect(0, 0, styleW - 20, 130)];
        styleBox.contentView = styleContent;

        CGFloat sy = 8;
        CGFloat sMargin = 10;
        CGFloat sLabelW = 50;
        CGFloat sW = styleW - 20 - 2 * sMargin;
        CGFloat sPopupW = sW - sLabelW;

        NSTextField *styleLabel = [NSTextField labelWithString:@"Style:"];
        styleLabel.frame = NSMakeRect(sMargin, sy + 3, sLabelW, 20);
        [styleContent addSubview:styleLabel];
        _displayStylePopup = [self displayStylePopupFor:simplaylist::DisplayStylePrefsControl::Style
                                                  frame:NSMakeRect(sMargin + sLabelW, sy, sPopupW, 26)
                                                 action:@selector(displayStyleChanged:)];
        [styleContent addSubview:_displayStylePopup];
        sy += rowHeight + 4;

        _rowsGroupHeadersLabel = [NSTextField labelWithString:@"Rows:"];
        _rowsGroupHeadersLabel.frame = NSMakeRect(sMargin, sy + 3, sLabelW, 20);
        [styleContent addSubview:_rowsGroupHeadersLabel];
        _rowsGroupHeadersPopup = [self displayStylePopupFor:simplaylist::DisplayStylePrefsControl::RowsGroupHeaders
                                                      frame:NSMakeRect(sMargin + sLabelW, sy, sPopupW, 26)
                                                     action:@selector(rowsGroupHeadersChanged:)];
        [styleContent addSubview:_rowsGroupHeadersPopup];
        sy += rowHeight + 4;

        _gridTileSizeLabel = [NSTextField labelWithString:@"Grid:"];
        _gridTileSizeLabel.frame = NSMakeRect(sMargin, sy + 3, sLabelW, 20);
        [styleContent addSubview:_gridTileSizeLabel];
        _gridTileSizePopup = [self displayStylePopupFor:simplaylist::DisplayStylePrefsControl::GridTileSize
                                                  frame:NSMakeRect(sMargin + sLabelW, sy, sPopupW, 26)
                                                 action:@selector(gridTileSizeChanged:)];
        [styleContent addSubview:_gridTileSizePopup];
        sy += rowHeight + 8;

        NSTextField *styleNote = [NSTextField wrappingLabelWithString:
            @"For List, see Header Display in Display Settings."];
        styleNote.frame = NSMakeRect(sMargin, sy, sW, 16);
        styleNote.font = [NSFont systemFontOfSize:10];
        styleNote.textColor = [NSColor secondaryLabelColor];
        [styleContent addSubview:styleNote];

        // ==================== LAYOUT LINES (side box, under Display Style) ====================
        // W7 (p7-design 3.12): a layout line that makes a panel show one playlist whichever is active,
        // "simplaylist jl_bind=guid:{...}", copied to the clipboard for the layout editor. GUIDs aren't shown anywhere
        // else, so without this a guid bind couldn't be typed. Reads the playlists when the page opens (-loadSettings),
        // writes no setting.
        CGFloat linesBoxY = styleBoxY + 150 + 12;  // below the Display Style box
        NSBox *linesBox = [[NSBox alloc] initWithFrame:NSMakeRect(styleX, linesBoxY, styleW, 112)];
        linesBox.title = @"Layout Lines";
        linesBox.titlePosition = NSAtTop;
        [container addSubview:linesBox];

        NSView *linesContent = [[SimPlaylistFlippedView alloc] initWithFrame:NSMakeRect(0, 0, styleW - 20, 92)];
        linesBox.contentView = linesContent;

        CGFloat ly = 8;
        NSTextField *linesNote = [NSTextField wrappingLabelWithString:
            @"A panel with this line in a layout shows the playlist, whichever one is active."];
        linesNote.frame = NSMakeRect(sMargin, ly, sW, 28);
        linesNote.font = [NSFont systemFontOfSize:10];
        linesNote.textColor = [NSColor secondaryLabelColor];
        [linesContent addSubview:linesNote];
        ly += 34;

        CGFloat copyW = 84;
        _layoutLinePlaylistPopup = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(sMargin, ly, sW - copyW - 8, 26)
                                                              pullsDown:NO];
        [linesContent addSubview:_layoutLinePlaylistPopup];
        _layoutLineCopyButton = [NSButton buttonWithTitle:@"Copy Line" target:self action:@selector(copyLayoutLine:)];
        _layoutLineCopyButton.frame = NSMakeRect(sMargin + sW - copyW, ly, copyW, 26);
        [linesContent addSubview:_layoutLineCopyButton];

        // ==================== BROWSING (side box, under Layout Lines) ====================
        // W14 (p7-design 3.12, D210): the suite switch jl.browsing.mode, off unless the user turns it on here, and the
        // layout lines of the two role panels. Reads the key when the page opens (-loadSettings) and when the play router
        // applies a change (-browsingModeApplied:); writes it only on a click of the checkbox, so opening the page writes
        // nothing. Then Z7's button (p8-design 4.6), which shows the welcome sheet again. Texts from Core/BrowsingPrefs.h.
        CGFloat browsingBoxY = linesBoxY + 112 + 12;  // below the Layout Lines box
        NSBox *browsingBox = [[NSBox alloc] initWithFrame:NSMakeRect(styleX, browsingBoxY, styleW, 238)];
        browsingBox.title = @(simplaylist::kBrowsingBoxTitle);
        browsingBox.titlePosition = NSAtTop;
        [container addSubview:browsingBox];

        NSView *browsingContent = [[SimPlaylistFlippedView alloc] initWithFrame:NSMakeRect(0, 0, styleW - 20, 218)];
        browsingBox.contentView = browsingContent;

        CGFloat by = 8;
        _browsingCheckbox = [NSButton checkboxWithTitle:@(simplaylist::kBrowsingCheckboxTitle)
                                                 target:self
                                                 action:@selector(browsingCheckboxChanged:)];
        _browsingCheckbox.cell.wraps = YES;
        _browsingCheckbox.cell.lineBreakMode = NSLineBreakByWordWrapping;
        _browsingCheckbox.frame = NSMakeRect(sMargin, by, sW, 32);
        [browsingContent addSubview:_browsingCheckbox];
        by += 36;

        NSTextField *browsingNote = [NSTextField wrappingLabelWithString:@(simplaylist::kBrowsingNote)];
        browsingNote.frame = NSMakeRect(sMargin, by, sW, 70);
        browsingNote.font = [NSFont systemFontOfSize:10];
        browsingNote.textColor = [NSColor secondaryLabelColor];
        [browsingContent addSubview:browsingNote];
        by += 76;

        NSButton *copyBrowser = [NSButton buttonWithTitle:@(simplaylist::kCopyBrowserLineTitle)
                                                   target:self
                                                   action:@selector(copyBrowserPanelLine:)];
        copyBrowser.frame = NSMakeRect(sMargin, by, sW, 26);
        [browsingContent addSubview:copyBrowser];
        by += 30;

        NSButton *copyNowPlaying = [NSButton buttonWithTitle:@(simplaylist::kCopyNowPlayingLineTitle)
                                                      target:self
                                                      action:@selector(copyNowPlayingPanelLine:)];
        copyNowPlaying.frame = NSMakeRect(sMargin, by, sW, 26);
        [browsingContent addSubview:copyNowPlaying];
        by += 30;

        NSButton *welcomeSheet = [NSButton buttonWithTitle:@(simplaylist::kWelcomeSheetButtonTitle)
                                                    target:self
                                                    action:@selector(showWelcomeSheet:)];
        welcomeSheet.frame = NSMakeRect(sMargin, by, sW, 26);
        [browsingContent addSubview:welcomeSheet];
    }

    // The play router's event (p7-design K4): the switch as it is now, whoever changed it.
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(browsingModeApplied:)
                                                 name:SimPlaylistBrowsingChangedNotification
                                               object:nil];

    // Load current settings
    [self loadSettings];
}

// Popup indices come from persisted config; an out-of-range value (corrupt or
// hand-edited store) would raise NSRangeException on every prefs-page open.
static void selectClampedItem(NSPopUpButton *popup, int64_t index) {
    if (popup.numberOfItems == 0) return;
    if (index < 0) index = 0;
    if (index >= popup.numberOfItems) index = popup.numberOfItems - 1;
    [popup selectItemAtIndex:(NSInteger)index];
}

- (void)loadSettings {
    // Load presets
    _presets = [GroupPreset defaultPresets];
    // Same source as the playlist panel reads, so the popup always shows the
    // preset that is actually in effect.
    _currentPresetIndex = [GroupPreset defaultActivePresetIndex];
    // Clamp: an out-of-range persisted index left the popup on item 0 with
    // blank fields while every later saveAndNotify no-opped, so typed patterns
    // were silently lost.
    if (_currentPresetIndex < 0 || _currentPresetIndex >= (NSInteger)_presets.count) {
        _currentPresetIndex = 0;
    }

    [_presetPopup removeAllItems];
    for (GroupPreset *preset in _presets) {
        [_presetPopup addItemWithTitle:preset.name];
    }

    if (_currentPresetIndex >= 0 && _currentPresetIndex < (NSInteger)_presets.count) {
        [_presetPopup selectItemAtIndex:_currentPresetIndex];
        [self updateFieldsForPreset:_presets[_currentPresetIndex]];
    }

    [self refreshArtCacheSize];

    // Load album art size
    int64_t artSize = simplaylist_config::getConfigInt(
        simplaylist_config::kAlbumArtSize,
        simplaylist_config::kDefaultAlbumArtSize);
    _albumArtSizeSlider.integerValue = artSize;
    _albumArtSizeLabel.stringValue = [NSString stringWithFormat:@"%lld px", artSize];

    // Load header display style
    int64_t headerStyle = simplaylist_config::getConfigInt(
        simplaylist_config::kHeaderDisplayStyle,
        simplaylist_config::kDefaultHeaderDisplayStyle);
    selectClampedItem(_headerStylePopup, headerStyle);

    // Load inline album spacing (0=close, 1=one row, 2=two rows)
    int64_t inlineAlbumSpacing = simplaylist_config::getConfigInt(
        simplaylist_config::kInlineAlbumSpacing,
        simplaylist_config::kDefaultInlineAlbumSpacing);
    selectClampedItem(_inlineAlbumSpacingPopup, inlineAlbumSpacing);
    [self updateSpacingControlsForHeaderStyle:headerStyle];

    // Load now playing shading
    bool nowPlayingShading = simplaylist_config::getConfigBool(
        simplaylist_config::kNowPlayingShading,
        simplaylist_config::kDefaultNowPlayingShading);
    _nowPlayingShadingCheckbox.state = nowPlayingShading ? NSControlStateValueOn : NSControlStateValueOff;

    // Load show first subgroup header
    bool showFirstSubgroup = simplaylist_config::getConfigBool(
        simplaylist_config::kShowFirstSubgroupHeader,
        simplaylist_config::kDefaultShowFirstSubgroupHeader);
    _showFirstSubgroupCheckbox.state = showFirstSubgroup ? NSControlStateValueOn : NSControlStateValueOff;

    // Load hide single subgroup
    bool hideSingleSubgroup = simplaylist_config::getConfigBool(
        simplaylist_config::kHideSingleSubgroup,
        simplaylist_config::kDefaultHideSingleSubgroup);
    _hideSingleSubgroupCheckbox.state = hideSingleSubgroup ? NSControlStateValueOn : NSControlStateValueOff;

    // Load dim parentheses
    bool dimParentheses = simplaylist_config::getConfigBool(
        simplaylist_config::kDimParentheses,
        simplaylist_config::kDefaultDimParentheses);
    _dimParenthesesCheckbox.state = dimParentheses ? NSControlStateValueOn : NSControlStateValueOff;

    // Load show group duration
    bool showGroupDuration = simplaylist_config::getConfigBool(
        simplaylist_config::kShowGroupDuration,
        simplaylist_config::kDefaultShowGroupDuration);
    _showGroupDurationCheckbox.state = showGroupDuration ? NSControlStateValueOn : NSControlStateValueOff;

    // Load display size (0=compact, 1=normal, 2=large)
    int64_t displaySize = simplaylist_config::getConfigInt(
        simplaylist_config::kDisplaySize,
        simplaylist_config::kDefaultDisplaySize);
    selectClampedItem(_displaySizePopup, displaySize);

    // Load header size (0=compact, 1=normal, 2=large)
    int64_t headerSize = simplaylist_config::getConfigInt(
        simplaylist_config::kColumnHeaderSize,
        simplaylist_config::kDefaultColumnHeaderSize);
    selectClampedItem(_headerSizePopup, headerSize);

    // Load header accent (0=none, 1=tinted)
    int64_t headerAccent = simplaylist_config::getConfigInt(
        simplaylist_config::kHeaderAccentColor,
        simplaylist_config::kDefaultHeaderAccentColor);
    selectClampedItem(_headerAccentPopup, headerAccent);

    // Load group header spacing (0=normal, 1=larger)
    int64_t groupHeaderSpacing = simplaylist_config::getConfigInt(
        simplaylist_config::kGroupHeaderSpacing,
        simplaylist_config::kDefaultGroupHeaderSpacing);
    selectClampedItem(_groupHeaderSpacingPopup, groupHeaderSpacing);

    // Load glass background
    bool glassBackground = simplaylist_config::getConfigBool(
        simplaylist_config::kGlassBackground,
        simplaylist_config::kDefaultGlassBackground);
    _glassBackgroundCheckbox.state = glassBackground ? NSControlStateValueOn : NSControlStateValueOff;

    // Load debug rendering
    bool debugRendering = simplaylist_config::getConfigBool(
        simplaylist_config::kDebugRendering,
        simplaylist_config::kDefaultDebugRendering);
    _debugRenderingCheckbox.state = debugRendering ? NSControlStateValueOn : NSControlStateValueOff;

    // Load drag to Finder move
    bool dragToFinderMove = simplaylist_config::getConfigBool(
        simplaylist_config::kDragToFinderMove,
        simplaylist_config::kDefaultDragToFinderMove);
    _dragToFinderMoveCheckbox.state = dragToFinderMove ? NSControlStateValueOn : NSControlStateValueOff;

    // Load behavior settings
    bool preserveQueue = simplaylist_config::getConfigBool(
        simplaylist_config::kDoubleClickPreservesQueue,
        simplaylist_config::kDefaultDoubleClickPreservesQueue);
    _preserveQueueCheckbox.state = preserveQueue ? NSControlStateValueOn : NSControlStateValueOff;

    bool keepPlayingPlaylist = simplaylist_config::getConfigBool(
        simplaylist_config::kKeepPlayingPlaylist,
        simplaylist_config::kDefaultKeepPlayingPlaylist);
    _keepPlayingPlaylistCheckbox.state = keepPlayingPlaylist ? NSControlStateValueOn : NSControlStateValueOff;

    bool sortLibrarySelection = simplaylist_config::getConfigBool(
        simplaylist_config::kSortLibrarySelection,
        simplaylist_config::kDefaultSortLibrarySelection);
    _sortLibrarySelectionCheckbox.state = sortLibrarySelection ? NSControlStateValueOn : NSControlStateValueOff;
    std::string librarySortPattern = simplaylist_config::getConfigString(
        simplaylist_config::kLibrarySelectionSortPattern,
        simplaylist_config::kDefaultLibrarySelectionSortPattern);
    _librarySortPatternField.stringValue = @(librarySortPattern.c_str()) ?: @"";
    _librarySortPatternField.enabled = sortLibrarySelection;
    [self refreshLibrarySortNote];

    int64_t queueStyle = simplaylist_config::getConfigInt(
        simplaylist_config::kQueueDisplayStyle,
        simplaylist_config::kDefaultQueueDisplayStyle);
    selectClampedItem(_queueDisplayStylePopup, queueStyle);

    // Load Finder-open behavior
    int64_t finderBehavior = simplaylist_config::getConfigInt(
        simplaylist_config::kFinderOpenBehavior,
        simplaylist_config::kDefaultFinderOpenBehavior);
    selectClampedItem(_finderOpenBehaviorPopup, finderBehavior);

    [self loadDisplayStyleControls];

    // Target playlist picker is currently disabled — see BACKLOG.md.
    // The config value is still respected by the override; just no UI to edit it.
    // std::string finderTarget = simplaylist_config::getConfigString(
    //     simplaylist_config::kFinderOpenTargetPlaylist,
    //     simplaylist_config::kDefaultFinderOpenTargetPlaylist);
    // [self rebuildPlaylistTargetPopupSelecting:[NSString stringWithUTF8String:finderTarget.c_str()]];

    // Validate the loaded pattern fields once so warnings show for any saved typos.
    [self refreshPatternWarnings];

    [self reloadLayoutLinePlaylists];
    [self refreshBrowsingCheckbox];
}

// The display style and its options as the panels read them (the loader accepts the style, clamps the options). Reads;
// writes nothing.
- (void)loadDisplayStyleControls {
    const simplaylist::SimPlaylistSettings styleSettings = simplaylist::loadSettings();
    selectClampedItem(_displayStylePopup,
                      simplaylist::prefsSelectedItem(simplaylist::DisplayStylePrefsControl::Style, styleSettings));
    selectClampedItem(_rowsGroupHeadersPopup,
                      simplaylist::prefsSelectedItem(simplaylist::DisplayStylePrefsControl::RowsGroupHeaders, styleSettings));
    selectClampedItem(_gridTileSizePopup,
                      simplaylist::prefsSelectedItem(simplaylist::DisplayStylePrefsControl::GridTileSize, styleSettings));
    [self updateDisplayStyleOptionsForStyle:styleSettings.displayStyle];
}

// Z7 (p8-design 4.6): the welcome sheet on this page's window, preselected from the values as they are now. At its end the
// controls of the keys it writes (the mode, the style, the row and tile sizes) are read again as -loadSettings reads them:
// the page isn't refreshed otherwise while open (D198). Only those: a whole -loadSettings would put the stored group
// presets back into the pattern fields, over an edit whose debounced save is still due.
- (void)showWelcomeSheet:(id)sender {
    __weak SimPlaylistPreferencesController *weakSelf = self;
    simplaylist::showWelcomeFromPreferences(self.view.window, ^{
        [weakSelf reloadWelcomeSheetControls];
    });
}

- (void)reloadWelcomeSheetControls {
    selectClampedItem(_displaySizePopup, simplaylist_config::getConfigInt(simplaylist_config::kDisplaySize,
                                                                          simplaylist_config::kDefaultDisplaySize));
    [self loadDisplayStyleControls];
    [self refreshBrowsingCheckbox];
}

// The checkbox as the key reads (Core/BrowsingPrefs.h: checked at 1 only). Reads; writes nothing.
- (void)refreshBrowsingCheckbox {
    const int64_t mode = simplaylist_config::getSharedConfigInt(jl_router::kModeKey, 0);
    _browsingCheckbox.state = simplaylist::browsingBoxChecked(mode) ? NSControlStateValueOn : NSControlStateValueOff;
}

- (void)browsingModeApplied:(NSNotification *)notification {
    [self refreshBrowsingCheckbox];
}

// A click: 1 or 0 into jl.browsing.mode, then the router applies it, one hop later (K4). configStore's notify for a write
// in process isn't documented, so the router is told directly; it's idempotent. Through storeBrowsingMode, the path the
// welcome sheet's Done takes too (p8-design 3.2, L2).
- (void)browsingCheckboxChanged:(id)sender {
    const bool checked = _browsingCheckbox.state == NSControlStateValueOn;
    simplaylist::storeBrowsingMode(simplaylist::browsingModeOfBox(checked));
}

- (void)copyRoleLine:(simplaylist::PanelRole)role {
    NSPasteboard *pasteboard = [NSPasteboard generalPasteboard];
    [pasteboard clearContents];
    [pasteboard setString:@(simplaylist::roleLayoutLine(role).c_str()) forType:NSPasteboardTypeString];
}

- (void)copyBrowserPanelLine:(id)sender {
    [self copyRoleLine:simplaylist::PanelRole::Browser];
}

- (void)copyNowPlayingPanelLine:(id)sender {
    [self copyRoleLine:simplaylist::PanelRole::NowPlaying];
}

// Every playlist in tab order, by name, with its GUID as the item's object, the active one selected. Items go through the
// menu, as two playlists can share a name and -addItemWithTitle: keeps only one of a title. A playlist with no name shows
// as "(no name)". Copy Line is off with no playlist.
- (void)reloadLayoutLinePlaylists {
    NSMenu *menu = _layoutLinePlaylistPopup.menu;
    [menu removeAllItems];
    auto pm = playlist_manager::get();
    simplaylist::SdkPlaylistHost host;
    const t_size count = pm->get_playlist_count();
    const t_size active = pm->get_active_playlist();
    NSMenuItem *selected = nil;
    pfc::string8 name;
    for (t_size i = 0; i < count; i++) {
        const std::optional<simplaylist::PlaylistRef> ref = host.refAt(i);
        if (!ref) continue;
        NSString *title = pm->playlist_get_name(i, name) ? [NSString stringWithUTF8String:name.c_str()] : nil;
        NSMenuItem *item = [menu addItemWithTitle:(title.length > 0 ? title : @"(no name)") action:nil keyEquivalent:@""];
        item.representedObject = @(ref->toString().c_str());
        if (i == active) selected = item;
    }
    if (selected) [_layoutLinePlaylistPopup selectItem:selected];
    _layoutLineCopyButton.enabled = menu.numberOfItems > 0;
}

// The selected playlist's layout line (Core/PanelHostParams.h, bindLayoutLine) on the general pasteboard, as plain text.
- (void)copyLayoutLine:(id)sender {
    id guid = _layoutLinePlaylistPopup.selectedItem.representedObject;
    if (![guid isKindOfClass:[NSString class]]) return;
    const std::optional<simplaylist::PlaylistRef> ref = simplaylist::PlaylistRef::parse([(NSString *)guid UTF8String]);
    if (!ref) return;
    NSPasteboard *pasteboard = [NSPasteboard generalPasteboard];
    [pasteboard clearContents];
    [pasteboard setString:@(simplaylist::bindLayoutLine(*ref).c_str()) forType:NSPasteboardTypeString];
}

// Build the Target playlist popup fresh from scratch. Avoids removeAllItems
// pitfalls by always constructing a new NSPopUpButton with items inline.
- (void)rebuildPlaylistTargetPopupSelecting:(NSString *)selectedName {
    if (_finderOpenTargetPopup) {
        [_finderOpenTargetPopup removeFromSuperview];
        _finderOpenTargetPopup = nil;
    }
    NSPopUpButton *popup = [[NSPopUpButton alloc] initWithFrame:_finderOpenTargetPopupFrame pullsDown:NO];
    popup.target = self;
    popup.action = @selector(finderOpenTargetChanged:);

    auto pm = playlist_manager::get();
    t_size count = pm->get_playlist_count();
    pfc::string8 name;
    BOOL foundSelected = NO;
    for (t_size i = 0; i < count; i++) {
        if (pm->playlist_get_name(i, name)) {
            NSString *s = [NSString stringWithUTF8String:name.c_str()];
            if (s.length == 0) continue;
            [popup addItemWithTitle:s];
            if ([s isEqualToString:selectedName]) foundSelected = YES;
        }
    }
    // If saved name isn't an existing playlist, prepend so it's still selectable
    // (it'll be created on demand when the override fires).
    if (!foundSelected && selectedName.length > 0) {
        [popup insertItemWithTitle:selectedName atIndex:0];
    }
    [popup selectItemWithTitle:selectedName];

    [_finderOpenTargetPopupParent addSubview:popup];
    _finderOpenTargetPopup = popup;
}

- (void)updateFieldsForPreset:(GroupPreset *)preset {
    _headerPatternField.stringValue = preset.headerPattern ?: @"";
    _subgroupPatternField.stringValue = preset.subgroupPattern ?: @"";
    [self refreshPatternWarnings];
}

// Scan a title-format pattern for common typos that produce empty output.
// Returns a warning string for display, or nil if no issues found.
// We deliberately only flag KNOWN typos (not "unknown" fields), since custom
// tags are valid in foobar2000 and we don't want false positives.
+ (NSString *)warningForPattern:(NSString *)pattern {
    if (pattern.length == 0) return nil;
    NSString *lower = pattern.lowercaseString;

    // typo → correction (in lowercase; we match case-insensitive)
    static NSDictionary<NSString *, NSString *> *typos = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        typos = @{
            @"%albumartist%":   @"%album artist%",
            @"%album_artist%":  @"%album artist%",
            @"%albumartists%":  @"%album artist%",
            @"%trackno%":       @"%tracknumber%",
            @"%track_number%":  @"%tracknumber%",
            @"%trackno.%":      @"%tracknumber%",
            @"%discno%":        @"%discnumber%",
            @"%disc_number%":   @"%discnumber%",
            @"%discno.%":       @"%discnumber%",
            @"%year%":          @"%date%",
            @"%total_tracks%":  @"%totaltracks%",
            @"%total_discs%":   @"%totaldiscs%",
        };
    });

    NSMutableArray<NSString *> *hits = [NSMutableArray array];
    for (NSString *typo in typos) {
        if ([lower rangeOfString:typo].location != NSNotFound) {
            [hits addObject:[NSString stringWithFormat:@"%@ → %@", typo, typos[typo]]];
        }
    }
    if (hits.count == 0) return nil;
    return [NSString stringWithFormat:@"Unknown field — did you mean: %@",
            [hits componentsJoinedByString:@", "]];
}

// Resolve a pattern against a representative track from the active playlist —
// prefers selected/focused item, falls back to first. This matches what the
// user is likely looking at in the SimPlaylist panel.
+ (NSString *)previewForPattern:(NSString *)pattern {
    if (pattern.length == 0) return @"";
    auto pm = playlist_manager::get();
    t_size active = pm->get_active_playlist();
    if (active == SIZE_MAX) return @"(no active playlist)";
    t_size itemCount = pm->playlist_get_item_count(active);
    if (itemCount == 0) return @"(active playlist is empty)";

    // Prefer focused item (what user last clicked/arrow-keyed to in SimPlaylist),
    // fall back to first item.
    metadb_handle_ptr handle;
    if (!pm->playlist_get_focus_item_handle(handle, active) || handle.is_empty()) {
        handle = pm->playlist_get_item_handle(active, 0);
    }
    if (handle.is_empty()) return @"(no track to preview)";

    // No fallback: compile() installs "%filename%" on a syntax error, so
    // is_empty() was never true and a malformed pattern previewed as the
    // track's filename, which looks like a legitimate result.
    auto script = simplaylist::TitleFormatHelper::compileWithFallback([pattern UTF8String], nullptr);
    if (script.is_empty()) return @"(invalid pattern)";

    std::string result = simplaylist::TitleFormatHelper::format(handle, script);
    // nil on invalid UTF-8 (corrupt tags) — callers assign this to
    // NSTextField.stringValue, which must never receive nil
    NSString *str = [NSString stringWithUTF8String:result.c_str()] ?: @"";
    NSString *trimmed = [str stringByTrimmingCharactersInSet:
                         [NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (trimmed.length == 0) return @"(empty — fields may be missing on this track)";

    // A pattern such as $pad(x,1000000000) yields a huge string; the preview is
    // a single-line label, so cap what we hand to AppKit. The range is expanded
    // to whole composed characters so the cut never splits a surrogate pair.
    static const NSUInteger kMaxPreviewChars = 200;
    if (str.length > kMaxPreviewChars) {
        NSRange safeRange = [str rangeOfComposedCharacterSequencesForRange:
                             NSMakeRange(0, kMaxPreviewChars)];
        str = [[str substringWithRange:safeRange] stringByAppendingString:@"..."];
    }
    return str;
}

// Warning lookup is pure string matching and stays live per keystroke; the
// preview compiles AND RUNS the pattern against a real track on the main
// thread, so per-field refreshes are debounced from controlTextDidChange:.
static const NSTimeInterval kPreviewDebounceSeconds = 0.4;

- (void)refreshHeaderPatternPreview {
    _headerPatternPreview.stringValue =
        [SimPlaylistPreferencesController previewForPattern:_headerPatternField.stringValue];
}

- (void)refreshSubgroupPatternPreview {
    _subgroupPatternPreview.stringValue =
        [SimPlaylistPreferencesController previewForPattern:_subgroupPatternField.stringValue];
}

- (void)refreshHeaderPatternWarning {
    NSString *headerWarn = [SimPlaylistPreferencesController warningForPattern:_headerPatternField.stringValue];
    _headerPatternWarning.stringValue = headerWarn ?: @"";
    _headerPatternWarning.hidden = (headerWarn == nil);
}

- (void)refreshSubgroupPatternWarning {
    NSString *subWarn = [SimPlaylistPreferencesController warningForPattern:_subgroupPatternField.stringValue];
    _subgroupPatternWarning.stringValue = subWarn ?: @"";
    _subgroupPatternWarning.hidden = (subWarn == nil);
}

- (void)refreshPatternWarnings {
    [self refreshHeaderPatternWarning];
    [self refreshHeaderPatternPreview];
    [self refreshSubgroupPatternWarning];
    [self refreshSubgroupPatternPreview];
}

// Copy the visible pattern fields into the preset they were typed for. Split
// out of -saveAndNotify so -presetChanged: can flush an in-flight edit into the
// OUTGOING preset before _currentPresetIndex moves.
- (void)commitFieldsToPresetAtIndex:(NSInteger)index {
    if (index < 0 || index >= (NSInteger)_presets.count) return;
    GroupPreset *preset = _presets[index];
    preset.headerPattern = _headerPatternField.stringValue;
    preset.subgroupPattern = _subgroupPatternField.stringValue;
}

// Persist the preset list — including which one is active — and tell the panels.
// kGroupPresets is the single source of truth for both; there is no separate
// active-index key (see +[GroupPreset defaultActivePresetIndex]).
- (void)persistPresetsAndNotify {
    if (![GroupPreset savePresets:_presets activeIndex:_currentPresetIndex]) {
        FB2K_console_formatter() << "[SimPlaylist] Group presets not saved";
    }
    [[NSNotificationCenter defaultCenter] postNotificationName:SimPlaylistSettingsChangedNotification
                                                        object:nil];
}

- (void)presetChanged:(id)sender {
    NSInteger index = _presetPopup.indexOfSelectedItem;
    if (index < 0 || index >= (NSInteger)_presets.count) return;
    if (index == _currentPresetIndex) return;  // re-selecting the same item

    // A pending debounced save belongs to the preset that is on its way out.
    // Cancel it before the index moves — once -updateFieldsForPreset: below
    // repopulates the fields, a late firing would write the incoming preset's
    // own values back over itself and post again, for nothing — then
    // flush it by hand against the outgoing index.
    [NSObject cancelPreviousPerformRequestsWithTarget:self
                                             selector:@selector(saveAndNotify)
                                               object:nil];
    [self commitFieldsToPresetAtIndex:_currentPresetIndex];

    _currentPresetIndex = index;
    [self updateFieldsForPreset:_presets[index]];

    // This is the fix for "switching preset does nothing": the selection used
    // to be written to a key the playlist panel never read, so nothing changed
    // until an unrelated field edit happened to rewrite kGroupPresets.
    [self persistPresetsAndNotify];
}

- (void)saveAndNotify {
    if (_currentPresetIndex < 0 || _currentPresetIndex >= (NSInteger)_presets.count) return;
    [self commitFieldsToPresetAtIndex:_currentPresetIndex];
    [self persistPresetsAndNotify];
}

#pragma mark - NSTextFieldDelegate

- (void)controlTextDidEndEditing:(NSNotification *)notification {
    if (notification.object == _librarySortPatternField) {
        [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(saveLibrarySortPattern) object:nil];
        [self saveLibrarySortPattern];
        // Sort only once editing ends, not on every pause while typing.
        simplaylist::sortLibrarySelection();
        return;
    }
    // Cancel the debounced save first: otherwise tabbing out of a field saves
    // here and again when the pending perform fires, for nothing.
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(saveAndNotify) object:nil];
    [self saveAndNotify];
}

- (void)controlTextDidChange:(NSNotification *)notification {
    // Not part of the preset: saved on its own, without rebuilding the panels.
    if (notification.object == _librarySortPatternField) {
        [self refreshLibrarySortNote];
        [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(saveLibrarySortPattern) object:nil];
        [self performSelector:@selector(saveLibrarySortPattern) withObject:nil afterDelay:0.5];
        return;
    }
    // Live warnings update immediately so the user gets feedback as they type;
    // only the edited field's preview is (re)scheduled.
    if (notification.object == _headerPatternField) {
        [self refreshHeaderPatternWarning];
        [NSObject cancelPreviousPerformRequestsWithTarget:self
                                                 selector:@selector(refreshHeaderPatternPreview)
                                                   object:nil];
        [self performSelector:@selector(refreshHeaderPatternPreview)
                   withObject:nil
                   afterDelay:kPreviewDebounceSeconds];
    } else if (notification.object == _subgroupPatternField) {
        [self refreshSubgroupPatternWarning];
        [NSObject cancelPreviousPerformRequestsWithTarget:self
                                                 selector:@selector(refreshSubgroupPatternPreview)
                                                   object:nil];
        [self performSelector:@selector(refreshSubgroupPatternPreview)
                   withObject:nil
                   afterDelay:kPreviewDebounceSeconds];
    }
    // Debounce save/notify to avoid rebuilding on every keystroke
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(saveAndNotify) object:nil];
    [self performSelector:@selector(saveAndNotify) withObject:nil afterDelay:0.5];
}

- (void)refreshArtCacheSize {
    __weak SimPlaylistPreferencesController *weakSelf = self;
    [[AlbumArtCache sharedCache] artStoreBytesWithCompletion:^(uint64_t bytes) {
        weakSelf.artCacheSizeLabel.stringValue = [NSString stringWithFormat:@"%llu MB", (unsigned long long)(bytes >> 20)];
    }];
}

- (void)clearArtCache:(id)sender {
    __weak SimPlaylistPreferencesController *weakSelf = self;
    [[AlbumArtCache sharedCache] clearArtStoreWithCompletion:^{
        [weakSelf refreshArtCacheSize];
    }];
}

- (void)albumArtSizeChanged:(id)sender {
    NSInteger size = _albumArtSizeSlider.integerValue;
    _albumArtSizeLabel.stringValue = [NSString stringWithFormat:@"%ld px", (long)size];

    // The slider is continuous, and every step previews in the panels: a change of art size
    // costs them a derive and a draw, no detection. The last step, on mouse-up, is what stays.
    NSEventType type = NSApp.currentEvent.type;
    const BOOL dragging = (type == NSEventTypeLeftMouseDown || type == NSEventTypeLeftMouseDragged);
    if (dragging && _artDragBaseColumnWidth == kNoArtDrag) {
        _artDragBaseColumnWidth = simplaylist::loadGroupColumnWidth();
    }
    simplaylist::saveAlbumArtSize(size, _artDragBaseColumnWidth != kNoArtDrag
                                            ? _artDragBaseColumnWidth
                                            : simplaylist::loadGroupColumnWidth());
    if (!dragging) _artDragBaseColumnWidth = kNoArtDrag;

    // Notify views to refresh
    [[NSNotificationCenter defaultCenter] postNotificationName:SimPlaylistSettingsChangedNotification
                                                        object:nil];
}

// Inline has no use for Group Header Spacing (its header is a plain row) and
// takes Album Spacing in the same place instead.
- (void)updateSpacingControlsForHeaderStyle:(NSInteger)style {
    const BOOL isInline = (style == 2);
    _groupHeaderSpacingLabel.hidden = isInline;
    _groupHeaderSpacingPopup.hidden = isInline;
    _inlineAlbumSpacingLabel.hidden = !isInline;
    _inlineAlbumSpacingPopup.hidden = !isInline;
}

- (void)inlineAlbumSpacingChanged:(id)sender {
    NSInteger spacing = _inlineAlbumSpacingPopup.indexOfSelectedItem;
    simplaylist_config::setConfigInt(simplaylist_config::kInlineAlbumSpacing, spacing);

    // Notify views to refresh
    [[NSNotificationCenter defaultCenter] postNotificationName:SimPlaylistSettingsChangedNotification
                                                        object:nil];
}

- (void)headerStyleChanged:(id)sender {
    NSInteger style = _headerStylePopup.indexOfSelectedItem;
    simplaylist_config::setConfigInt(simplaylist_config::kHeaderDisplayStyle, style);
    [self updateSpacingControlsForHeaderStyle:style];

    // Notify views to refresh
    [[NSNotificationCenter defaultCenter] postNotificationName:SimPlaylistSettingsChangedNotification
                                                        object:nil];
}

- (void)nowPlayingShadingChanged:(id)sender {
    bool enabled = (_nowPlayingShadingCheckbox.state == NSControlStateValueOn);
    simplaylist_config::setConfigBool(simplaylist_config::kNowPlayingShading, enabled);

    // Notify views to refresh
    [[NSNotificationCenter defaultCenter] postNotificationName:SimPlaylistRedrawNeededNotification
                                                        object:nil];
}

- (void)showFirstSubgroupChanged:(id)sender {
    bool enabled = (_showFirstSubgroupCheckbox.state == NSControlStateValueOn);
    simplaylist_config::setConfigBool(simplaylist_config::kShowFirstSubgroupHeader, enabled);

    // Notify views to refresh
    [[NSNotificationCenter defaultCenter] postNotificationName:SimPlaylistSettingsChangedNotification
                                                        object:nil];
}

- (void)hideSingleSubgroupChanged:(id)sender {
    bool enabled = (_hideSingleSubgroupCheckbox.state == NSControlStateValueOn);
    simplaylist_config::setConfigBool(simplaylist_config::kHideSingleSubgroup, enabled);

    // Notify views to refresh
    [[NSNotificationCenter defaultCenter] postNotificationName:SimPlaylistSettingsChangedNotification
                                                        object:nil];
}

- (void)dimParenthesesChanged:(id)sender {
    bool enabled = (_dimParenthesesCheckbox.state == NSControlStateValueOn);
    simplaylist_config::setConfigBool(simplaylist_config::kDimParentheses, enabled);

    // Notify views to refresh
    [[NSNotificationCenter defaultCenter] postNotificationName:SimPlaylistRedrawNeededNotification
                                                        object:nil];
}

- (void)showGroupDurationChanged:(id)sender {
    bool enabled = (_showGroupDurationCheckbox.state == NSControlStateValueOn);
    simplaylist_config::setConfigBool(simplaylist_config::kShowGroupDuration, enabled);

    // Notify views to refresh
    [[NSNotificationCenter defaultCenter] postNotificationName:SimPlaylistRedrawNeededNotification
                                                        object:nil];
}

- (void)displaySizeChanged:(id)sender {
    NSInteger size = _displaySizePopup.indexOfSelectedItem;
    simplaylist_config::setConfigInt(simplaylist_config::kDisplaySize, size);

    // Notify views to refresh
    [[NSNotificationCenter defaultCenter] postNotificationName:SimPlaylistSettingsChangedNotification
                                                        object:nil];
}

- (void)headerSizeChanged:(id)sender {
    NSInteger size = _headerSizePopup.indexOfSelectedItem;
    simplaylist_config::setConfigInt(simplaylist_config::kColumnHeaderSize, size);

    // Notify views to refresh
    [[NSNotificationCenter defaultCenter] postNotificationName:SimPlaylistSettingsChangedNotification
                                                        object:nil];
}

- (void)headerAccentChanged:(id)sender {
    NSInteger accent = _headerAccentPopup.indexOfSelectedItem;
    simplaylist_config::setConfigInt(simplaylist_config::kHeaderAccentColor, accent);

    // Notify views to refresh
    [[NSNotificationCenter defaultCenter] postNotificationName:SimPlaylistSettingsChangedNotification
                                                        object:nil];
}

- (void)groupHeaderSpacingChanged:(id)sender {
    NSInteger spacing = _groupHeaderSpacingPopup.indexOfSelectedItem;
    simplaylist_config::setConfigInt(simplaylist_config::kGroupHeaderSpacing, spacing);

    // Notify views to refresh
    [[NSNotificationCenter defaultCenter] postNotificationName:SimPlaylistSettingsChangedNotification
                                                        object:nil];
}

- (void)glassBackgroundChanged:(id)sender {
    bool enabled = (_glassBackgroundCheckbox.state == NSControlStateValueOn);
    simplaylist_config::setConfigBool(simplaylist_config::kGlassBackground, enabled);

    // Applied by -handleSettingsChanged:, which toggles the background subview in
    // place; the root view isn't replaced.
    [[NSNotificationCenter defaultCenter] postNotificationName:SimPlaylistSettingsChangedNotification
                                                        object:nil];
}

- (void)debugRenderingChanged:(id)sender {
    bool enabled = (_debugRenderingCheckbox.state == NSControlStateValueOn);
    simplaylist_config::setConfigBool(simplaylist_config::kDebugRendering, enabled);

    // Notify views to refresh
    [[NSNotificationCenter defaultCenter] postNotificationName:SimPlaylistRedrawNeededNotification
                                                        object:nil];
}

- (void)dragToFinderMoveChanged:(id)sender {
    bool enabled = (_dragToFinderMoveCheckbox.state == NSControlStateValueOn);
    simplaylist_config::setConfigBool(simplaylist_config::kDragToFinderMove, enabled);

    // The view holds it from the last settings it took, so it has to hear of this.
    [[NSNotificationCenter defaultCenter] postNotificationName:SimPlaylistRedrawNeededNotification
                                                        object:nil];
}

- (void)preserveQueueChanged:(id)sender {
    bool enabled = (_preserveQueueCheckbox.state == NSControlStateValueOn);
    simplaylist_config::setConfigBool(simplaylist_config::kDoubleClickPreservesQueue, enabled);
}

- (void)keepPlayingPlaylistChanged:(id)sender {
    bool enabled = (_keepPlayingPlaylistCheckbox.state == NSControlStateValueOn);
    simplaylist_config::setConfigBool(simplaylist_config::kKeepPlayingPlaylist, enabled);
}

- (void)sortLibrarySelectionChanged:(id)sender {
    bool enabled = (_sortLibrarySelectionCheckbox.state == NSControlStateValueOn);
    simplaylist_config::setConfigBool(simplaylist_config::kSortLibrarySelection, enabled);
    _librarySortPatternField.enabled = enabled;
    simplaylist::sortLibrarySelection();
}

// An empty field deletes the key (the config store's idiom), which brings back
// the default pattern shown as the placeholder.
- (void)saveLibrarySortPattern {
    simplaylist_config::setConfigString(simplaylist_config::kLibrarySelectionSortPattern,
                                        _librarySortPatternField.stringValue.UTF8String);
}

- (void)refreshLibrarySortNote {
    NSString *warning = [SimPlaylistPreferencesController warningForPattern:_librarySortPatternField.stringValue];
    _librarySortNote.stringValue = warning ?: @"Re-sorts the ReFacets selection each time it changes, so the order survives switching artists";
    _librarySortNote.textColor = warning ? [NSColor systemOrangeColor] : [NSColor secondaryLabelColor];
}

- (void)keepPlayingHelpClicked:(NSButton *)sender {
    if (self.keepPlayingHelpPopover.isShown) {
        [self.keepPlayingHelpPopover close];
        return;
    }

    NSString *text =
        @"foobar2000 tracks two playlists independently: the one displayed in the UI "
        @"(active playlist) and the one playback continues in when the current track "
        @"ends (playing playlist).\n\n"
        @"On the Mac, browsing the media library with ReFacets silently redirects the "
        @"playing playlist to a hidden playlist mirroring your selection. Your track "
        @"keeps playing, but the moment it ends, playback jumps to the first browsed "
        @"track and abandons your playlist. No native setting prevents this.\n\n"
        @"With this option on, SimPlaylist detects the redirect and points playback "
        @"continuation back at the playlist the current track is playing from, so "
        @"browsing the library never changes what plays next.\n\n"
        @"Double-clicking a track in ReFacets still starts playback from the selection "
        @"as usual, and the playback queue always takes priority either way. Each "
        @"restore is logged to the foobar2000 console.";

    NSFont *font = [NSFont systemFontOfSize:12];
    CGFloat textWidth = 340;
    NSRect textRect = [text boundingRectWithSize:NSMakeSize(textWidth, CGFLOAT_MAX)
                                         options:NSStringDrawingUsesLineFragmentOrigin
                                      attributes:@{NSFontAttributeName: font}];
    CGFloat textHeight = ceil(textRect.size.height) + 4;

    NSView *content = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, textWidth + 28, textHeight + 28)];
    NSTextField *label = [NSTextField wrappingLabelWithString:text];
    label.font = font;
    label.frame = NSMakeRect(14, 14, textWidth, textHeight);
    [content addSubview:label];

    NSViewController *vc = [[NSViewController alloc] init];
    vc.view = content;

    NSPopover *popover = [[NSPopover alloc] init];
    popover.contentViewController = vc;
    popover.behavior = NSPopoverBehaviorTransient;
    self.keepPlayingHelpPopover = popover;
    [popover showRelativeToRect:sender.bounds ofView:sender preferredEdge:NSRectEdgeMaxY];
}

- (void)queueDisplayStyleChanged:(id)sender {
    int64_t style = [_queueDisplayStylePopup indexOfSelectedItem];
    simplaylist_config::setConfigInt(simplaylist_config::kQueueDisplayStyle, style);
    [[NSNotificationCenter defaultCenter] postNotificationName:SimPlaylistRedrawNeededNotification object:nil];
}

// A pop-up of the Display Style box, with its control's items (Core/DisplayStyleOptions.h).
- (NSPopUpButton *)displayStylePopupFor:(simplaylist::DisplayStylePrefsControl)control frame:(NSRect)frame action:(SEL)action {
    NSPopUpButton *popup = [[NSPopUpButton alloc] initWithFrame:frame pullsDown:NO];
    const long count = (long)simplaylist::prefsItemCount(control);
    for (long item = 0; item < count; item++) {
        [popup addItemWithTitle:@(simplaylist::prefsItemTitle(control, item))];
    }
    popup.target = self;
    popup.action = action;
    return popup;
}

// The Rows and Grid pop-ups are enabled only while their style is selected, their labels dimmed with them.
- (void)updateDisplayStyleOptionsForStyle:(long)style {
    const BOOL rows = simplaylist::prefsControlEnabled(simplaylist::DisplayStylePrefsControl::RowsGroupHeaders, style);
    const BOOL grid = simplaylist::prefsControlEnabled(simplaylist::DisplayStylePrefsControl::GridTileSize, style);
    _rowsGroupHeadersPopup.enabled = rows;
    _rowsGroupHeadersLabel.textColor = rows ? [NSColor labelColor] : [NSColor disabledControlTextColor];
    _gridTileSizePopup.enabled = grid;
    _gridTileSizeLabel.textColor = grid ? [NSColor labelColor] : [NSColor disabledControlTextColor];
}

// The chosen item's one key write (Core/DisplayStyleOptions.h), stored as the Display Style menu stores its choices, then
// SettingsChanged, as Header Display posts, so every panel applies it. A style or an option is a kLayout change: no panel
// detects again. No preview here: a choice applies at once.
- (void)storeDisplayStyleItemOf:(NSPopUpButton *)popup control:(simplaylist::DisplayStylePrefsControl)control {
    const std::optional<simplaylist::DisplayStyleKeyWrite> write =
        simplaylist::prefsItemKeyWrite(control, (long)popup.indexOfSelectedItem);
    if (!write) return;
    simplaylist::storeDisplayStyleKeyWrite(*write);
    if (control == simplaylist::DisplayStylePrefsControl::Style) [self updateDisplayStyleOptionsForStyle:write->value];
    [[NSNotificationCenter defaultCenter] postNotificationName:SimPlaylistSettingsChangedNotification object:nil];
}

- (void)displayStyleChanged:(id)sender {
    [self storeDisplayStyleItemOf:_displayStylePopup control:simplaylist::DisplayStylePrefsControl::Style];
}

- (void)rowsGroupHeadersChanged:(id)sender {
    [self storeDisplayStyleItemOf:_rowsGroupHeadersPopup control:simplaylist::DisplayStylePrefsControl::RowsGroupHeaders];
}

- (void)gridTileSizeChanged:(id)sender {
    [self storeDisplayStyleItemOf:_gridTileSizePopup control:simplaylist::DisplayStylePrefsControl::GridTileSize];
}

- (void)finderOpenBehaviorChanged:(id)sender {
    int64_t behavior = [_finderOpenBehaviorPopup indexOfSelectedItem];
    simplaylist_config::setConfigInt(simplaylist_config::kFinderOpenBehavior, behavior);
}

- (void)finderOpenTargetChanged:(id)sender {
    NSString *value = _finderOpenTargetPopup.titleOfSelectedItem ?: @"";
    simplaylist_config::setConfigString(simplaylist_config::kFinderOpenTargetPlaylist,
                                        [value UTF8String]);
}

- (void)showComponentInfo:(NSButton *)sender {
    JLShowComponentInfo(sender, JLComponentInfoRows());
}

@end

#pragma mark - Preferences Page Registration

namespace {

// GUID for our preferences page
static const GUID guid_simplaylist_preferences =
    { 0x8a9e2c41, 0x3b7d, 0x4f52, { 0x9e, 0x1a, 0x5c, 0x8b, 0x3d, 0x6f, 0x4e, 0x2a } };

class simplaylist_preferences_page : public preferences_page_v2 {
public:
    const char* get_name() override {
        return "SimPlaylist";
    }

    GUID get_guid() override {
        return guid_simplaylist_preferences;
    }

    GUID get_parent_guid() override {
        return preferences_page::guid_display;  // Under Display in preferences
    }

    double get_sort_priority() override {
        return 0;
    }

    service_ptr instantiate() override {
        SimPlaylistPreferencesController *vc = [[SimPlaylistPreferencesController alloc] init];
        return fb2k::wrapNSObject(vc);
    }
};

FB2K_SERVICE_FACTORY(simplaylist_preferences_page);

} // namespace

void SimPlaylistShowPreferencesPage(void) {
    simplaylist::runGuarded("Opening SimPlaylist's preferences", ^{
        auto uiControl = ui_control::get();
        if (uiControl.is_valid()) uiControl->show_preferences(guid_simplaylist_preferences);
    });
}
