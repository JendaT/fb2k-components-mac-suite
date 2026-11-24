//
//  OrganizerPreferencesController.mm
//  foo_plorg_mac
//

#import "OrganizerPreferencesController.h"
#import "../Core/TreeModel.h"
#import "../Core/ConfigHelper.h"
#import "../Core/MirrorStatusService.h"
#import "../../../../shared/PreferencesCommon.h"
#include "../Integration/ComponentInfo.h"
#include "../Integration/MirrorStatusField.h"

// Flipped document view: the page scrolls from the top.
@interface PlorgPreferencesFlippedView : NSView
@end

@implementation PlorgPreferencesFlippedView
- (BOOL)isFlipped { return YES; }
@end

static NSString * const kMirrorSubfolderHintText = @"Folder on the SSD: relative, e.g. music.hq. Empty = whole disk.";
static NSString * const kMirrorShareFolderHintText = @"Share folder: the folder foobar2000's paths start with (the link).";

@interface OrganizerPreferencesController ()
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
@property (nonatomic, strong) NSPopUpButton *mirrorVolumePopup;
@property (nonatomic, strong) NSTextField *mirrorSubfolderField;
@property (nonatomic, strong) NSTextField *mirrorSubfolderHint;
@property (nonatomic, strong) NSTextField *mirrorShareFolderField;
@property (nonatomic, strong) NSTextField *mirrorShareFolderHint;
@property (nonatomic, strong) NSTextField *mirrorStatusLabel;
@property (nonatomic, strong) NSTextField *mirrorCountLabel;
@end

@implementation OrganizerPreferencesController

- (instancetype)init {
    self = [super initWithNibName:nil bundle:nil];
    return self;
}

- (void)loadView {
    // IMPORTANT: macOS coordinate system has y=0 at BOTTOM, not top.
    // Using manual frame positioning with y counting down will align content to bottom.
    // Solution: Use Auto Layout with constraints pinned to TOP of container.

    // The page is taller than the host's 400x555 box: build it in a flipped
    // document view sized to its content, inside a scroll view.
    NSView *container = [[PlorgPreferencesFlippedView alloc] initWithFrame:NSMakeRect(0, 0, 400, 555)];
    container.autoresizingMask = 0;

    CGFloat leftMargin = 20;
    __block CGFloat currentY = 20;  // Start from top with padding
    CGFloat rowHeight = 22;
    CGFloat sectionGap = 12;

    // Helper to add a view and advance Y (top-down layout)
    void (^addRow)(NSView *, CGFloat) = ^(NSView *view, CGFloat height) {
        view.translatesAutoresizingMaskIntoConstraints = NO;
        [container addSubview:view];
        [NSLayoutConstraint activateConstraints:@[
            [view.topAnchor constraintEqualToAnchor:container.topAnchor constant:currentY],
            [view.leadingAnchor constraintEqualToAnchor:container.leadingAnchor constant:leftMargin],
            [view.trailingAnchor constraintLessThanOrEqualToAnchor:container.trailingAnchor constant:-leftMargin],
        ]];
        currentY += height;
    };

    void (^addIndentedRow)(NSView *, CGFloat) = ^(NSView *view, CGFloat height) {
        view.translatesAutoresizingMaskIntoConstraints = NO;
        [container addSubview:view];
        [NSLayoutConstraint activateConstraints:@[
            [view.topAnchor constraintEqualToAnchor:container.topAnchor constant:currentY],
            [view.leadingAnchor constraintEqualToAnchor:container.leadingAnchor constant:leftMargin + 10],
            [view.trailingAnchor constraintLessThanOrEqualToAnchor:container.trailingAnchor constant:-leftMargin],
        ]];
        currentY += height;
    };

    // Title (non-bold, matches foobar2000 style)
    NSTextField *title = JLCreatePreferencesTitle(@"Playlist Organizer Settings");
    addRow(title, 28);
    JLAddPreferencesInfoButton(container, title, self, @selector(showComponentInfo:));

    // Behavior section
    NSTextField *behaviorLabel = [NSTextField labelWithString:@"Behavior:"];
    behaviorLabel.font = [NSFont systemFontOfSize:11 weight:NSFontWeightMedium];
    behaviorLabel.textColor = [NSColor secondaryLabelColor];
    addRow(behaviorLabel, rowHeight);

    // Single click activate
    self.singleClickActivateCheckbox = [NSButton checkboxWithTitle:@"Activate playlist on single click"
                                                            target:self
                                                            action:@selector(settingsChanged:)];
    addIndentedRow(self.singleClickActivateCheckbox, rowHeight);

    // Double click play
    self.doubleClickPlayCheckbox = [NSButton checkboxWithTitle:@"Play next track on double-click"
                                                        target:self
                                                        action:@selector(settingsChanged:)];
    addIndentedRow(self.doubleClickPlayCheckbox, rowHeight);

    // Auto reveal playing
    self.autoRevealPlayingCheckbox = [NSButton checkboxWithTitle:@"Auto-reveal currently playing playlist"
                                                          target:self
                                                          action:@selector(settingsChanged:)];
    addIndentedRow(self.autoRevealPlayingCheckbox, rowHeight);

    // Path-encoded names
    self.pathEncodedNamesCheckbox = [NSButton checkboxWithTitle:@"Encode folder path in playlist names"
                                                         target:self
                                                         action:@selector(pathEncodedNamesChanged:)];
    addIndentedRow(self.pathEncodedNamesCheckbox, rowHeight);

    // Path encoding hint
    NSTextField *pathHint = [NSTextField labelWithString:@"e.g., \"Rock \u00BB 80s \u00BB My Playlist\" in foobar2000"];
    pathHint.font = [NSFont systemFontOfSize:10];
    pathHint.textColor = [NSColor tertiaryLabelColor];
    addIndentedRow(pathHint, rowHeight + sectionGap);

    // Appearance section
    NSTextField *appearanceLabel = [NSTextField labelWithString:@"Appearance:"];
    appearanceLabel.font = [NSFont systemFontOfSize:11 weight:NSFontWeightMedium];
    appearanceLabel.textColor = [NSColor secondaryLabelColor];
    addRow(appearanceLabel, rowHeight);

    // Show icons
    self.showIconsCheckbox = [NSButton checkboxWithTitle:@"Show folder/playlist icons"
                                                  target:self
                                                  action:@selector(settingsChanged:)];
    addIndentedRow(self.showIconsCheckbox, rowHeight);

    // Show tree lines
    self.showTreeLinesCheckbox = [NSButton checkboxWithTitle:@"Show tree connection lines (best for 1 nesting level)"
                                                      target:self
                                                      action:@selector(settingsChanged:)];
    addIndentedRow(self.showTreeLinesCheckbox, rowHeight);

    // Transparent background
    self.transparentBackgroundCheckbox = [NSButton checkboxWithTitle:@"Transparent background (glass effect) - requires restart"
                                                              target:self
                                                              action:@selector(settingsChanged:)];
    addIndentedRow(self.transparentBackgroundCheckbox, rowHeight + 8);

    // Node format label
    NSTextField *formatLabel = [NSTextField labelWithString:@"Node format:"];
    addIndentedRow(formatLabel, rowHeight);

    // Node format field
    self.nodeFormatField = [[NSTextField alloc] init];
    self.nodeFormatField.placeholderString = @"%node_name%";
    self.nodeFormatField.target = self;
    self.nodeFormatField.action = @selector(settingsChanged:);
    self.nodeFormatField.cell.sendsActionOnEndEditing = YES;
    self.nodeFormatField.translatesAutoresizingMaskIntoConstraints = NO;
    [container addSubview:self.nodeFormatField];
    [NSLayoutConstraint activateConstraints:@[
        [self.nodeFormatField.topAnchor constraintEqualToAnchor:container.topAnchor constant:currentY],
        [self.nodeFormatField.leadingAnchor constraintEqualToAnchor:container.leadingAnchor constant:leftMargin + 10],
        [self.nodeFormatField.widthAnchor constraintEqualToConstant:340],
    ]];
    currentY += 26;

    // Format hint
    NSTextField *formatHint = [NSTextField labelWithString:@"Variables: %node_name%, %is_folder%, %count%"];
    formatHint.font = [NSFont systemFontOfSize:10];
    formatHint.textColor = [NSColor tertiaryLabelColor];
    addIndentedRow(formatHint, rowHeight + sectionGap);

    // Network Volumes section
    currentY += sectionGap;
    NSTextField *networkLabel = [NSTextField labelWithString:@"Network Volumes:"];
    networkLabel.font = [NSFont systemFontOfSize:11 weight:NSFontWeightMedium];
    networkLabel.textColor = [NSColor secondaryLabelColor];
    addRow(networkLabel, rowHeight);

    self.autoVolumeSyncCheckbox = [NSButton checkboxWithTitle:@"Auto-repair volume UUIDs on startup (network drives)"
                                                       target:self
                                                       action:@selector(settingsChanged:)];
    addIndentedRow(self.autoVolumeSyncCheckbox, rowHeight);

    self.autoRestartAfterSyncCheckbox = [NSButton checkboxWithTitle:@"Prompt to restart automatically when repairs are applied"
                                                             target:self
                                                             action:@selector(settingsChanged:)];
    addIndentedRow(self.autoRestartAfterSyncCheckbox, rowHeight);

    self.volumeSelfHealCheckbox = [NSButton checkboxWithTitle:@"Self-register mounted volumes that have no working bookmark"
                                                       target:self
                                                       action:@selector(settingsChanged:)];
    addIndentedRow(self.volumeSelfHealCheckbox, rowHeight);

    NSTextField *volumeSyncHint = [NSTextField labelWithString:@"Fixes playlists when SMB shares remount with a new UUID"];
    volumeSyncHint.font = [NSFont systemFontOfSize:10];
    volumeSyncHint.textColor = [NSColor tertiaryLabelColor];
    addIndentedRow(volumeSyncHint, rowHeight + sectionGap);

    // Diagnostics section
    currentY += sectionGap;
    NSTextField *diagnosticsLabel = [NSTextField labelWithString:@"Diagnostics:"];
    diagnosticsLabel.font = [NSFont systemFontOfSize:11 weight:NSFontWeightMedium];
    diagnosticsLabel.textColor = [NSColor secondaryLabelColor];
    addRow(diagnosticsLabel, rowHeight);

    // Check corrupted on startup
    self.checkCorruptedOnStartupCheckbox = [NSButton checkboxWithTitle:@"Check for corrupted playlists on startup"
                                                                target:self
                                                                action:@selector(settingsChanged:)];
    addIndentedRow(self.checkCorruptedOnStartupCheckbox, rowHeight);

    // Check now button
    self.checkCorruptedNowButton = [NSButton buttonWithTitle:@"Check Now..."
                                                      target:self
                                                      action:@selector(checkCorruptedNow:)];
    addIndentedRow(self.checkCorruptedNowButton, rowHeight + sectionGap);

    // Mirror SSD section (%plorg_mirror_status%)
    currentY += sectionGap;
    NSTextField *mirrorLabel = [NSTextField labelWithString:@"Mirror SSD:"];
    mirrorLabel.font = [NSFont systemFontOfSize:11 weight:NSFontWeightMedium];
    mirrorLabel.textColor = [NSColor secondaryLabelColor];
    addRow(mirrorLabel, rowHeight);

    const CGFloat labelWidth = 110;
    const CGFloat controlX = leftMargin + 10 + labelWidth + 6;
    const CGFloat controlWidth = 400 - controlX - leftMargin;

    // Label on the left, control at controlX, one row
    void (^addLabeledRow)(NSString *, NSView *, CGFloat) = ^(NSString *text, NSView *control, CGFloat height) {
        NSTextField *label = [NSTextField labelWithString:text];
        label.translatesAutoresizingMaskIntoConstraints = NO;
        control.translatesAutoresizingMaskIntoConstraints = NO;
        [container addSubview:label];
        [container addSubview:control];
        [NSLayoutConstraint activateConstraints:@[
            [control.topAnchor constraintEqualToAnchor:container.topAnchor constant:currentY],
            [control.leadingAnchor constraintEqualToAnchor:container.leadingAnchor constant:controlX],
            [control.widthAnchor constraintEqualToConstant:controlWidth],
            [label.leadingAnchor constraintEqualToAnchor:container.leadingAnchor constant:leftMargin + 10],
            [label.widthAnchor constraintEqualToConstant:labelWidth],
            [label.firstBaselineAnchor constraintEqualToAnchor:control.firstBaselineAnchor],
        ]];
        currentY += height;
    };

    self.mirrorVolumePopup = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:NO];
    self.mirrorVolumePopup.target = self;
    self.mirrorVolumePopup.action = @selector(mirrorVolumeChanged:);
    addLabeledRow(@"SSD:", self.mirrorVolumePopup, 30);

    self.mirrorSubfolderField = [[NSTextField alloc] init];
    self.mirrorSubfolderField.placeholderString = @"whole disk";
    self.mirrorSubfolderField.target = self;
    self.mirrorSubfolderField.action = @selector(mirrorSubfolderChanged:);
    self.mirrorSubfolderField.cell.sendsActionOnEndEditing = YES;
    addLabeledRow(@"Folder on the SSD:", self.mirrorSubfolderField, 24);

    self.mirrorSubfolderHint = [NSTextField labelWithString:kMirrorSubfolderHintText];
    self.mirrorSubfolderHint.font = [NSFont systemFontOfSize:10];
    self.mirrorSubfolderHint.textColor = [NSColor tertiaryLabelColor];
    addIndentedRow(self.mirrorSubfolderHint, rowHeight);

    self.mirrorShareFolderField = [[NSTextField alloc] init];
    self.mirrorShareFolderField.placeholderString = @"~/Music/NAS/music";
    self.mirrorShareFolderField.target = self;
    self.mirrorShareFolderField.action = @selector(mirrorShareFolderChanged:);
    self.mirrorShareFolderField.cell.sendsActionOnEndEditing = YES;
    addLabeledRow(@"Share folder:", self.mirrorShareFolderField, 24);

    self.mirrorShareFolderHint = [NSTextField labelWithString:kMirrorShareFolderHintText];
    self.mirrorShareFolderHint.font = [NSFont systemFontOfSize:10];
    self.mirrorShareFolderHint.textColor = [NSColor tertiaryLabelColor];
    addIndentedRow(self.mirrorShareFolderHint, rowHeight + 4);

    self.mirrorStatusLabel = [NSTextField wrappingLabelWithString:@""];
    self.mirrorStatusLabel.font = [NSFont systemFontOfSize:11];
    self.mirrorStatusLabel.preferredMaxLayoutWidth = 340;
    addIndentedRow(self.mirrorStatusLabel, 32);

    self.mirrorCountLabel = [NSTextField labelWithString:@""];
    self.mirrorCountLabel.font = [NSFont systemFontOfSize:11];
    self.mirrorCountLabel.textColor = [NSColor secondaryLabelColor];
    addIndentedRow(self.mirrorCountLabel, rowHeight);

    NSButton *rescanButton = [NSButton buttonWithTitle:@"Rescan now"
                                                target:self
                                                action:@selector(mirrorRescanNow:)];
    addIndentedRow(rescanButton, rowHeight + 4);

    NSTextField *mirrorFieldHint = [NSTextField labelWithString:@"Title formatting field: %plorg_mirror_status%"];
    mirrorFieldHint.font = [NSFont systemFontOfSize:10];
    mirrorFieldHint.textColor = [NSColor tertiaryLabelColor];
    addIndentedRow(mirrorFieldHint, rowHeight + sectionGap);

    // Reset button
    NSButton *resetButton = [NSButton buttonWithTitle:@"Reset to Defaults"
                                               target:self
                                               action:@selector(resetToDefaults:)];
    addIndentedRow(resetButton, 30);

    container.frame = NSMakeRect(0, 0, 400, currentY + 20);

    NSScrollView *scrollView = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, 0, 400, 555)];
    scrollView.hasVerticalScroller = YES;
    scrollView.hasHorizontalScroller = NO;
    scrollView.autohidesScrollers = YES;
    scrollView.borderType = NSNoBorder;
    scrollView.drawsBackground = NO;
    scrollView.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    scrollView.documentView = container;
    self.view = scrollView;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    [self loadSettings];
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(mirrorStatusChanged:)
                                                 name:PlorgMirrorStatusChangedNotification
                                               object:nil];
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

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

    self.mirrorSubfolderField.stringValue = plorg_config::getConfigString(plorg_config::kMirrorSubfolder, "");
    self.mirrorShareFolderField.stringValue = plorg_config::getConfigString(plorg_config::kMirrorShareFolder, "");
    [self rebuildMirrorVolumePopup];
    [self updateMirrorStatus];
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

// The Mirror SSD settings are setup, not taste: reset leaves them alone.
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
}

- (void)updateMirrorStatus {
    self.mirrorStatusLabel.stringValue = [PlorgMirrorStatusService shared].statusText;
    NSString *count = [NSNumberFormatter localizedStringFromNumber:@(PlorgMirrorCountPlaylistTracksUnderShare())
                                                       numberStyle:NSNumberFormatterDecimalStyle];
    self.mirrorCountLabel.stringValue = [NSString stringWithFormat:@"%@ playlist tracks under the share folder", count];
}

- (void)mirrorStatusChanged:(NSNotification *)note {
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
    [[PlorgMirrorStatusService shared] settingsChanged];
    [self rebuildMirrorVolumePopup];
}

- (void)mirrorSubfolderChanged:(id)sender {
    NSString *saved = plorg_config::getConfigString(plorg_config::kMirrorSubfolder, "");
    NSString *value = [PlorgMirrorStatusService normalizedSubfolderSetting:self.mirrorSubfolderField.stringValue ?: @""];
    if (!value) {
        NSBeep();
        self.mirrorSubfolderHint.stringValue = @"Refused: the folder on the SSD takes no \"..\" and no leading \"/\".";
        self.mirrorSubfolderHint.textColor = [NSColor systemRedColor];
        self.mirrorSubfolderField.stringValue = saved;
        return;
    }
    self.mirrorSubfolderHint.stringValue = kMirrorSubfolderHintText;
    self.mirrorSubfolderHint.textColor = [NSColor tertiaryLabelColor];
    self.mirrorSubfolderField.stringValue = value;
    if ([value isEqualToString:saved]) return;
    plorg_config::setConfigString(plorg_config::kMirrorSubfolder, value);
    [[PlorgMirrorStatusService shared] settingsChanged];
}

- (void)mirrorShareFolderChanged:(id)sender {
    NSString *saved = plorg_config::getConfigString(plorg_config::kMirrorShareFolder, "");
    NSString *value = [self.mirrorShareFolderField.stringValue ?: @""
                       stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (![PlorgMirrorStatusService isValidShareFolderSetting:value]) {
        NSBeep();
        self.mirrorShareFolderHint.stringValue = @"Refused: the share folder must be absolute or start with ~/.";
        self.mirrorShareFolderHint.textColor = [NSColor systemRedColor];
        self.mirrorShareFolderField.stringValue = saved;
        return;
    }
    self.mirrorShareFolderHint.stringValue = kMirrorShareFolderHintText;
    self.mirrorShareFolderHint.textColor = [NSColor tertiaryLabelColor];
    self.mirrorShareFolderField.stringValue = value;
    if ([value isEqualToString:saved]) return;
    plorg_config::setConfigString(plorg_config::kMirrorShareFolder, value);
    [[PlorgMirrorStatusService shared] settingsChanged];
}

- (void)mirrorRescanNow:(id)sender {
    [[PlorgMirrorStatusService shared] rescanNow];
    [self updateMirrorStatus];
}

- (void)showComponentInfo:(NSButton *)sender {
    JLShowComponentInfo(sender, JLComponentInfoRows());
}

@end
