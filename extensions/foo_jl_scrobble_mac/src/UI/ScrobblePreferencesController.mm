//
//  ScrobblePreferencesController.mm
//  foo_scrobble_mac
//
//  Preferences page implementation
//

#import "ScrobblePreferencesController.h"
#import "../Core/ScrobbleConfig.h"
#import "../Core/ScrobbleNotifications.h"
#import "../Core/ScrobbleTrack.h"
#import "../LastFm/LastFmAuth.h"
#import "../Services/ScrobbleAccount.h"
#import "../Services/ScrobbleCache.h"
#import "../Services/ScrobbleService.h"
#import "ScrobbleConnectPrompt.h"
#import "ScrobbleColorUtils.h"
#import "../../../../shared/PreferencesCommon.h"
#include "../Integration/ComponentInfo.h"

@class ScrobbleTrack;

/// One line of the services list
@interface ScrobbleServiceRow : NSObject
@property (nonatomic, strong) ScrobbleAccount *account;
@property (nonatomic, strong) NSButton *checkbox;
@property (nonatomic, strong) NSTextField *status;
@property (nonatomic, strong) NSImageView *picture;  // Hidden unless the service has one
@property (nonatomic, strong) NSButton *button;
@end
@implementation ScrobbleServiceRow
@end

/// One line of the queue table
@interface ScrobbleQueueRow : NSObject
@property (nonatomic, strong) ScrobbleAccount *account;
@property (nonatomic, strong) ScrobbleTrack *track;
@property (nonatomic, readonly) NSString *key;  // Same scrobble after a reload
@end
@implementation ScrobbleQueueRow
- (NSString *)key {
    return [NSString stringWithFormat:@"%@ %@", _account.serviceId, _track.submissionId];
}
@end

/// Top-aligned page inside the scroll view
@interface ScrobblePreferencesPageView : NSView
@end
@implementation ScrobblePreferencesPageView
- (BOOL)isFlipped { return YES; }
@end

@interface ScrobblePreferencesController () <NSTableViewDataSource, NSTableViewDelegate>
@property (nonatomic, copy) NSArray<ScrobbleServiceRow *> *serviceRows;

// Settings checkboxes
@property (nonatomic, strong) NSButton *enableScrobblingCheckbox;
@property (nonatomic, strong) NSButton *enableNowPlayingCheckbox;
@property (nonatomic, strong) NSButton *libraryOnlyCheckbox;
@property (nonatomic, strong) NSButton *dynamicSourcesCheckbox;

// Widget settings
@property (nonatomic, strong) NSPopUpButton *cacheDurationPopup;
@property (nonatomic, strong) NSPopUpButton *displayStylePopup;
@property (nonatomic, strong) NSButton *streakDisplayCheckbox;
@property (nonatomic, strong) NSButton *glassBackgroundCheckbox;
@property (nonatomic, strong) NSColorWell *backgroundColorWell;

// Cache table
@property (nonatomic, strong) NSTableView *cacheTableView;
@property (nonatomic, strong) NSScrollView *cacheScrollView;
@property (nonatomic, strong) NSButton *deleteButton;
@property (nonatomic, strong) NSArray<ScrobbleQueueRow *> *queueRows;
@property (nonatomic, strong) NSDateFormatter *dateFormatter;
@end

@implementation ScrobblePreferencesController

- (instancetype)init {
    self = [super initWithNibName:nil bundle:nil];
    if (self) {
        [[NSNotificationCenter defaultCenter] addObserver:self
                                                 selector:@selector(cacheChanged:)
                                                     name:ScrobbleCacheDidChangeNotification
                                                   object:nil];
        [[NSNotificationCenter defaultCenter] addObserver:self
                                                 selector:@selector(accountChanged:)
                                                     name:ScrobbleAccountDidChangeNotification
                                                   object:nil];
    }
    return self;
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (void)loadView {
    NSView *container = [[ScrobblePreferencesPageView alloc] initWithFrame:NSMakeRect(0, 0, 450, 350)];

    CGFloat leftMargin = 20;
    __block CGFloat currentY = 20;
    CGFloat rowHeight = 24;
    CGFloat sectionGap = 16;

    // Helper to add a view with Auto Layout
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
            [view.leadingAnchor constraintEqualToAnchor:container.leadingAnchor constant:leftMargin + 16],
            [view.trailingAnchor constraintLessThanOrEqualToAnchor:container.trailingAnchor constant:-leftMargin],
        ]];
        currentY += height;
    };

    // ===== Title (non-bold, matches foobar2000 style) =====
    NSTextField *title = JLCreatePreferencesTitle(@"Last.fm Scrobbler");
    addRow(title, 30);
    JLAddPreferencesInfoButton(container, title, self, @selector(showComponentInfo:));

    // ===== Services =====
    NSTextField *servicesLabel = [NSTextField labelWithString:@"Services"];
    servicesLabel.font = [NSFont systemFontOfSize:11 weight:NSFontWeightMedium];
    servicesLabel.textColor = [NSColor secondaryLabelColor];
    addRow(servicesLabel, rowHeight);

    NSMutableArray<ScrobbleServiceRow *> *rows = [NSMutableArray array];
    for (ScrobbleAccount *account in [ScrobbleService shared].accounts) {
        ScrobbleServiceRow *row = [self createRowForAccount:account];
        [rows addObject:row];

        NSStackView *line = [NSStackView stackViewWithViews:@[row.checkbox, row.button, row.picture, row.status]];
        line.spacing = 8;
        [row.checkbox.widthAnchor constraintEqualToConstant:170].active = YES;
        [row.button.widthAnchor constraintEqualToConstant:96].active = YES;
        addIndentedRow(line, 26);
    }
    self.serviceRows = rows;
    currentY += sectionGap;

    // ===== Scrobbling Options =====
    NSTextField *optionsLabel = [NSTextField labelWithString:@"Scrobbling Options"];
    optionsLabel.font = [NSFont systemFontOfSize:11 weight:NSFontWeightMedium];
    optionsLabel.textColor = [NSColor secondaryLabelColor];
    addRow(optionsLabel, rowHeight);

    self.enableScrobblingCheckbox = [NSButton checkboxWithTitle:@"Enable scrobbling"
                                                         target:self
                                                         action:@selector(settingsChanged:)];
    addIndentedRow(self.enableScrobblingCheckbox, rowHeight);

    self.enableNowPlayingCheckbox = [NSButton checkboxWithTitle:@"Send Now Playing notifications"
                                                         target:self
                                                         action:@selector(settingsChanged:)];
    addIndentedRow(self.enableNowPlayingCheckbox, rowHeight);

    self.libraryOnlyCheckbox = [NSButton checkboxWithTitle:@"Only scrobble tracks in Media Library"
                                                    target:self
                                                    action:@selector(settingsChanged:)];
    addIndentedRow(self.libraryOnlyCheckbox, rowHeight);

    self.dynamicSourcesCheckbox = [NSButton checkboxWithTitle:@"Scrobble from dynamic sources (radio, etc.)"
                                                       target:self
                                                       action:@selector(settingsChanged:)];
    addIndentedRow(self.dynamicSourcesCheckbox, rowHeight + sectionGap);

    // ===== Widget Settings =====
    NSTextField *widgetLabel = [NSTextField labelWithString:@"Widget Settings"];
    widgetLabel.font = [NSFont systemFontOfSize:11 weight:NSFontWeightMedium];
    widgetLabel.textColor = [NSColor secondaryLabelColor];
    addRow(widgetLabel, rowHeight);

    // Cache duration row with label and popup
    NSStackView *cacheRow = [[NSStackView alloc] init];
    cacheRow.orientation = NSUserInterfaceLayoutOrientationHorizontal;
    cacheRow.spacing = 8;
    cacheRow.alignment = NSLayoutAttributeCenterY;

    NSTextField *cacheLabel = [NSTextField labelWithString:@"Cache chart data for:"];
    cacheLabel.font = [NSFont systemFontOfSize:11];
    cacheLabel.textColor = [NSColor labelColor];
    [cacheRow addArrangedSubview:cacheLabel];

    self.cacheDurationPopup = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:NO];
    self.cacheDurationPopup.font = [NSFont systemFontOfSize:11];
    [self.cacheDurationPopup addItemsWithTitles:@[
        @"No caching", @"1 minute", @"2 minutes", @"5 minutes", @"10 minutes", @"30 minutes",
        @"1 hour", @"4 hours", @"12 hours", @"1 day", @"2 days", @"7 days", @"30 days", @"180 days"
    ]];
    self.cacheDurationPopup.target = self;
    self.cacheDurationPopup.action = @selector(cacheDurationChanged:);
    [cacheRow addArrangedSubview:self.cacheDurationPopup];

    addIndentedRow(cacheRow, rowHeight);

    // Display style row
    NSStackView *displayStyleRow = [[NSStackView alloc] init];
    displayStyleRow.orientation = NSUserInterfaceLayoutOrientationHorizontal;
    displayStyleRow.spacing = 8;
    displayStyleRow.alignment = NSLayoutAttributeCenterY;

    NSTextField *displayStyleLabel = [NSTextField labelWithString:@"Display style:"];
    displayStyleLabel.font = [NSFont systemFontOfSize:11];
    displayStyleLabel.textColor = [NSColor labelColor];
    [displayStyleRow addArrangedSubview:displayStyleLabel];

    self.displayStylePopup = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:NO];
    self.displayStylePopup.font = [NSFont systemFontOfSize:11];
    [self.displayStylePopup addItemsWithTitles:@[@"Default (Grid)", @"Playback 2025 (Bubbles)"]];
    self.displayStylePopup.target = self;
    self.displayStylePopup.action = @selector(displayStyleChanged:);
    [displayStyleRow addArrangedSubview:self.displayStylePopup];

    addIndentedRow(displayStyleRow, rowHeight);

    // Streak display checkbox
    self.streakDisplayCheckbox = [NSButton checkboxWithTitle:@"Show listening streak in footer"
                                                      target:self
                                                      action:@selector(streakDisplayChanged:)];
    addIndentedRow(self.streakDisplayCheckbox, rowHeight);

    // Glass background checkbox
    self.glassBackgroundCheckbox = [NSButton checkboxWithTitle:@"Use glass background effect"
                                                        target:self
                                                        action:@selector(glassBackgroundChanged:)];
    addIndentedRow(self.glassBackgroundCheckbox, rowHeight);

    // Background color row
    NSStackView *bgColorRow = [[NSStackView alloc] init];
    bgColorRow.orientation = NSUserInterfaceLayoutOrientationHorizontal;
    bgColorRow.spacing = 8;
    bgColorRow.alignment = NSLayoutAttributeCenterY;

    NSTextField *bgColorLabel = [NSTextField labelWithString:@"Background color:"];
    bgColorLabel.font = [NSFont systemFontOfSize:11];
    bgColorLabel.textColor = [NSColor labelColor];
    [bgColorRow addArrangedSubview:bgColorLabel];

    self.backgroundColorWell = [[NSColorWell alloc] initWithFrame:NSMakeRect(0, 0, 40, 24)];
    self.backgroundColorWell.target = self;
    self.backgroundColorWell.action = @selector(backgroundColorChanged:);
    if (@available(macOS 13.0, *)) {
        self.backgroundColorWell.colorWellStyle = NSColorWellStyleMinimal;
    }
    [self.backgroundColorWell setTranslatesAutoresizingMaskIntoConstraints:NO];
    [NSLayoutConstraint activateConstraints:@[
        [self.backgroundColorWell.widthAnchor constraintEqualToConstant:40],
        [self.backgroundColorWell.heightAnchor constraintEqualToConstant:24]
    ]];
    [bgColorRow addArrangedSubview:self.backgroundColorWell];

    NSTextField *bgColorHint = [NSTextField labelWithString:@"(disabled when glass is on)"];
    bgColorHint.font = [NSFont systemFontOfSize:10];
    bgColorHint.textColor = [NSColor tertiaryLabelColor];
    [bgColorRow addArrangedSubview:bgColorHint];

    addIndentedRow(bgColorRow, rowHeight + sectionGap);

    // ===== Scrobble Queue Section =====
    NSTextField *queueLabel = [NSTextField labelWithString:@"Scrobble Queue"];
    queueLabel.font = [NSFont systemFontOfSize:11 weight:NSFontWeightMedium];
    queueLabel.textColor = [NSColor secondaryLabelColor];
    addRow(queueLabel, rowHeight);

    // Date formatter for the table
    self.dateFormatter = [[NSDateFormatter alloc] init];
    self.dateFormatter.dateStyle = NSDateFormatterShortStyle;
    self.dateFormatter.timeStyle = NSDateFormatterShortStyle;

    // Table view inside scroll view
    self.cacheTableView = [[NSTableView alloc] initWithFrame:NSZeroRect];
    self.cacheTableView.dataSource = self;
    self.cacheTableView.delegate = self;
    self.cacheTableView.allowsMultipleSelection = YES;
    self.cacheTableView.usesAlternatingRowBackgroundColors = YES;
    self.cacheTableView.rowHeight = 18;
    self.cacheTableView.headerView.frame = NSMakeRect(0, 0, 0, 20);
    self.cacheTableView.style = NSTableViewStylePlain;
    self.cacheTableView.font = [NSFont systemFontOfSize:11];

    NSTableColumn *serviceCol = [[NSTableColumn alloc] initWithIdentifier:@"service"];
    serviceCol.title = @"Service";
    serviceCol.width = 80;
    serviceCol.minWidth = 50;
    [self.cacheTableView addTableColumn:serviceCol];

    NSTableColumn *artistCol = [[NSTableColumn alloc] initWithIdentifier:@"artist"];
    artistCol.title = @"Artist";
    artistCol.width = 120;
    artistCol.minWidth = 60;
    [self.cacheTableView addTableColumn:artistCol];

    NSTableColumn *titleCol = [[NSTableColumn alloc] initWithIdentifier:@"title"];
    titleCol.title = @"Title";
    titleCol.width = 120;
    titleCol.minWidth = 60;
    [self.cacheTableView addTableColumn:titleCol];

    NSTableColumn *albumCol = [[NSTableColumn alloc] initWithIdentifier:@"album"];
    albumCol.title = @"Album";
    albumCol.width = 100;
    albumCol.minWidth = 40;
    [self.cacheTableView addTableColumn:albumCol];

    NSTableColumn *dateCol = [[NSTableColumn alloc] initWithIdentifier:@"date"];
    dateCol.title = @"Date";
    dateCol.width = 110;
    dateCol.minWidth = 80;
    [self.cacheTableView addTableColumn:dateCol];

    self.cacheScrollView = [[NSScrollView alloc] init];
    self.cacheScrollView.documentView = self.cacheTableView;
    self.cacheScrollView.hasVerticalScroller = YES;
    self.cacheScrollView.autohidesScrollers = YES;
    self.cacheScrollView.borderType = NSBezelBorder;

    self.cacheScrollView.translatesAutoresizingMaskIntoConstraints = NO;
    [container addSubview:self.cacheScrollView];
    [NSLayoutConstraint activateConstraints:@[
        [self.cacheScrollView.topAnchor constraintEqualToAnchor:container.topAnchor constant:currentY],
        [self.cacheScrollView.leadingAnchor constraintEqualToAnchor:container.leadingAnchor constant:leftMargin + 16],
        [self.cacheScrollView.trailingAnchor constraintEqualToAnchor:container.trailingAnchor constant:-leftMargin],
        [self.cacheScrollView.heightAnchor constraintEqualToConstant:140],
    ]];
    currentY += 148;

    // Delete button row
    self.deleteButton = [NSButton buttonWithTitle:@"Delete Selected"
                                            target:self
                                            action:@selector(deleteSelectedTracks:)];
    self.deleteButton.font = [NSFont systemFontOfSize:11];
    self.deleteButton.enabled = NO;
    addIndentedRow(self.deleteButton, 28 + sectionGap);

    // ===== Footer =====
    NSTextField *footerLabel = [NSTextField labelWithString:@"Scrobbles tracks after 50% or 4 minutes of playback."];
    footerLabel.font = [NSFont systemFontOfSize:10];
    footerLabel.textColor = [NSColor tertiaryLabelColor];
    addIndentedRow(footerLabel, rowHeight);

    // The page scrolls when the preferences window is shorter than it
    NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, 0, 450, 350)];
    scroll.hasVerticalScroller = YES;
    scroll.autohidesScrollers = YES;
    scroll.borderType = NSNoBorder;
    scroll.drawsBackground = NO;
    scroll.documentView = container;
    container.translatesAutoresizingMaskIntoConstraints = NO;
    NSLayoutConstraint *width = [container.widthAnchor constraintEqualToAnchor:scroll.contentView.widthAnchor];
    width.priority = NSLayoutPriorityRequired - 1;
    [NSLayoutConstraint activateConstraints:@[
        [container.topAnchor constraintEqualToAnchor:scroll.contentView.topAnchor],
        [container.leadingAnchor constraintEqualToAnchor:scroll.contentView.leadingAnchor],
        [container.heightAnchor constraintEqualToConstant:currentY],
        width,
    ]];
    self.view = scroll;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    [self loadSettings];
    [self updateServiceRows];
    [self reloadCacheTable];
}

#pragma mark - Settings

- (void)loadSettings {
    self.enableScrobblingCheckbox.state = scrobble_config::isScrobblingEnabled() ? NSControlStateValueOn : NSControlStateValueOff;
    self.enableNowPlayingCheckbox.state = scrobble_config::isNowPlayingEnabled() ? NSControlStateValueOn : NSControlStateValueOff;
    self.libraryOnlyCheckbox.state = scrobble_config::isLibraryOnlyEnabled() ? NSControlStateValueOn : NSControlStateValueOff;
    self.dynamicSourcesCheckbox.state = scrobble_config::isDynamicSourcesEnabled() ? NSControlStateValueOn : NSControlStateValueOff;

    // Load cache duration setting
    int64_t cacheDuration = scrobble_config::getWidgetCacheDuration();
    NSInteger popupIndex = 3;  // Default to 5 minutes
    if (cacheDuration <= 0) {
        popupIndex = 0;  // No caching
    } else if (cacheDuration <= 60) {
        popupIndex = 1;  // 1 minute
    } else if (cacheDuration <= 120) {
        popupIndex = 2;  // 2 minutes
    } else if (cacheDuration <= 300) {
        popupIndex = 3;  // 5 minutes
    } else if (cacheDuration <= 600) {
        popupIndex = 4;  // 10 minutes
    } else if (cacheDuration <= 1800) {
        popupIndex = 5;  // 30 minutes
    } else if (cacheDuration <= 3600) {
        popupIndex = 6;  // 1 hour
    } else if (cacheDuration <= 14400) {
        popupIndex = 7;  // 4 hours
    } else if (cacheDuration <= 43200) {
        popupIndex = 8;  // 12 hours
    } else if (cacheDuration <= 86400) {
        popupIndex = 9;  // 1 day
    } else if (cacheDuration <= 172800) {
        popupIndex = 10; // 2 days
    } else if (cacheDuration <= 604800) {
        popupIndex = 11; // 7 days
    } else if (cacheDuration <= 2592000) {
        popupIndex = 12; // 30 days
    } else {
        popupIndex = 13; // 180 days
    }
    [self.cacheDurationPopup selectItemAtIndex:popupIndex];

    // Load display style
    std::string displayStyle = scrobble_config::getWidgetDisplayStyle();
    if (displayStyle == "playback2025") {
        [self.displayStylePopup selectItemAtIndex:1];
    } else {
        [self.displayStylePopup selectItemAtIndex:0];
    }

    // Load streak display setting
    self.streakDisplayCheckbox.state = scrobble_config::isStreakDisplayEnabled() ? NSControlStateValueOn : NSControlStateValueOff;

    // Load glass background setting
    BOOL glassEnabled = scrobble_config::isWidgetGlassBackground();
    self.glassBackgroundCheckbox.state = glassEnabled ? NSControlStateValueOn : NSControlStateValueOff;

    // Load background color
    int64_t argb = scrobble_config::getWidgetBackgroundColor();
    NSColor *bgColor = [self colorFromARGB:(uint32_t)argb];
    self.backgroundColorWell.color = bgColor;
    self.backgroundColorWell.enabled = !glassEnabled;  // Disable when glass is on
}

- (void)saveSettings {
    scrobble_config::setScrobblingEnabled(self.enableScrobblingCheckbox.state == NSControlStateValueOn);
    scrobble_config::setNowPlayingEnabled(self.enableNowPlayingCheckbox.state == NSControlStateValueOn);
    scrobble_config::setLibraryOnlyEnabled(self.libraryOnlyCheckbox.state == NSControlStateValueOn);
    scrobble_config::setDynamicSourcesEnabled(self.dynamicSourcesCheckbox.state == NSControlStateValueOn);
}

- (void)settingsChanged:(id)sender {
    [self saveSettings];
}

- (void)cacheDurationChanged:(id)sender {
    // Map popup index to seconds
    NSInteger index = self.cacheDurationPopup.indexOfSelectedItem;
    int64_t seconds = 300;  // Default 5 minutes
    switch (index) {
        case 0:  seconds = 0; break;         // No caching
        case 1:  seconds = 60; break;        // 1 minute
        case 2:  seconds = 120; break;       // 2 minutes
        case 3:  seconds = 300; break;       // 5 minutes
        case 4:  seconds = 600; break;       // 10 minutes
        case 5:  seconds = 1800; break;      // 30 minutes
        case 6:  seconds = 3600; break;      // 1 hour
        case 7:  seconds = 14400; break;     // 4 hours
        case 8:  seconds = 43200; break;     // 12 hours
        case 9:  seconds = 86400; break;     // 1 day
        case 10: seconds = 172800; break;    // 2 days
        case 11: seconds = 604800; break;    // 7 days
        case 12: seconds = 2592000; break;   // 30 days
        case 13: seconds = 15552000; break;  // 180 days
    }
    scrobble_config::setWidgetCacheDuration(seconds);
}

- (void)displayStyleChanged:(id)sender {
    NSInteger index = self.displayStylePopup.indexOfSelectedItem;
    if (index == 1) {
        scrobble_config::setWidgetDisplayStyle("playback2025");
    } else {
        scrobble_config::setWidgetDisplayStyle("default");
    }

    // Post notification so widget can update
    [[NSNotificationCenter defaultCenter] postNotificationName:ScrobbleSettingsDidChangeNotification
                                                        object:self
                                                      userInfo:@{@"setting": @"displayStyle"}];
}

- (void)streakDisplayChanged:(id)sender {
    scrobble_config::setStreakDisplayEnabled(self.streakDisplayCheckbox.state == NSControlStateValueOn);

    // Post notification so widget can update
    [[NSNotificationCenter defaultCenter] postNotificationName:ScrobbleSettingsDidChangeNotification
                                                        object:self
                                                      userInfo:@{@"setting": @"streakDisplay"}];
}

- (void)glassBackgroundChanged:(id)sender {
    BOOL enabled = (self.glassBackgroundCheckbox.state == NSControlStateValueOn);
    scrobble_config::setWidgetGlassBackground(enabled);

    // Disable color well when glass is on
    self.backgroundColorWell.enabled = !enabled;

    // Post notification so widget can update
    [[NSNotificationCenter defaultCenter] postNotificationName:ScrobbleSettingsDidChangeNotification
                                                        object:self
                                                      userInfo:@{@"setting": @"glassBackground"}];
}

- (void)backgroundColorChanged:(id)sender {
    uint32_t argb = [self argbFromColor:self.backgroundColorWell.color];
    scrobble_config::setWidgetBackgroundColor(argb);

    // Post notification so widget can update
    [[NSNotificationCenter defaultCenter] postNotificationName:ScrobbleSettingsDidChangeNotification
                                                        object:self
                                                      userInfo:@{@"setting": @"backgroundColor"}];
}

#pragma mark - Color Conversion

- (NSColor *)colorFromARGB:(uint32_t)argb {
    // Alpha 0 (transparent/unset) falls back to the system background
    return ScrobbleColorFromARGBOrWindowBackground(argb);
}

- (uint32_t)argbFromColor:(NSColor *)color {
    return ScrobbleARGBFromColor(color);
}

#pragma mark - Services

- (ScrobbleServiceRow *)createRowForAccount:(ScrobbleAccount *)account {
    ScrobbleServiceRow *row = [[ScrobbleServiceRow alloc] init];
    row.account = account;
    NSInteger tag = (NSInteger)[[ScrobbleService shared].accounts indexOfObject:account];

    row.checkbox = [NSButton checkboxWithTitle:account.name target:self action:@selector(serviceToggled:)];
    row.checkbox.tag = tag;

    row.button = [NSButton buttonWithTitle:@"Connect..." target:self action:@selector(serviceButtonClicked:)];
    row.button.controlSize = NSControlSizeSmall;
    row.button.font = [NSFont systemFontOfSize:11];
    row.button.tag = tag;

    row.picture = [[NSImageView alloc] init];
    row.picture.imageScaling = NSImageScaleProportionallyUpOrDown;
    row.picture.wantsLayer = YES;
    row.picture.layer.cornerRadius = 9;
    row.picture.layer.masksToBounds = YES;
    [row.picture.widthAnchor constraintEqualToConstant:18].active = YES;
    [row.picture.heightAnchor constraintEqualToConstant:18].active = YES;

    row.status = [NSTextField labelWithString:@""];
    row.status.font = [NSFont systemFontOfSize:11];
    row.status.textColor = [NSColor secondaryLabelColor];
    row.status.lineBreakMode = NSLineBreakByTruncatingTail;
    [row.status setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow
                                         forOrientation:NSLayoutConstraintOrientationHorizontal];
    return row;
}

- (void)updateServiceRows {
    for (ScrobbleServiceRow *row in self.serviceRows) {
        ScrobbleAccount *account = row.account;
        BOOL connected = account.isConnected || account.needsSignIn;
        row.checkbox.state = connected && account.enabled ? NSControlStateValueOn : NSControlStateValueOff;
        row.checkbox.enabled = connected;
        row.status.stringValue = account.statusText;
        row.picture.image = account.auth.profileImage;
        row.picture.hidden = row.picture.image == nil;
        row.status.toolTip = account.statusText;
        row.button.title = account.isSigningIn ? @"Cancel"
                         : account.needsSignIn ? @"Reconnect..."
                         : account.isConnected ? @"Disconnect" : @"Connect...";
        row.button.accessibilityLabel = [NSString stringWithFormat:@"%@ %@", row.button.title, account.name];
    }
}

- (void)serviceToggled:(NSButton *)sender {
    self.serviceRows[sender.tag].account.enabled = sender.state == NSControlStateValueOn;
}

- (void)serviceButtonClicked:(NSButton *)sender {
    ScrobbleAccount *account = self.serviceRows[sender.tag].account;
    if (account.isSigningIn) {
        [account cancelSignIn];
    } else if (account.isConnected) {
        [ScrobbleConnectPrompt disconnect:account];
    } else {
        [ScrobbleConnectPrompt connect:account];
    }
}

- (void)accountChanged:(NSNotification *)notification {
    [self updateServiceRows];
}

#pragma mark - Cache Table

- (void)cacheChanged:(NSNotification *)notification {
    __weak typeof(self) weakSelf = self;
    dispatch_async(dispatch_get_main_queue(), ^{
        [weakSelf updateServiceRows];
        [weakSelf reloadCacheTable];
    });
}

- (void)reloadCacheTable {
    // The table keeps selected row numbers; keep the selected scrobbles instead
    NSMutableSet<NSString *> *selected = [NSMutableSet set];
    [self.cacheTableView.selectedRowIndexes enumerateIndexesUsingBlock:^(NSUInteger index, BOOL *stop) {
        if (index < self.queueRows.count) [selected addObject:self.queueRows[index].key];
    }];

    NSMutableIndexSet *selection = [NSMutableIndexSet indexSet];
    NSMutableArray<ScrobbleQueueRow *> *rows = [NSMutableArray array];
    for (ScrobbleAccount *account in [ScrobbleService shared].accounts) {
        for (ScrobbleTrack *track in account.submitter.cache.pendingTracks) {
            ScrobbleQueueRow *row = [[ScrobbleQueueRow alloc] init];
            row.account = account;
            row.track = track;
            if ([selected containsObject:row.key]) [selection addIndex:rows.count];
            [rows addObject:row];
        }
    }
    self.queueRows = rows;
    [self.cacheTableView reloadData];
    [self.cacheTableView selectRowIndexes:selection byExtendingSelection:NO];
    [self updateDeleteButton];
}

- (void)updateDeleteButton {
    self.deleteButton.enabled = (self.cacheTableView.selectedRowIndexes.count > 0);
}

- (void)deleteSelectedTracks:(id)sender {
    NSIndexSet *selected = self.cacheTableView.selectedRowIndexes;
    if (selected.count == 0) return;
    NSArray<ScrobbleQueueRow *> *rows = [self.queueRows objectsAtIndexes:selected];

    NSString *message;
    if (selected.count == 1) {
        ScrobbleTrack *track = self.queueRows[selected.firstIndex].track;
        message = [NSString stringWithFormat:@"Delete \"%@\" from the scrobble queue?",
                   track.displayDescription];
    } else {
        message = [NSString stringWithFormat:@"Delete %lu tracks from the scrobble queue?",
                   (unsigned long)selected.count];
    }

    NSAlert *alert = [[NSAlert alloc] init];
    alert.messageText = message;
    alert.informativeText = @"They will not be sent to the service they are queued for.";
    [alert addButtonWithTitle:@"Delete"];
    [alert addButtonWithTitle:@"Cancel"];
    alert.alertStyle = NSAlertStyleWarning;

    if ([alert runModal] != NSAlertFirstButtonReturn) return;

    // The rows may have been reloaded while the alert was open
    for (ScrobbleQueueRow *row in rows) {
        [row.account.submitter.cache removeTracksWithSubmissionIds:[NSSet setWithObject:row.track.submissionId]];
    }
}

#pragma mark - NSTableViewDataSource

- (NSInteger)numberOfRowsInTableView:(NSTableView *)tableView {
    return (NSInteger)self.queueRows.count;
}

#pragma mark - NSTableViewDelegate

- (NSView *)tableView:(NSTableView *)tableView viewForTableColumn:(NSTableColumn *)tableColumn row:(NSInteger)row {
    if (row < 0 || row >= (NSInteger)self.queueRows.count) return nil;

    ScrobbleTrack *track = self.queueRows[row].track;
    NSString *identifier = tableColumn.identifier;

    NSTextField *cell = [tableView makeViewWithIdentifier:identifier owner:self];
    if (!cell) {
        cell = [NSTextField labelWithString:@""];
        cell.identifier = identifier;
        cell.font = [NSFont systemFontOfSize:11];
        cell.lineBreakMode = NSLineBreakByTruncatingTail;
    }

    if ([identifier isEqualToString:@"service"]) {
        cell.stringValue = self.queueRows[row].account.name;
    } else if ([identifier isEqualToString:@"artist"]) {
        cell.stringValue = track.artist ?: @"";
    } else if ([identifier isEqualToString:@"title"]) {
        cell.stringValue = track.title ?: @"";
    } else if ([identifier isEqualToString:@"album"]) {
        cell.stringValue = track.album ?: @"";
    } else if ([identifier isEqualToString:@"date"]) {
        if (track.timestamp > 0) {
            NSDate *date = [NSDate dateWithTimeIntervalSince1970:(NSTimeInterval)track.timestamp];
            cell.stringValue = [self.dateFormatter stringFromDate:date];
        } else {
            cell.stringValue = @"";
        }
    }

    return cell;
}

- (void)tableViewSelectionDidChange:(NSNotification *)notification {
    [self updateDeleteButton];
}

- (void)showComponentInfo:(NSButton *)sender {
    JLShowComponentInfo(sender, JLComponentInfoRows());
}

@end
