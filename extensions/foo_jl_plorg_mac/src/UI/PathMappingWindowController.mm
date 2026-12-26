//
//  PathMappingWindowController.mm
//  foo_plorg_mac
//

#import "PathMappingWindowController.h"
#import <objc/runtime.h>

#include "Bridge.h"
#include "Services.h"
#include "plorg/DriveScan.h"

#include <optional>

using namespace jl::plorg;

static void *kDriveKeyAssocKey = &kDriveKeyAssocKey;

@interface PathMappingWindowController () <NSWindowDelegate>

@property (nonatomic, strong) NSProgressIndicator *progressBar;
@property (nonatomic, strong) NSTextField *statusLabel;
@property (nonatomic, strong) NSButton *stopButton;
@property (nonatomic, strong) NSButton *importButton;
@property (nonatomic, strong) NSButton *cancelButton;
@property (nonatomic, strong) NSStackView *mappingsStackView;
@property (nonatomic, strong) NSTextField *defaultMappingField;
@property (nonatomic, strong) NSScrollView *scrollView;

@property (nonatomic, strong) NSMutableDictionary<NSString *, NSTextField *> *mappingFields;
@property (nonatomic, assign) BOOL didNotifyDelegate;

@end

@implementation PathMappingWindowController {
    std::optional<DriveScan> _scan;
    std::string _playlistsDir;
}

- (instancetype)init {
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, drive_window::kSize.w, drive_window::kSize.h)
                                                   styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable
                                                     backing:NSBackingStoreBuffered
                                                       defer:NO];
    window.title = @(drive_window::kTitle);
    [window center];

    self = [super initWithWindow:window];
    if (self) {
        window.delegate = self;
        _mappingFields = [NSMutableDictionary dictionary];
        __weak PathMappingWindowController *weakSelf = self;
        _scan.emplace(DriveScan::Services{jl::makeFiles(), jl::makeExecutor()},
                      DriveScan::View{[weakSelf](const std::string &drive, const std::string &folder) {
                                          [weakSelf addMappingRowForDrive:jl::ns(drive) suggestion:jl::ns(folder)];
                                      },
                                      [weakSelf] { [weakSelf scanChanged]; }});
        [self setupUI];
    }
    return self;
}

- (void)setupUI {
    NSView *contentView = self.window.contentView;
    contentView.wantsLayer = YES;

    // Title label
    NSTextField *titleLabel = [NSTextField labelWithString:@(drive_window::kHeading)];
    titleLabel.font = [NSFont boldSystemFontOfSize:13];
    titleLabel.translatesAutoresizingMaskIntoConstraints = NO;
    [contentView addSubview:titleLabel];

    // Progress bar
    self.progressBar = [[NSProgressIndicator alloc] init];
    self.progressBar.style = NSProgressIndicatorStyleBar;
    self.progressBar.indeterminate = NO;
    self.progressBar.minValue = 0;
    self.progressBar.maxValue = 100;
    self.progressBar.translatesAutoresizingMaskIntoConstraints = NO;
    [contentView addSubview:self.progressBar];

    // Status label
    self.statusLabel = [NSTextField labelWithString:jl::ns(_scan->state().text)];
    self.statusLabel.font = [NSFont systemFontOfSize:11];
    self.statusLabel.textColor = [NSColor secondaryLabelColor];
    self.statusLabel.translatesAutoresizingMaskIntoConstraints = NO;
    [contentView addSubview:self.statusLabel];

    // Stop button
    self.stopButton = [NSButton buttonWithTitle:@(drive_window::kStop) target:self action:@selector(stopScan:)];
    self.stopButton.translatesAutoresizingMaskIntoConstraints = NO;
    [contentView addSubview:self.stopButton];

    // Mappings section label
    NSTextField *mappingsLabel = [NSTextField labelWithString:@(drive_window::kDrives)];
    mappingsLabel.font = [NSFont boldSystemFontOfSize:12];
    mappingsLabel.translatesAutoresizingMaskIntoConstraints = NO;
    [contentView addSubview:mappingsLabel];

    // Scroll view for mappings
    self.scrollView = [[NSScrollView alloc] init];
    self.scrollView.hasVerticalScroller = YES;
    self.scrollView.hasHorizontalScroller = NO;
    self.scrollView.autohidesScrollers = YES;
    self.scrollView.borderType = NSBezelBorder;
    self.scrollView.translatesAutoresizingMaskIntoConstraints = NO;

    // Stack view for mapping rows
    self.mappingsStackView = [[NSStackView alloc] init];
    self.mappingsStackView.orientation = NSUserInterfaceLayoutOrientationVertical;
    self.mappingsStackView.alignment = NSLayoutAttributeLeading;
    self.mappingsStackView.spacing = 8;
    self.mappingsStackView.translatesAutoresizingMaskIntoConstraints = NO;

    // Wrap in a container for scroll view
    NSView *containerView = [[NSView alloc] init];
    containerView.translatesAutoresizingMaskIntoConstraints = NO;
    [containerView addSubview:self.mappingsStackView];

    self.scrollView.documentView = containerView;
    [contentView addSubview:self.scrollView];

    // Default mapping section
    NSTextField *defaultLabel = [NSTextField labelWithString:@(drive_window::defaultLabel())];
    defaultLabel.font = [NSFont systemFontOfSize:11];
    defaultLabel.translatesAutoresizingMaskIntoConstraints = NO;
    [contentView addSubview:defaultLabel];

    self.defaultMappingField = [[NSTextField alloc] init];
    self.defaultMappingField.placeholderString = jl::ns(defaultMusicFolder());
    self.defaultMappingField.stringValue = jl::ns(defaultMusicFolder());
    self.defaultMappingField.translatesAutoresizingMaskIntoConstraints = NO;
    [contentView addSubview:self.defaultMappingField];

    // Buttons
    self.cancelButton = [NSButton buttonWithTitle:@(drive_window::kCancel) target:self action:@selector(cancel:)];
    self.cancelButton.translatesAutoresizingMaskIntoConstraints = NO;
    [contentView addSubview:self.cancelButton];

    self.importButton = [NSButton buttonWithTitle:@(drive_window::kImport) target:self action:@selector(doImport:)];
    self.importButton.bezelStyle = NSBezelStyleRounded;
    self.importButton.keyEquivalent = @"\r";
    self.importButton.enabled = NO;
    self.importButton.translatesAutoresizingMaskIntoConstraints = NO;
    [contentView addSubview:self.importButton];

    // Layout constraints
    [NSLayoutConstraint activateConstraints:@[
        [titleLabel.topAnchor constraintEqualToAnchor:contentView.topAnchor constant:16],
        [titleLabel.leadingAnchor constraintEqualToAnchor:contentView.leadingAnchor constant:16],

        [self.progressBar.topAnchor constraintEqualToAnchor:titleLabel.bottomAnchor constant:8],
        [self.progressBar.leadingAnchor constraintEqualToAnchor:contentView.leadingAnchor constant:16],
        [self.progressBar.trailingAnchor constraintEqualToAnchor:self.stopButton.leadingAnchor constant:-8],

        [self.stopButton.centerYAnchor constraintEqualToAnchor:self.progressBar.centerYAnchor],
        [self.stopButton.trailingAnchor constraintEqualToAnchor:contentView.trailingAnchor constant:-16],
        [self.stopButton.widthAnchor constraintEqualToConstant:80],

        [self.statusLabel.topAnchor constraintEqualToAnchor:self.progressBar.bottomAnchor constant:4],
        [self.statusLabel.leadingAnchor constraintEqualToAnchor:contentView.leadingAnchor constant:16],

        [mappingsLabel.topAnchor constraintEqualToAnchor:self.statusLabel.bottomAnchor constant:16],
        [mappingsLabel.leadingAnchor constraintEqualToAnchor:contentView.leadingAnchor constant:16],

        [self.scrollView.topAnchor constraintEqualToAnchor:mappingsLabel.bottomAnchor constant:8],
        [self.scrollView.leadingAnchor constraintEqualToAnchor:contentView.leadingAnchor constant:16],
        [self.scrollView.trailingAnchor constraintEqualToAnchor:contentView.trailingAnchor constant:-16],
        [self.scrollView.heightAnchor constraintGreaterThanOrEqualToConstant:120],

        [self.mappingsStackView.topAnchor constraintEqualToAnchor:containerView.topAnchor constant:8],
        [self.mappingsStackView.leadingAnchor constraintEqualToAnchor:containerView.leadingAnchor constant:8],
        [self.mappingsStackView.trailingAnchor constraintEqualToAnchor:containerView.trailingAnchor constant:-8],
        [self.mappingsStackView.bottomAnchor constraintEqualToAnchor:containerView.bottomAnchor constant:-8],
        [containerView.widthAnchor constraintEqualToAnchor:self.scrollView.widthAnchor constant:-20],

        [defaultLabel.topAnchor constraintEqualToAnchor:self.scrollView.bottomAnchor constant:16],
        [defaultLabel.leadingAnchor constraintEqualToAnchor:contentView.leadingAnchor constant:16],

        [self.defaultMappingField.topAnchor constraintEqualToAnchor:defaultLabel.bottomAnchor constant:4],
        [self.defaultMappingField.leadingAnchor constraintEqualToAnchor:contentView.leadingAnchor constant:16],
        [self.defaultMappingField.trailingAnchor constraintEqualToAnchor:contentView.trailingAnchor constant:-16],

        [self.cancelButton.topAnchor constraintEqualToAnchor:self.defaultMappingField.bottomAnchor constant:20],
        [self.cancelButton.trailingAnchor constraintEqualToAnchor:self.importButton.leadingAnchor constant:-8],
        [self.cancelButton.bottomAnchor constraintEqualToAnchor:contentView.bottomAnchor constant:-16],

        [self.importButton.centerYAnchor constraintEqualToAnchor:self.cancelButton.centerYAnchor],
        [self.importButton.trailingAnchor constraintEqualToAnchor:contentView.trailingAnchor constant:-16],
        [self.importButton.widthAnchor constraintEqualToConstant:80],
    ]];
}

- (void)beginScanningWithPlaylistsDir:(NSString *)playlistsDir {
    _playlistsDir = jl::str(playlistsDir);
    [self.window makeKeyAndOrderFront:nil];
    _scan->start(_playlistsDir);
}

- (void)scanChanged {
    const DriveScan::State &state = _scan->state();
    if (!state.running || state.total > 0) self.progressBar.maxValue = state.total;
    self.progressBar.doubleValue = state.scanned;
    self.statusLabel.stringValue = jl::ns(state.text);
    self.importButton.enabled = !state.running;
    self.stopButton.title = state.running ? @(drive_window::kStop) : @(drive_window::kRescan);
    self.stopButton.enabled = !state.stopping;
}

- (void)addMappingRowForDrive:(NSString *)drive suggestion:(NSString *)suggestion {
    NSStackView *row = [[NSStackView alloc] init];
    row.orientation = NSUserInterfaceLayoutOrientationHorizontal;
    row.spacing = 8;
    row.alignment = NSLayoutAttributeCenterY;

    NSTextField *driveLabel = [NSTextField labelWithString:jl::ns(drive_window::driveLabel(jl::str(drive)))];
    driveLabel.font = [NSFont monospacedSystemFontOfSize:11 weight:NSFontWeightRegular];
    [driveLabel setContentHuggingPriority:NSLayoutPriorityDefaultHigh forOrientation:NSLayoutConstraintOrientationHorizontal];

    NSTextField *pathField = [[NSTextField alloc] init];
    pathField.stringValue = suggestion;
    pathField.placeholderString = @(drive_window::folderPrompt());
    [pathField setContentHuggingPriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];

    NSButton *browseButton = [NSButton buttonWithTitle:@(drive_window::kChoose) target:self action:@selector(browseForPath:)];
    objc_setAssociatedObject(browseButton, kDriveKeyAssocKey, drive, OBJC_ASSOCIATION_COPY_NONATOMIC);

    [row addArrangedSubview:driveLabel];
    [row addArrangedSubview:pathField];
    [row addArrangedSubview:browseButton];

    [NSLayoutConstraint activateConstraints:@[
        [driveLabel.widthAnchor constraintEqualToConstant:60],
        [pathField.widthAnchor constraintGreaterThanOrEqualToConstant:250],
        [browseButton.widthAnchor constraintEqualToConstant:30],
    ]];

    self.mappingFields[drive] = pathField;
    [self.mappingsStackView addArrangedSubview:row];
}

- (void)browseForPath:(NSButton *)sender {
    NSString *driveKey = objc_getAssociatedObject(sender, kDriveKeyAssocKey);
    NSTextField *field = self.mappingFields[driveKey];

    NSOpenPanel *panel = [NSOpenPanel openPanel];
    panel.canChooseFiles = NO;
    panel.canChooseDirectories = YES;
    panel.allowsMultipleSelection = NO;
    panel.message = jl::ns(drive_window::chooseMessage(jl::str(driveKey)));

    if ([panel runModal] == NSModalResponseOK) {
        field.stringValue = panel.URL.path;
    }
}

- (void)stopScan:(id)sender {
    if (_scan->state().running) _scan->stop();
    else _scan->start(_playlistsDir);
}

- (void)cancel:(id)sender {
    _scan->stop();
    BOOL shouldNotify = !self.didNotifyDelegate;
    self.didNotifyDelegate = YES;
    [self.window close];
    if (shouldNotify) {
        [self.delegate pathMappingDidCancel:self];
    }
}

- (void)doImport:(id)sender {
    for (NSString *drive in self.mappingFields) {
        _scan->setFolder(jl::str(drive), jl::str(self.mappingFields[drive].stringValue));
    }
    const FolderMapping mapping = _scan->mapping(jl::str(self.defaultMappingField.stringValue));

    self.didNotifyDelegate = YES;
    [self.window close];
    [self.delegate pathMappingDidComplete:self mapping:mapping];
}

#pragma mark - NSWindowDelegate

- (void)windowWillClose:(NSNotification *)notification {
    if (self.didNotifyDelegate) return;
    self.didNotifyDelegate = YES;
    _scan->stop();
    [self.delegate pathMappingDidCancel:self];
}

@end
