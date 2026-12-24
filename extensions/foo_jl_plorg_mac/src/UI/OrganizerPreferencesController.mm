//
//  OrganizerPreferencesController.mm
//  foo_plorg_mac
//
//  Preferences page in the Waveform Seekbar / Level Meter style: two columns
//  of cards, each setting with a short hint. Every control is built once;
//  relayout hides the Mirror SSD and Traktor rows while their checkbox is
//  unticked and re-frames the cards around text whose height changes (status,
//  refusals).
//

#import "OrganizerPreferencesController.h"
#import "LinkFoldersController.h"
#import "../Core/TreeModel.h"
#import "../Core/ConfigHelper.h"
#import "../Core/MirrorStatusService.h"
#import "../../../../shared/PreferencesCommon.h"
#include "../Integration/ComponentInfo.h"
#import "../Integration/LinkService.h"
#include "../Integration/MirrorStatusField.h"
#import "../Integration/PlorgLinkPaths.h"
#include "../../../../shared/jl_link_paths.h"

#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>

#include <algorithm>
#include <cmath>
#include <initializer_list>
#include <limits.h>
#include <string>
#include <vector>

// Flipped document view: the page scrolls from the top.
@interface PlorgPreferencesFlippedView : NSView
@end

@implementation PlorgPreferencesFlippedView
- (BOOL)isFlipped { return YES; }
@end

static NSString * const kMirrorEnabledHintText =
    @"Adds %plorg_mirror_status%: whether a track under a share folder is also on an external SSD.";
static NSString * const kMirrorSubfolderHintText =
    @"The folder on the SSD that holds the same files as the share folder. Empty = the SSD's top level.";
static NSString * const kMirrorShareFolderHintText =
    @"The folder foobar2000's track paths start with, usually the share's link (the link folder under Adding files).";
static NSString * const kLinkFolderHintText = @"Usually the same folder as the Mirror SSD share folder.";
static NSString * const kTraktorCollectionHintText =
    @"Traktor's collection.nml. Empty = found automatically.";

namespace {

// Same geometry as the Waveform Seekbar and Level Meter pages, except the
// title: it keeps foobar2000's 20 pt from the top (those pages use 10).
constexpr CGFloat kPageWidth = 660.0;
constexpr CGFloat kMargin = 20.0;
constexpr CGFloat kColumnGap = 16.0;
constexpr CGFloat kColumnWidth = (kPageWidth - 2 * kMargin - kColumnGap) / 2;   // 302
constexpr CGFloat kCardGap = 16.0;
constexpr CGFloat kCardPad = 14.0;
constexpr CGFloat kRowGap = 12.0;
constexpr CGFloat kHintIndent = 20.0;   // under a checkbox's title
constexpr CGFloat kTitleY = 20.0;
constexpr CGFloat kTop = 52.0;          // first card, below the title

enum class PrefsRowKind { Checkbox, Popup, Field, Button, Text };

// One setting: optional heading above, the control, an optional button at the
// right end of a field's row, an optional hint below.
struct PrefsRow {
    PrefsRowKind kind = PrefsRowKind::Checkbox;
    NSTextField *heading = nil;
    NSView *control = nil;
    NSButton *accessory = nil;
    NSTextField *hint = nil;
    bool mirrorDetail = false;      // shown only while the Mirror SSD checkbox is ticked
    bool traktorDetail = false;     // shown only while the Traktor checkbox is ticked
};

struct PrefsCard {
    NSTextField *title = nil;
    NSBox *box = nil;
    int column = 0;
    std::vector<PrefsRow> rows;
};

// The one hint style; refusals turn it red and restoring comes back here.
void styleHint(NSTextField *hint) {
    hint.font = [NSFont systemFontOfSize:11];
    hint.textColor = [NSColor secondaryLabelColor];
}

void hideViews(std::initializer_list<NSView *> views, bool hidden) {
    for (NSView *v : views) if (v) v.hidden = hidden;
}

// File system representation, then NFC: the mount path from the mount table
// and a path from the open panel compare in one form.
std::string comparablePath(NSString *path) {
    char buf[PATH_MAX * 4];
    if (path.length == 0 || ![path getFileSystemRepresentation:buf maxLength:sizeof(buf)]) return "";
    NSString *decoded = [NSString stringWithUTF8String:buf];
    const char *nfc = decoded.precomposedStringWithCanonicalMapping.UTF8String;
    return nfc ? nfc : "";
}

// Path components without the "/" entries (leading root, trailing slash).
NSArray<NSString *> *pathParts(NSString *path) {
    NSMutableArray<NSString *> *parts = [NSMutableArray array];
    for (NSString *part in path.pathComponents) {
        if (![part isEqualToString:@"/"]) [parts addObject:part];
    }
    return parts;
}

} // namespace

@interface OrganizerPreferencesController () {
    PlorgPreferencesFlippedView *_page;
    std::vector<PrefsCard> _cards;
    NSButton *_resetButton;
}
@property (nonatomic, strong) NSButton *singleClickActivateCheckbox;
@property (nonatomic, strong) NSButton *doubleClickPlayCheckbox;
@property (nonatomic, strong) NSButton *autoRevealPlayingCheckbox;
@property (nonatomic, strong) NSButton *showIconsCheckbox;
@property (nonatomic, strong) NSButton *showTreeLinesCheckbox;
@property (nonatomic, strong) NSButton *transparentBackgroundCheckbox;
@property (nonatomic, strong) NSButton *pathEncodedNamesCheckbox;
@property (nonatomic, strong) NSTextField *nodeFormatField;
@property (nonatomic, strong) NSButton *checkCorruptedOnStartupCheckbox;
@property (nonatomic, strong) NSButton *checkCorruptedNowButton;
@property (nonatomic, strong) NSButton *autoVolumeSyncCheckbox;
@property (nonatomic, strong) NSButton *autoRestartAfterSyncCheckbox;
@property (nonatomic, strong) NSButton *volumeSelfHealCheckbox;
@property (nonatomic, strong) NSButton *mirrorEnabledCheckbox;
@property (nonatomic, strong) NSPopUpButton *mirrorVolumePopup;
@property (nonatomic, strong) NSTextField *mirrorSubfolderField;
@property (nonatomic, strong) NSButton *mirrorChooseButton;
@property (nonatomic, strong) NSTextField *mirrorSubfolderHint;
@property (nonatomic, strong) NSTextField *mirrorShareFolderField;
@property (nonatomic, strong) NSTextField *mirrorShareFolderHint;
@property (nonatomic, strong) NSTextField *mirrorStatusLabel;
@property (nonatomic, strong) NSTextField *mirrorCountLabel;
@property (nonatomic, strong) NSButton *traktorEnabledCheckbox;
@property (nonatomic, strong) NSTextField *traktorCollectionField;
@property (nonatomic, strong) NSTextField *traktorCollectionHint;
@property (nonatomic, strong) NSTextField *traktorStatusLabel;
@property (nonatomic, strong) NSButton *traktorWriteCheckbox;
@property (nonatomic, strong) NSButton *traktorSuggestCheckbox;
@property (nonatomic, strong) NSButton *linkPathsEnabledCheckbox;
@property (nonatomic, strong) NSTextField *linkPathsFolderField;
@property (nonatomic, strong) NSTextField *linkPathsStatusLabel;
@property (nonatomic, strong) NSTextField *linkPathsFolderHint;
@property (nonatomic, strong) NSButton *linkPathsSyncCheckbox;
@end

@implementation OrganizerPreferencesController

- (instancetype)init {
    self = [super initWithNibName:nil bundle:nil];
    return self;
}

- (void)loadView {
    // The page is taller than the host's box: a flipped document view sized
    // to its content, inside a scroll view. The horizontal scroller (hidden
    // when the page fits) keeps the right column reachable in a narrow host.
    _page = [[PlorgPreferencesFlippedView alloc] initWithFrame:NSMakeRect(0, 0, kPageWidth, 600)];
    _page.autoresizingMask = 0;

    NSScrollView *scrollView = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, 0, kPageWidth, 600)];
    scrollView.hasVerticalScroller = YES;
    scrollView.hasHorizontalScroller = YES;
    scrollView.autohidesScrollers = YES;
    scrollView.borderType = NSNoBorder;
    scrollView.drawsBackground = NO;
    scrollView.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    scrollView.documentView = _page;
    self.view = scrollView;

    [self buildPage];
    [self relayout];
}

- (void)viewDidLoad {
    [super viewDidLoad];
    [self loadSettings];
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(mirrorStatusChanged:)
                                                 name:PlorgMirrorStatusChangedNotification
                                               object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(linksChanged:)
                                                 name:PlorgLinksChangedNotification
                                               object:nil];
    // Another JL component (or this page) changed the Adding files settings
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(linkPathsChanged:)
                                                 name:jl_link_paths::kChangedNotification
                                               object:nil];
}

- (void)viewWillAppear {
    [super viewWillAppear];
    if ([self traktorShown]) [[PlorgLinkService shared] refreshStatus];
    [self updateLinkPathsStatus];  // the share may have been mounted or unmounted since
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

#pragma mark - Building blocks

- (void)beginCard:(NSString *)title column:(int)column {
    PrefsCard card;
    card.column = column;
    card.title = [NSTextField labelWithAttributedString:[[NSAttributedString alloc]
        initWithString:title.uppercaseString
            attributes:@{ NSFontAttributeName: [NSFont systemFontOfSize:11 weight:NSFontWeightMedium],
                          NSForegroundColorAttributeName: [NSColor secondaryLabelColor],
                          NSKernAttributeName: @0.6 }]];
    [card.title sizeToFit];
    [_page addSubview:card.title];
    card.box = [[NSBox alloc] initWithFrame:NSZeroRect];
    card.box.boxType = NSBoxCustom;
    card.box.titlePosition = NSNoTitle;
    card.box.cornerRadius = 8.0;
    card.box.borderWidth = 1.0;
    card.box.borderColor = [NSColor separatorColor];
    card.box.fillColor = [[NSColor labelColor] colorWithAlphaComponent:0.035];
    [_page addSubview:card.box positioned:NSWindowBelow relativeTo:nil];
    _cards.push_back(std::move(card));
}

- (NSTextField *)headingWithText:(NSString *)text {
    NSTextField *label = [NSTextField labelWithString:text];
    label.font = [NSFont systemFontOfSize:13];
    [_page addSubview:label];
    return label;
}

- (NSTextField *)hintWithText:(NSString *)text {
    if (text.length == 0) return nil;
    NSTextField *hint = [NSTextField wrappingLabelWithString:text];
    styleHint(hint);
    [_page addSubview:hint];
    return hint;
}

// Adds the row to the current card. The heading titles the control for
// VoiceOver and the hint becomes its help text.
- (void)addRow:(PrefsRow)row {
    for (NSView *v : std::initializer_list<NSView *>{ row.heading, row.control, row.accessory, row.hint }) {
        if (v && !v.superview) [_page addSubview:v];
    }
    if (row.heading && row.control) row.control.accessibilityTitleUIElement = row.heading;
    if (row.hint && row.control && row.kind != PrefsRowKind::Text) {
        row.control.accessibilityHelp = row.hint.stringValue;
    }
    _cards.back().rows.push_back(std::move(row));
}

- (NSButton *)addCheckbox:(NSString *)title action:(SEL)action hint:(NSString *)hint {
    NSButton *box = [NSButton checkboxWithTitle:title target:self action:action];
    box.font = [NSFont systemFontOfSize:13];
    PrefsRow row;
    row.kind = PrefsRowKind::Checkbox;
    row.control = box;
    row.hint = [self hintWithText:hint];
    [self addRow:std::move(row)];
    return box;
}

- (NSTextField *)fieldWithAction:(SEL)action placeholder:(NSString *)placeholder {
    NSTextField *field = [[NSTextField alloc] initWithFrame:NSZeroRect];
    field.placeholderString = placeholder;
    field.target = self;
    field.action = action;
    field.cell.sendsActionOnEndEditing = YES;
    return field;
}

- (NSButton *)pushButton:(NSString *)title action:(SEL)action {
    NSButton *button = [NSButton buttonWithTitle:title target:self action:action];
    [button sizeToFit];
    return button;
}

- (NSTextField *)wrappingText {
    NSTextField *label = [NSTextField wrappingLabelWithString:@""];
    label.font = [NSFont systemFontOfSize:11];
    return label;
}

#pragma mark - Cards

- (void)buildPage {
    NSTextField *title = JLCreatePreferencesTitle(@"Playlist Organizer Settings");
    [title sizeToFit];
    title.frameOrigin = NSMakePoint(kMargin, kTitleY);
    [_page addSubview:title];
    JLAddPreferencesInfoButton(_page, title, self, @selector(showComponentInfo:));

    // ---------- Left column ----------

    [self beginCard:@"Behavior" column:0];
    self.singleClickActivateCheckbox = [self addCheckbox:@"Activate playlist on single click"
                                                  action:@selector(settingsChanged:) hint:nil];
    self.doubleClickPlayCheckbox = [self addCheckbox:@"Play next track on double-click"
                                              action:@selector(settingsChanged:) hint:nil];
    self.autoRevealPlayingCheckbox = [self addCheckbox:@"Auto-reveal currently playing playlist"
                                                action:@selector(settingsChanged:) hint:nil];
    // Its own action: migrates the playlist names and warns about collisions.
    self.pathEncodedNamesCheckbox = [self addCheckbox:@"Encode folder path in playlist names"
                                               action:@selector(pathEncodedNamesChanged:)
                                                 hint:@"e.g. \"Rock » 80s » My Playlist\" in foobar2000."];

    [self beginCard:@"Appearance" column:0];
    self.showIconsCheckbox = [self addCheckbox:@"Show folder/playlist icons"
                                        action:@selector(settingsChanged:) hint:nil];
    self.showTreeLinesCheckbox = [self addCheckbox:@"Show tree connection lines"
                                            action:@selector(settingsChanged:)
                                              hint:@"Best with one nesting level."];
    self.transparentBackgroundCheckbox = [self addCheckbox:@"Transparent background (glass effect)"
                                                    action:@selector(settingsChanged:)
                                                      hint:@"Takes effect after a restart."];
    {
        self.nodeFormatField = [self fieldWithAction:@selector(settingsChanged:) placeholder:@"%node_name%"];
        PrefsRow row;
        row.kind = PrefsRowKind::Field;
        row.heading = [self headingWithText:@"Node format"];
        row.control = self.nodeFormatField;
        row.hint = [self hintWithText:@"Variables: %node_name%, %is_folder%, %count%"];
        [self addRow:std::move(row)];
    }

    [self buildTraktorCard];

    // ---------- Right column ----------

    [self beginCard:@"Network volumes" column:1];
    self.autoVolumeSyncCheckbox = [self addCheckbox:@"Auto-repair volume UUIDs on startup"
                                             action:@selector(settingsChanged:)
                                               hint:@"Fixes playlists when SMB shares remount with a new UUID."];
    self.autoRestartAfterSyncCheckbox = [self addCheckbox:@"Prompt to restart after repairs"
                                                   action:@selector(settingsChanged:) hint:nil];
    self.volumeSelfHealCheckbox = [self addCheckbox:@"Self-register mounted volumes"
                                             action:@selector(settingsChanged:)
                                               hint:@"Only volumes that have no working bookmark."];

    [self beginCard:@"Diagnostics" column:1];
    self.checkCorruptedOnStartupCheckbox = [self addCheckbox:@"Check for corrupted playlists on startup"
                                                      action:@selector(settingsChanged:) hint:nil];
    {
        self.checkCorruptedNowButton = [self pushButton:@"Check Now..." action:@selector(checkCorruptedNow:)];
        PrefsRow row;
        row.kind = PrefsRowKind::Button;
        row.control = self.checkCorruptedNowButton;
        [self addRow:std::move(row)];
    }

    [self buildLinkPathsCard];
    [self buildMirrorCard];

    _resetButton = [self pushButton:@"Reset to Defaults" action:@selector(resetToDefaults:)];
    [_page addSubview:_resetButton];
}

// Adding files ("Store share tracks through the link", shared/jl_link_paths.h). The texts are the same in every JL
// component. Every row stays shown: the folder and the sync matter before the option is ticked.
- (void)buildLinkPathsCard {
    [self beginCard:jl_link_paths::kCardTitle column:1];
    self.linkPathsEnabledCheckbox = [self addCheckbox:jl_link_paths::kOptionTitle
                                               action:@selector(linkPathsEnabledChanged:)
                                                 hint:jl_link_paths::kOptionHint];
    {
        // No Choose...: an open panel follows the link to the share.
        self.linkPathsFolderField = [self fieldWithAction:@selector(linkPathsFolderChanged:)
                                              placeholder:jl_link_paths::kFolderPlaceholder];
        PrefsRow row;
        row.kind = PrefsRowKind::Field;
        row.heading = [self headingWithText:jl_link_paths::kFolderHeading];
        row.control = self.linkPathsFolderField;
        [self addRow:std::move(row)];
    }
    {
        // Where the link points, then the hint.
        self.linkPathsStatusLabel = [self wrappingText];
        self.linkPathsFolderHint = [self hintWithText:kLinkFolderHintText];
        PrefsRow row;
        row.kind = PrefsRowKind::Text;
        row.control = self.linkPathsStatusLabel;
        row.hint = self.linkPathsFolderHint;
        [self addRow:std::move(row)];
        self.linkPathsFolderField.accessibilityHelp = kLinkFolderHintText;
    }
    self.linkPathsSyncCheckbox = [self addCheckbox:jl_link_paths::kSyncTitle
                                            action:@selector(linkPathsSyncChanged:)
                                              hint:jl_link_paths::kSyncHint];
}

// Mirror SSD (%plorg_mirror_status%): only the checkbox until it is ticked.
- (void)buildMirrorCard {
    [self beginCard:@"Mirror SSD" column:1];
    self.mirrorEnabledCheckbox = [self addCheckbox:@"Show which tracks are on a mirror SSD"
                                            action:@selector(mirrorEnabledChanged:)
                                              hint:kMirrorEnabledHintText];
    {
        self.mirrorVolumePopup = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:NO];
        self.mirrorVolumePopup.target = self;
        self.mirrorVolumePopup.action = @selector(mirrorVolumeChanged:);
        PrefsRow row;
        row.kind = PrefsRowKind::Popup;
        row.heading = [self headingWithText:@"SSD"];
        row.control = self.mirrorVolumePopup;
        row.mirrorDetail = true;
        [self addRow:std::move(row)];
    }
    {
        self.mirrorSubfolderField = [self fieldWithAction:@selector(mirrorSubfolderChanged:)
                                              placeholder:@"The SSD's top level"];
        self.mirrorChooseButton = [self pushButton:@"Choose..." action:@selector(mirrorChooseSubfolder:)];
        self.mirrorChooseButton.accessibilityLabel = @"Choose folder on the SSD";
        self.mirrorChooseButton.enabled = NO;
        self.mirrorSubfolderHint = [self hintWithText:kMirrorSubfolderHintText];
        PrefsRow row;
        row.kind = PrefsRowKind::Field;
        row.heading = [self headingWithText:@"Folder on the SSD"];
        row.control = self.mirrorSubfolderField;
        row.accessory = self.mirrorChooseButton;
        row.hint = self.mirrorSubfolderHint;
        row.mirrorDetail = true;
        [self addRow:std::move(row)];
        self.mirrorChooseButton.accessibilityHelp = kMirrorSubfolderHintText;
    }
    {
        self.mirrorShareFolderField = [self fieldWithAction:@selector(mirrorShareFolderChanged:)
                                                placeholder:@"Not set"];
        self.mirrorShareFolderHint = [self hintWithText:kMirrorShareFolderHintText];
        PrefsRow row;
        row.kind = PrefsRowKind::Field;
        row.heading = [self headingWithText:@"Share folder"];
        row.control = self.mirrorShareFolderField;
        row.hint = self.mirrorShareFolderHint;
        row.mirrorDetail = true;
        [self addRow:std::move(row)];
    }
    {
        // Status line, then the track count in the hint style below it.
        self.mirrorStatusLabel = [self wrappingText];
        self.mirrorCountLabel = [self wrappingText];
        styleHint(self.mirrorCountLabel);
        PrefsRow row;
        row.kind = PrefsRowKind::Text;
        row.control = self.mirrorStatusLabel;
        row.hint = self.mirrorCountLabel;
        row.mirrorDetail = true;
        [self addRow:std::move(row)];
    }
    {
        PrefsRow row;
        row.kind = PrefsRowKind::Button;
        row.control = [self pushButton:@"Rescan now" action:@selector(mirrorRescanNow:)];
        row.mirrorDetail = true;
        [self addRow:std::move(row)];
    }
    {
        PrefsRow row;
        row.kind = PrefsRowKind::Text;
        row.control = [self hintWithText:@"Title formatting field: %plorg_mirror_status%"];
        row.mirrorDetail = true;
        [self addRow:std::move(row)];
    }
}

// Playlist links with Traktor: only the checkbox until it is ticked.
- (void)buildTraktorCard {
    [self beginCard:@"Traktor" column:0];
    self.traktorEnabledCheckbox = [self addCheckbox:@"Link playlists with Traktor"
                                             action:@selector(traktorEnabledChanged:)
                                               hint:@"macOS may ask whether foobar2000 may read your Documents folder."];
    const size_t details = _cards.back().rows.size();
    {
        self.traktorCollectionField = [self fieldWithAction:@selector(traktorCollectionChanged:)
                                                placeholder:@"Found automatically"];
        NSButton *choose = [self pushButton:@"Choose..." action:@selector(traktorChooseCollection:)];
        choose.accessibilityLabel = @"Choose Traktor's collection";
        self.traktorCollectionHint = [self hintWithText:kTraktorCollectionHintText];
        PrefsRow row;
        row.kind = PrefsRowKind::Field;
        row.heading = [self headingWithText:@"Collection"];
        row.control = self.traktorCollectionField;
        row.accessory = choose;
        row.hint = self.traktorCollectionHint;
        [self addRow:std::move(row)];
    }
    {
        self.traktorStatusLabel = [self wrappingText];
        PrefsRow row;
        row.kind = PrefsRowKind::Text;
        row.control = self.traktorStatusLabel;
        [self addRow:std::move(row)];
    }
    self.traktorWriteCheckbox = [self addCheckbox:@"Let plorg change Traktor's collection"
                                           action:@selector(traktorWriteChanged:)
                                             hint:@"Only while Traktor is closed. A backup is kept."];
    self.traktorSuggestCheckbox = [self addCheckbox:@"Suggest updates when Traktor quits"
                                             action:@selector(traktorSuggestChanged:) hint:nil];
    {
        PrefsRow row;
        row.kind = PrefsRowKind::Button;
        row.control = [self pushButton:@"Folders..." action:@selector(traktorEditFolders:)];
        row.control.accessibilityHelp = @"Where foobar2000 finds the files on Traktor's disks.";
        [self addRow:std::move(row)];
    }
    std::vector<PrefsRow> &rows = _cards.back().rows;
    for (size_t i = details; i < rows.size(); i++) rows[i].traktorDetail = true;
}

#pragma mark - Layout

// Places wrapping text at its measured height and returns that height.
- (CGFloat)placeText:(NSTextField *)text x:(CGFloat)x y:(CGFloat)y width:(CGFloat)w {
    text.preferredMaxLayoutWidth = w;
    const CGFloat h = std::ceil([text.cell cellSizeForBounds:NSMakeRect(0, 0, w, 10000)].height);
    text.frame = NSMakeRect(x, y, w, h);
    return h;
}

// Places a push button's visible edge (its alignment rect) at x, y and
// returns the alignment rect.
- (NSRect)placeButton:(NSButton *)button x:(CGFloat)x y:(CGFloat)y {
    NSRect align = [button alignmentRectForFrame:button.frame];
    align.origin = NSMakePoint(x, y);
    button.frame = [button frameForAlignmentRect:align];
    return align;
}

// Lays out one row from y and returns the y below it, row gap included.
- (CGFloat)layoutRow:(PrefsRow &)r x:(CGFloat)x y:(CGFloat)y width:(CGFloat)w {
    switch (r.kind) {
        case PrefsRowKind::Checkbox:
            r.control.frame = NSMakeRect(x, y, w, 18);
            y += 21;
            if (r.hint) y += [self placeText:r.hint x:x + kHintIndent y:y width:w - kHintIndent];
            break;
        case PrefsRowKind::Popup:
            r.heading.frame = NSMakeRect(x, y, w, 17);
            y += 21;
            r.control.frame = NSMakeRect(x - 2, y, w + 4, 26);
            y += 30;
            if (r.hint) y += [self placeText:r.hint x:x y:y width:w];
            break;
        case PrefsRowKind::Field: {
            r.heading.frame = NSMakeRect(x, y, w, 17);
            y += 21;
            const CGFloat fieldH = std::max<CGFloat>(22, r.control.intrinsicContentSize.height);
            CGFloat fieldW = w, rowH = fieldH;
            if (r.accessory) {
                NSRect align = [r.accessory alignmentRectForFrame:r.accessory.frame];
                fieldW = w - NSWidth(align) - 8;
                rowH = std::max(fieldH, NSHeight(align));
                [self placeButton:r.accessory x:x + w - NSWidth(align) y:y + (rowH - NSHeight(align)) / 2];
            }
            r.control.frame = NSMakeRect(x, y + (rowH - fieldH) / 2, fieldW, fieldH);
            y += rowH + 4;
            if (r.hint) y += [self placeText:r.hint x:x y:y width:w];
            break;
        }
        case PrefsRowKind::Button:
            y += NSHeight([self placeButton:(NSButton *)r.control x:x y:y]);
            if (r.hint) y += 4 + [self placeText:r.hint x:x y:y + 4 width:w];
            break;
        case PrefsRowKind::Text:
            y += [self placeText:(NSTextField *)r.control x:x y:y width:w];
            if (r.hint) y += 2 + [self placeText:r.hint x:x y:y + 2 width:w];
            break;
    }
    return y + kRowGap;
}

// Hides the Mirror SSD and Traktor rows while unticked, re-frames every card
// (text heights may have changed), Reset under the taller column, and the page.
- (void)relayout {
    const bool mirrorShown = self.mirrorEnabledCheckbox.state == NSControlStateValueOn;
    const bool traktorShown = [self traktorShown];
    const CGFloat columnX[2] = { kMargin, kMargin + kColumnWidth + kColumnGap };
    CGFloat columnY[2] = { kTop, kTop };

    for (PrefsCard &card : _cards) {
        const CGFloat left = columnX[card.column], top = columnY[card.column];
        const CGFloat x = left + kCardPad, w = kColumnWidth - 2 * kCardPad;
        CGFloat y = top + kCardPad;
        card.title.frameOrigin = NSMakePoint(x, y);
        y += NSHeight(card.title.frame) + 10;
        for (PrefsRow &r : card.rows) {
            const bool shown = (!r.mirrorDetail || mirrorShown) && (!r.traktorDetail || traktorShown);
            hideViews({ r.heading, r.control, r.accessory, r.hint }, !shown);
            if (shown) y = [self layoutRow:r x:x y:y width:w];
        }
        y -= kRowGap;   // the last row's gap becomes the card's padding
        card.box.frame = NSMakeRect(left, top, kColumnWidth, y + kCardPad - top);
        columnY[card.column] = NSMaxY(card.box.frame) + kCardGap;
    }

    const NSRect reset = [self placeButton:_resetButton x:kMargin y:std::max(columnY[0], columnY[1])];
    [_page setFrameSize:NSMakeSize(kPageWidth, std::max(NSMaxY(reset), NSMaxY(_resetButton.frame)) + kMargin)];
}

#pragma mark - Settings

- (void)loadSettings {
    // Load settings from config
    BOOL singleClick = plorg_config::getConfigBool(plorg_config::kSingleClickActivate, plorg_config::kDefaultSingleClickActivate);
    BOOL doubleClickPlay = plorg_config::getConfigBool(plorg_config::kDoubleClickPlay, plorg_config::kDefaultDoubleClickPlay);
    BOOL autoReveal = plorg_config::getConfigBool(plorg_config::kAutoRevealPlaying, plorg_config::kDefaultAutoRevealPlaying);
    BOOL showIcons = plorg_config::getConfigBool(plorg_config::kShowIcons, plorg_config::kDefaultShowIcons);
    BOOL showTreeLines = plorg_config::getConfigBool(plorg_config::kShowTreeLines, plorg_config::kDefaultShowTreeLines);
    BOOL transparentBackground = plorg_config::getConfigBool(plorg_config::kTransparentBackground, plorg_config::kDefaultTransparentBackground);
    BOOL pathEncodedNames = plorg_config::getConfigBool(plorg_config::kPathEncodedNames, plorg_config::kDefaultPathEncodedNames);
    BOOL checkCorruptedOnStartup = plorg_config::getConfigBool(plorg_config::kCheckCorruptedOnStartup, plorg_config::kDefaultCheckCorruptedOnStartup);
    BOOL autoVolumeSync = plorg_config::getConfigBool(plorg_config::kAutoVolumeSync, plorg_config::kDefaultAutoVolumeSync);
    BOOL autoRestartAfterSync = plorg_config::getConfigBool(plorg_config::kAutoRestartAfterVolumeSync, plorg_config::kDefaultAutoRestartAfterVolumeSync);
    BOOL volumeSelfHeal = plorg_config::getConfigBool(plorg_config::kVolumeSelfHeal, plorg_config::kDefaultVolumeSelfHeal);
    NSString *format = plorg_config::getConfigString(plorg_config::kNodeFormat, plorg_config::kDefaultNodeFormat);

    self.singleClickActivateCheckbox.state = singleClick ? NSControlStateValueOn : NSControlStateValueOff;
    self.doubleClickPlayCheckbox.state = doubleClickPlay ? NSControlStateValueOn : NSControlStateValueOff;
    self.autoRevealPlayingCheckbox.state = autoReveal ? NSControlStateValueOn : NSControlStateValueOff;
    self.showIconsCheckbox.state = showIcons ? NSControlStateValueOn : NSControlStateValueOff;
    self.showTreeLinesCheckbox.state = showTreeLines ? NSControlStateValueOn : NSControlStateValueOff;
    self.transparentBackgroundCheckbox.state = transparentBackground ? NSControlStateValueOn : NSControlStateValueOff;
    self.pathEncodedNamesCheckbox.state = pathEncodedNames ? NSControlStateValueOn : NSControlStateValueOff;
    self.checkCorruptedOnStartupCheckbox.state = checkCorruptedOnStartup ? NSControlStateValueOn : NSControlStateValueOff;
    self.autoVolumeSyncCheckbox.state = autoVolumeSync ? NSControlStateValueOn : NSControlStateValueOff;
    self.autoRestartAfterSyncCheckbox.state = autoRestartAfterSync ? NSControlStateValueOn : NSControlStateValueOff;
    self.volumeSelfHealCheckbox.state = volumeSelfHeal ? NSControlStateValueOn : NSControlStateValueOff;
    self.nodeFormatField.stringValue = format ?: @"%node_name%";

    self.mirrorEnabledCheckbox.state = plorg_config::mirrorEnabled() ? NSControlStateValueOn : NSControlStateValueOff;
    self.mirrorSubfolderField.stringValue = plorg_config::getConfigString(plorg_config::kMirrorSubfolder, "");
    self.mirrorShareFolderField.stringValue = plorg_config::getConfigString(plorg_config::kMirrorShareFolder, "");
    if (self.mirrorEnabledCheckbox.state == NSControlStateValueOn) {
        [self rebuildMirrorVolumePopup];
        [self updateMirrorStatus];
    }

    auto stateFor = [](bool on) { return on ? NSControlStateValueOn : NSControlStateValueOff; };
    self.traktorEnabledCheckbox.state = stateFor(plorg_config::getConfigBool(
        plorg_config::kTraktorEnabled, plorg_config::kDefaultTraktorEnabled));
    self.traktorWriteCheckbox.state = stateFor(plorg_config::getConfigBool(
        plorg_config::kTraktorWrite, plorg_config::kDefaultTraktorWrite));
    self.traktorSuggestCheckbox.state = stateFor(plorg_config::getConfigBool(
        plorg_config::kTraktorSuggest, plorg_config::kDefaultTraktorSuggest));
    self.traktorCollectionField.stringValue = plorg_config::getConfigString(plorg_config::kTraktorCollection, "");
    self.traktorStatusLabel.stringValue = [PlorgLinkService shared].statusText;
    [self loadLinkPaths];
    [self relayout];
}

- (void)saveSettings {
    plorg_config::setConfigBool(plorg_config::kSingleClickActivate,
                                self.singleClickActivateCheckbox.state == NSControlStateValueOn);
    plorg_config::setConfigBool(plorg_config::kDoubleClickPlay,
                                self.doubleClickPlayCheckbox.state == NSControlStateValueOn);
    plorg_config::setConfigBool(plorg_config::kAutoRevealPlaying,
                                self.autoRevealPlayingCheckbox.state == NSControlStateValueOn);
    plorg_config::setConfigBool(plorg_config::kShowIcons,
                                self.showIconsCheckbox.state == NSControlStateValueOn);
    plorg_config::setConfigBool(plorg_config::kShowTreeLines,
                                self.showTreeLinesCheckbox.state == NSControlStateValueOn);
    plorg_config::setConfigBool(plorg_config::kTransparentBackground,
                                self.transparentBackgroundCheckbox.state == NSControlStateValueOn);
    plorg_config::setConfigBool(plorg_config::kCheckCorruptedOnStartup,
                                self.checkCorruptedOnStartupCheckbox.state == NSControlStateValueOn);
    plorg_config::setConfigBool(plorg_config::kAutoVolumeSync,
                                self.autoVolumeSyncCheckbox.state == NSControlStateValueOn);
    plorg_config::setConfigBool(plorg_config::kAutoRestartAfterVolumeSync,
                                self.autoRestartAfterSyncCheckbox.state == NSControlStateValueOn);
    plorg_config::setConfigBool(plorg_config::kVolumeSelfHeal,
                                self.volumeSelfHealCheckbox.state == NSControlStateValueOn);

    NSString *format = self.nodeFormatField.stringValue;
    if (format.length > 0) {
        plorg_config::setConfigString(plorg_config::kNodeFormat, format);
        [TreeModel shared].nodeFormat = format;
    }

    // Notify that settings changed
    [[NSNotificationCenter defaultCenter] postNotificationName:@"PlorgSettingsChanged" object:nil];
}

- (void)settingsChanged:(id)sender {
    [self saveSettings];
}

// The Adding files, Mirror SSD and Traktor settings (the checkboxes too) are
// setup, not taste: reset leaves them alone.
- (void)resetToDefaults:(id)sender {
    auto stateFor = [](bool defaultValue) {
        return defaultValue ? NSControlStateValueOn : NSControlStateValueOff;
    };
    self.singleClickActivateCheckbox.state = stateFor(plorg_config::kDefaultSingleClickActivate);
    self.doubleClickPlayCheckbox.state = stateFor(plorg_config::kDefaultDoubleClickPlay);
    self.autoRevealPlayingCheckbox.state = stateFor(plorg_config::kDefaultAutoRevealPlaying);
    self.showIconsCheckbox.state = stateFor(plorg_config::kDefaultShowIcons);
    self.showTreeLinesCheckbox.state = stateFor(plorg_config::kDefaultShowTreeLines);
    self.transparentBackgroundCheckbox.state = stateFor(plorg_config::kDefaultTransparentBackground);
    self.checkCorruptedOnStartupCheckbox.state = stateFor(plorg_config::kDefaultCheckCorruptedOnStartup);
    self.autoVolumeSyncCheckbox.state = stateFor(plorg_config::kDefaultAutoVolumeSync);
    self.autoRestartAfterSyncCheckbox.state = stateFor(plorg_config::kDefaultAutoRestartAfterVolumeSync);
    self.volumeSelfHealCheckbox.state = stateFor(plorg_config::kDefaultVolumeSelfHeal);
    self.nodeFormatField.stringValue = @(plorg_config::kDefaultNodeFormat);
    [self saveSettings];

    // Handle path encoding separately (triggers migration if changing)
    if (self.pathEncodedNamesCheckbox.state == NSControlStateValueOn) {
        self.pathEncodedNamesCheckbox.state = NSControlStateValueOff;
        [self pathEncodedNamesChanged:self.pathEncodedNamesCheckbox];
    }
}

- (void)checkCorruptedNow:(id)sender {
    // Post notification for PlaylistOrganizerController to handle
    [[NSNotificationCenter defaultCenter] postNotificationName:@"PlorgCheckCorruptedPlaylists" object:nil];
}

- (void)pathEncodedNamesChanged:(id)sender {
    BOOL newState = (self.pathEncodedNamesCheckbox.state == NSControlStateValueOn);
    BOOL currentState = plorg_config::getConfigBool(plorg_config::kPathEncodedNames,
                                                     plorg_config::kDefaultPathEncodedNames);
    if (newState == currentState) return;

    TreeModel *model = [TreeModel shared];

    if (newState) {
        // Migrating ON: rename playlists to encoded names, then set config
        [model migrateToPathEncodedNames];
        plorg_config::setConfigBool(plorg_config::kPathEncodedNames, true);
        FB2K_console_formatter() << "[Plorg] Path-encoded names enabled";
    } else {
        // Migrating OFF: check for collisions first
        NSInteger collisions = [model countPathEncodingCollisions];
        if (collisions > 0) {
            NSAlert *alert = [[NSAlert alloc] init];
            alert.messageText = @"Name collisions detected";
            alert.informativeText = [NSString stringWithFormat:
                @"%ld playlists share the same name across different folders. "
                @"Disabling path encoding will add suffixes to resolve conflicts.",
                (long)collisions];
            [alert addButtonWithTitle:@"Proceed"];
            [alert addButtonWithTitle:@"Cancel"];

            if ([alert runModal] != NSAlertFirstButtonReturn) {
                // User cancelled - revert checkbox
                self.pathEncodedNamesCheckbox.state = NSControlStateValueOn;
                return;
            }
        }

        // Rename playlists back to leaf names, then set config
        [model migrateFromPathEncodedNames];
        plorg_config::setConfigBool(plorg_config::kPathEncodedNames, false);
        [model saveToConfig];  // Save any name changes from collision resolution
        FB2K_console_formatter() << "[Plorg] Path-encoded names disabled";
    }

    // Notify that settings changed
    [[NSNotificationCenter defaultCenter] postNotificationName:@"PlorgSettingsChanged" object:nil];
}

#pragma mark - Mirror SSD

- (BOOL)mirrorShown {
    return self.mirrorEnabledCheckbox.state == NSControlStateValueOn;
}

// Ends a field's edit so the typed text commits through the field's own
// action (sendsActionOnEndEditing). Only while a field editor is active, so
// keyboard focus on a checkbox or button stays where it is.
- (void)commitPendingEdit {
    NSWindow *window = self.view.window;
    if ([window.firstResponder isKindOfClass:[NSText class]]) [window makeFirstResponder:nil];
}

// Playlist links take the share folder and the SSD from here too.
- (void)mirrorSettingsChanged {
    [[PlorgMirrorStatusService shared] settingsChanged];
    [[PlorgLinkService shared] settingsChanged];
}

- (void)mirrorEnabledChanged:(id)sender {
    // A half-typed folder commits before its row hides.
    [self commitPendingEdit];
    const BOOL on = [self mirrorShown];
    plorg_config::setConfigInt(plorg_config::kMirrorEnabled, on ? 1 : 0);
    [self mirrorSettingsChanged];
    if (on) {
        [self rebuildMirrorVolumePopup];
        [self updateMirrorStatus];
    }
    [self relayout];
}

- (void)rebuildMirrorVolumePopup {
    NSString *savedUUID = [plorg_config::getConfigString(plorg_config::kMirrorVolumeUUID, "") uppercaseString] ?: @"";
    NSString *savedName = plorg_config::getConfigString(plorg_config::kMirrorVolumeName, "") ?: @"";

    NSMenu *menu = self.mirrorVolumePopup.menu;
    [menu removeAllItems];

    NSMenuItem *noneItem = [[NSMenuItem alloc] initWithTitle:@"None" action:nil keyEquivalent:@""];
    noneItem.representedObject = @{};
    [menu addItem:noneItem];
    NSMenuItem *selected = noneItem;

    for (NSDictionary<NSString *, NSString *> *volume in [PlorgMirrorStatusService connectedLocalVolumes]) {
        NSString *title = [NSString stringWithFormat:@"%@ (%@)",
                           volume[PlorgMirrorVolumeNameKey], volume[PlorgMirrorVolumeMountPathKey]];
        NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:title action:nil keyEquivalent:@""];
        item.representedObject = volume;
        [menu addItem:item];
        if (savedUUID.length > 0 && [volume[PlorgMirrorVolumeUUIDKey] isEqualToString:savedUUID]) {
            selected = item;
        }
    }

    if (savedUUID.length > 0 && selected == noneItem) {
        NSString *title = [NSString stringWithFormat:@"%@ (not connected)",
                           savedName.length > 0 ? savedName : savedUUID];
        NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:title action:nil keyEquivalent:@""];
        item.representedObject = @{ PlorgMirrorVolumeUUIDKey: savedUUID, PlorgMirrorVolumeNameKey: savedName };
        [menu addItem:item];
        selected = item;
    }
    [self.mirrorVolumePopup selectItem:selected];

    // Choose... needs a mounted SSD: not "None", not "(not connected)".
    NSDictionary *volume = selected.representedObject;
    self.mirrorChooseButton.enabled = [volume isKindOfClass:[NSDictionary class]] &&
                                      [volume[PlorgMirrorVolumeMountPathKey] length] > 0;
}

- (void)updateMirrorStatus {
    if (![self mirrorShown]) return;  // hidden: skip counting every playlist track
    self.mirrorStatusLabel.stringValue = [PlorgMirrorStatusService shared].statusText;
    NSString *count = [NSNumberFormatter localizedStringFromNumber:@(PlorgMirrorCountPlaylistTracksUnderShare())
                                                       numberStyle:NSNumberFormatterDecimalStyle];
    self.mirrorCountLabel.stringValue = [NSString stringWithFormat:@"%@ playlist tracks under the share folder", count];
    [self relayout];  // the status line can wrap to more lines
}

- (void)mirrorStatusChanged:(NSNotification *)note {
    [self updateLinkPathsStatus];     // mounts and unmounts arrive here too
    if (![self mirrorShown]) return;  // rebuilt when ticked
    // Connects and disconnects arrive here too: the popup lists mounted disks.
    if (!self.mirrorVolumePopup.menu.highlightedItem) [self rebuildMirrorVolumePopup];
    [self updateMirrorStatus];
}

- (void)mirrorVolumeChanged:(id)sender {
    NSDictionary<NSString *, NSString *> *volume = self.mirrorVolumePopup.selectedItem.representedObject;
    NSString *uuid = [volume isKindOfClass:[NSDictionary class]] ? (volume[PlorgMirrorVolumeUUIDKey] ?: @"") : @"";
    NSString *name = [volume isKindOfClass:[NSDictionary class]] ? (volume[PlorgMirrorVolumeNameKey] ?: @"") : @"";
    NSString *current = [plorg_config::getConfigString(plorg_config::kMirrorVolumeUUID, "") uppercaseString] ?: @"";
    if ([uuid isEqualToString:current]) return;
    plorg_config::setConfigString(plorg_config::kMirrorVolumeUUID, uuid);
    plorg_config::setConfigString(plorg_config::kMirrorVolumeName, name);
    [self mirrorSettingsChanged];
    [self rebuildMirrorVolumePopup];
    // A Choose... refusal named the previous SSD.
    [self restoreHint:self.mirrorSubfolderHint text:kMirrorSubfolderHintText];
}

// Red hint, announced to VoiceOver, page re-framed for its height.
- (void)refuse:(NSString *)text hint:(NSTextField *)hint {
    NSBeep();
    hint.stringValue = text;
    hint.textColor = [NSColor systemRedColor];
    id element = self.view.window ?: NSApp;
    NSAccessibilityPostNotificationWithUserInfo(element, NSAccessibilityAnnouncementRequestedNotification, @{
        NSAccessibilityAnnouncementKey: text,
        NSAccessibilityPriorityKey: @(NSAccessibilityPriorityHigh),
    });
    [self relayout];
}

- (void)restoreHint:(NSTextField *)hint text:(NSString *)text {
    if ([hint.stringValue isEqualToString:text]) return;
    hint.stringValue = text;
    styleHint(hint);
    [self relayout];
}

- (void)mirrorSubfolderChanged:(id)sender {
    NSString *saved = plorg_config::getConfigString(plorg_config::kMirrorSubfolder, "");
    NSString *value = [PlorgMirrorStatusService normalizedSubfolderSetting:self.mirrorSubfolderField.stringValue ?: @""];
    if (!value) {
        self.mirrorSubfolderField.stringValue = saved;
        [self refuse:@"Refused: the folder on the SSD takes no \"..\" and no leading \"/\"."
                hint:self.mirrorSubfolderHint];
        return;
    }
    [self restoreHint:self.mirrorSubfolderHint text:kMirrorSubfolderHintText];
    self.mirrorSubfolderField.stringValue = value;
    if ([value isEqualToString:saved]) return;
    plorg_config::setConfigString(plorg_config::kMirrorSubfolder, value);
    [self mirrorSettingsChanged];
}

// Folder picker for "Folder on the SSD". Opens on the selected SSD at the
// current folder (or its nearest existing parent); stores the result
// relative to the SSD, as typing does.
- (void)mirrorChooseSubfolder:(id)sender {
    // A typed folder commits first, so it cannot overwrite the choice later.
    [self commitPendingEdit];

    NSDictionary<NSString *, NSString *> *volume = self.mirrorVolumePopup.selectedItem.representedObject;
    if (![volume isKindOfClass:[NSDictionary class]]) return;
    NSString *mount = volume[PlorgMirrorVolumeMountPathKey];
    NSString *uuid = volume[PlorgMirrorVolumeUUIDKey];
    NSString *name = volume[PlorgMirrorVolumeNameKey].length > 0 ? volume[PlorgMirrorVolumeNameKey] : mount.lastPathComponent;
    if (mount.length == 0 || uuid.length == 0) {
        NSBeep();
        return;
    }

    NSString *start = mount;
    NSString *sub = [PlorgMirrorStatusService normalizedSubfolderSetting:
                     plorg_config::getConfigString(plorg_config::kMirrorSubfolder, "")];
    if (sub.length > 0) {
        NSFileManager *fm = [NSFileManager defaultManager];
        for (NSString *candidate = [mount stringByAppendingPathComponent:sub];
             candidate.length > mount.length;
             candidate = candidate.stringByDeletingLastPathComponent) {
            BOOL isDirectory = NO;
            if ([fm fileExistsAtPath:candidate isDirectory:&isDirectory] && isDirectory) {
                start = candidate;
                break;
            }
        }
    }

    NSOpenPanel *panel = [NSOpenPanel openPanel];
    panel.canChooseFiles = NO;
    panel.canChooseDirectories = YES;
    panel.canCreateDirectories = NO;
    panel.allowsMultipleSelection = NO;
    panel.prompt = @"Choose";
    panel.message = [NSString stringWithFormat:
                     @"Choose the folder on %@ that holds the same files as the share folder.", name];
    panel.directoryURL = [NSURL fileURLWithPath:start isDirectory:YES];

    __weak OrganizerPreferencesController *weakSelf = self;
    void (^completion)(NSModalResponse) = ^(NSModalResponse response) {
        if (response != NSModalResponseOK || !panel.URL) return;
        [weakSelf applyChosenSubfolder:panel.URL volumeUUID:uuid name:name];
    };
    if (self.view.window) {
        [panel beginSheetModalForWindow:self.view.window completionHandler:completion];
    } else {
        completion([panel runModal]);
    }
}

- (void)applyChosenSubfolder:(NSURL *)url volumeUUID:(NSString *)uuid name:(NSString *)name {
    [self commitPendingEdit];
    // The SSD may have been unplugged, or remounted elsewhere, meanwhile.
    NSDictionary<NSString *, NSString *> *volume = nil;
    for (NSDictionary<NSString *, NSString *> *candidate in [PlorgMirrorStatusService connectedLocalVolumes]) {
        if ([candidate[PlorgMirrorVolumeUUIDKey] isEqualToString:uuid]) {
            volume = candidate;
            break;
        }
    }
    if (!volume) {
        [self refuse:[NSString stringWithFormat:@"%@ is not connected.", name] hint:self.mirrorSubfolderHint];
        return;
    }
    NSString *mount = volume[PlorgMirrorVolumeMountPathKey];
    NSString *displayName = volume[PlorgMirrorVolumeNameKey].length > 0 ? volume[PlorgMirrorVolumeNameKey] : name;
    NSString *wrongDisk = [NSString stringWithFormat:@"Choose a folder on %@.", displayName];

    // Resolved, so a link on the SSD that points elsewhere is refused and the
    // stored folder is the real one the scan opens.
    NSString *chosen = url.URLByResolvingSymlinksInPath.path;
    const std::string chosenKey = comparablePath(chosen);
    const std::string mountKey = comparablePath(mount);
    if (chosenKey.empty() || mountKey.empty() || !plorg_mirror::pathIsAtOrBelow(chosenKey, mountKey)) {
        [self refuse:wrongDisk hint:self.mirrorSubfolderHint];
        return;
    }

    // Strip the mount by component count; the rest keeps the spelling the
    // panel returned (NFC or NFD as on the disk).
    NSArray<NSString *> *chosenParts = pathParts(chosen);
    NSArray<NSString *> *mountParts = pathParts(mount);
    NSString *relative = @"";
    if (chosenParts.count > mountParts.count) {
        relative = [NSString pathWithComponents:[chosenParts subarrayWithRange:
                    NSMakeRange(mountParts.count, chosenParts.count - mountParts.count)]];
    }
    NSString *value = [PlorgMirrorStatusService normalizedSubfolderSetting:relative];
    if (!value) {
        [self refuse:wrongDisk hint:self.mirrorSubfolderHint];
        return;
    }

    [self restoreHint:self.mirrorSubfolderHint text:kMirrorSubfolderHintText];
    self.mirrorSubfolderField.stringValue = value;
    NSString *saved = plorg_config::getConfigString(plorg_config::kMirrorSubfolder, "");
    if ([value isEqualToString:saved]) return;
    plorg_config::setConfigString(plorg_config::kMirrorSubfolder, value);
    [self mirrorSettingsChanged];
}

- (void)mirrorShareFolderChanged:(id)sender {
    NSString *saved = plorg_config::getConfigString(plorg_config::kMirrorShareFolder, "");
    NSString *value = [self.mirrorShareFolderField.stringValue ?: @""
                       stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (![PlorgMirrorStatusService isValidShareFolderSetting:value]) {
        self.mirrorShareFolderField.stringValue = saved;
        [self refuse:@"Refused: the share folder must be absolute or start with ~/."
                hint:self.mirrorShareFolderHint];
        return;
    }
    [self restoreHint:self.mirrorShareFolderHint text:kMirrorShareFolderHintText];
    self.mirrorShareFolderField.stringValue = value;
    if ([value isEqualToString:saved]) return;
    plorg_config::setConfigString(plorg_config::kMirrorShareFolder, value);
    [self mirrorSettingsChanged];
}

- (void)mirrorRescanNow:(id)sender {
    [[PlorgMirrorStatusService shared] rescanNow];
    [self updateMirrorStatus];
}

#pragma mark - Adding files

static NSString *stringFromUTF8(const std::string &s) {
    return [[NSString alloc] initWithBytes:s.data() length:s.size() encoding:NSUTF8StringEncoding] ?: @"";
}

// The card from the stored settings. The folder field keeps a half-typed value while it is being edited.
- (void)loadLinkPaths {
    auto stateFor = [](bool on) { return on ? NSControlStateValueOn : NSControlStateValueOff; };
    self.linkPathsEnabledCheckbox.state = stateFor(jl_link_paths::isEnabled(PlorgLinkPathsPrefix));
    self.linkPathsSyncCheckbox.state = stateFor(jl_link_paths::ownSync(PlorgLinkPathsPrefix));
    if (self.linkPathsFolderField.currentEditor == nil) {
        self.linkPathsFolderField.stringValue = stringFromUTF8(jl_link_paths::sharedFolder());
    }
    [self updateLinkPathsStatus];
}

- (void)updateLinkPathsStatus {
    NSString *status = jl_link_paths::statusText(jl_link_paths::linkTarget(jl_link_paths::sharedFolder()));
    if ([status isEqualToString:self.linkPathsStatusLabel.stringValue]) return;
    self.linkPathsStatusLabel.stringValue = status;
    [self relayout];  // it can wrap to more lines
}

- (void)linkPathsChanged:(NSNotification *)note {
    [self loadLinkPaths];
}

- (void)linkPathsEnabledChanged:(id)sender {
    jl_link_paths::setEnabled(PlorgLinkPathsPrefix, self.linkPathsEnabledCheckbox.state == NSControlStateValueOn);
}

- (void)linkPathsSyncChanged:(id)sender {
    jl_link_paths::setSync(PlorgLinkPathsPrefix, self.linkPathsSyncCheckbox.state == NSControlStateValueOn);
}

// Stored normalized (~ expanded); a relative path or ~user is refused rather than stored as "not set".
- (void)linkPathsFolderChanged:(id)sender {
    NSString *home = NSHomeDirectory();
    const std::string typed = self.linkPathsFolderField.stringValue.UTF8String ?: "";
    const std::string normalized = jl_link_paths::normalizeFolderSetting(typed, home.UTF8String ?: "");
    const std::string saved = jl_link_paths::sharedFolder();
    NSString *trimmed = [self.linkPathsFolderField.stringValue ?: @""
                         stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (normalized.empty() && trimmed.length > 0) {
        self.linkPathsFolderField.stringValue = stringFromUTF8(saved);
        [self refuse:@"Refused: the link folder must be absolute or start with ~/." hint:self.linkPathsFolderHint];
        return;
    }
    [self restoreHint:self.linkPathsFolderHint text:kLinkFolderHintText];
    self.linkPathsFolderField.stringValue = stringFromUTF8(normalized);
    if (normalized == saved) return;
    jl_link_paths::setFolder(normalized);  // posts the notification, which updates the status
}

#pragma mark - Traktor

- (BOOL)traktorShown {
    return self.traktorEnabledCheckbox.state == NSControlStateValueOn;
}

- (void)traktorSettingsChanged {
    PlorgLinkService *service = [PlorgLinkService shared];
    [service settingsChanged];
    if ([self traktorShown]) [service refreshStatus];
    [self relayout];
}

- (void)linksChanged:(NSNotification *)note {
    NSString *status = [PlorgLinkService shared].statusText;
    if ([status isEqualToString:self.traktorStatusLabel.stringValue]) return;
    self.traktorStatusLabel.stringValue = status;
    if ([self traktorShown]) [self relayout];  // it can wrap to more lines
}

- (void)traktorEnabledChanged:(id)sender {
    // A half-typed path commits before its row hides.
    [self commitPendingEdit];
    plorg_config::setConfigBool(plorg_config::kTraktorEnabled, [self traktorShown]);
    [self traktorSettingsChanged];
}

- (void)traktorWriteChanged:(id)sender {
    plorg_config::setConfigBool(plorg_config::kTraktorWrite,
                                self.traktorWriteCheckbox.state == NSControlStateValueOn);
    [self traktorSettingsChanged];
}

- (void)traktorSuggestChanged:(id)sender {
    plorg_config::setConfigBool(plorg_config::kTraktorSuggest,
                                self.traktorSuggestCheckbox.state == NSControlStateValueOn);
    [self traktorSettingsChanged];
}

- (void)traktorCollectionChanged:(id)sender {
    NSString *saved = plorg_config::getConfigString(plorg_config::kTraktorCollection, "");
    NSString *value = [self.traktorCollectionField.stringValue ?: @""
                       stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    // The same rule: an absolute path, "~/", or empty.
    if (![PlorgMirrorStatusService isValidShareFolderSetting:value]) {
        self.traktorCollectionField.stringValue = saved;
        [self refuse:@"Refused: the collection must be absolute or start with ~/."
                hint:self.traktorCollectionHint];
        return;
    }
    [self restoreHint:self.traktorCollectionHint text:kTraktorCollectionHintText];
    self.traktorCollectionField.stringValue = value;
    if ([value isEqualToString:saved]) return;
    plorg_config::setConfigString(plorg_config::kTraktorCollection, value);
    [self traktorSettingsChanged];
}

- (void)traktorChooseCollection:(id)sender {
    // A typed path commits first, so it cannot overwrite the choice later.
    [self commitPendingEdit];
    NSWindow *window = self.view.window;
    if (!window) return;
    NSOpenPanel *panel = [NSOpenPanel openPanel];
    if (UTType *nml = [UTType typeWithFilenameExtension:@"nml"]) panel.allowedContentTypes = @[nml];
    panel.prompt = @"Choose";
    panel.message = @"Choose Traktor's collection.nml.";
    NSString *current = plorg_config::getConfigString(plorg_config::kTraktorCollection, "").stringByExpandingTildeInPath;
    if (current.length > 0) {
        panel.directoryURL = [NSURL fileURLWithPath:current.stringByDeletingLastPathComponent isDirectory:YES];
    }
    __weak OrganizerPreferencesController *weakSelf = self;
    [panel beginSheetModalForWindow:window completionHandler:^(NSModalResponse response) {
        if (response != NSModalResponseOK || !panel.URL) return;
        weakSelf.traktorCollectionField.stringValue = panel.URL.path.stringByAbbreviatingWithTildeInPath;
        [weakSelf traktorCollectionChanged:nil];
    }];
}

- (void)traktorEditFolders:(id)sender {
    [self commitPendingEdit];
    if (self.view.window) [PlorgLinkFoldersController presentIn:self.view.window];
}

- (void)showComponentInfo:(NSButton *)sender {
    JLShowComponentInfo(sender, JLComponentInfoRows());
}

@end
