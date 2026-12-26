//
//  TidalPreferencesController.mm
//  foo_jl_tidal_mac
//
//  Preferences page implementation - styled like scrobble plugin
//

#import "TidalPreferencesController.h"
#import "../Services/TidalAuthService.h"
#include "../fb2k_sdk.h"
#include "../Core/TidalNamespace.h"
#include "tidal/fb2k/TidalConfig.h"
#import "../Core/SharedStreamCache.h"
#import "../Integration/TidalInputDecoder.h"
#import "../API/TidalConstants.h"
#import "../../../../shared/PreferencesCommon.h"
#include "../Integration/ComponentInfo.h"

// Single source of truth for the quality popup: index in this array ==
// popup item index. Used by both loadSettings and qualityChanged: so the
// two directions of the mapping cannot drift apart.
// HI_RES (MQA) is deliberately absent: TIDAL retired MQA on 2024-07-24 and the
// official SDK marks the value deprecated. A profile that still stores it is
// migrated to LOSSLESS by TidalConfig::getPreferredQuality.
static const JLTidalQuality kQualityPopupOrder[] = {
    JLTidalQualityHiResLossless,
    JLTidalQualityLossless,
    JLTidalQualityHigh,
    JLTidalQualityLow,
};
static const NSInteger kQualityPopupCount =
    (NSInteger)(sizeof(kQualityPopupOrder) / sizeof(kQualityPopupOrder[0]));

static NSInteger popupIndexForQuality(JLTidalQuality quality) {
    for (NSInteger i = 0; i < kQualityPopupCount; i++) {
        if (kQualityPopupOrder[i] == quality) return i;
    }
    return 0;
}

static JLTidalQuality qualityForPopupIndex(NSInteger index) {
    if (index < 0 || index >= kQualityPopupCount) return JLTidalQualityHiResLossless;
    return kQualityPopupOrder[index];
}

@interface JLTidalPreferencesController ()
// Authentication UI
@property (nonatomic, strong) NSImageView *profileImageView;
@property (nonatomic, strong) NSTextField *usernameLabel;
@property (nonatomic, strong) NSTextField *authStatusLabel;
@property (nonatomic, strong) NSTextField *tokenStatusLabel;
@property (nonatomic, strong) NSButton *authButton;
@property (nonatomic, strong, readwrite) NSButton *reconnectButton;
@property (nonatomic, strong) NSProgressIndicator *authSpinner;
@property (nonatomic, strong) NSTextField *userCodeLabel;
@property (nonatomic, strong) NSTextField *signInTypeLabel;

// Browser sign-in (PKCE)
@property (nonatomic, strong) NSStackView *authButtonRow;
@property (nonatomic, strong) NSButton *browserButton;
@property (nonatomic, strong) NSStackView *browserPanel;
@property (nonatomic, strong) NSTextField *browserPasteField;
@property (nonatomic, strong) NSButton *browserFinishButton;
@property (nonatomic, strong) NSButton *browserCancelButton;
@property (nonatomic, strong) NSProgressIndicator *browserSpinner;
@property (nonatomic, strong) NSTextField *browserMessageLabel;

// Settings
@property (nonatomic, strong) NSPopUpButton *qualityPopup;
@property (nonatomic, strong) NSPopUpButton *signInDisplayPopup;
@property (nonatomic, strong) NSButton *debugCheckbox;
@property (nonatomic, strong) NSButton *dashCheckbox;
@property (nonatomic, strong) NSButton *replayGainCheckbox;
@property (nonatomic, strong) NSTextField *libraryPathField;
@property (nonatomic, strong) NSTextField *incomePathField;

// Cached user info
@property (nonatomic, strong) NSImage *cachedProfileImage;

// Token countdown timer
@property (nonatomic, strong) NSTimer *tokenStatusTimer;
@end

@implementation JLTidalPreferencesController

- (instancetype)init {
    self = [super initWithNibName:nil bundle:nil];
    if (self) {
        [[NSNotificationCenter defaultCenter] addObserver:self
                                                 selector:@selector(authStateChanged:)
                                                     name:JLTidalAuthStateDidChangeNotification
                                                   object:nil];
    }
    return self;
}

- (void)dealloc {
    [_tokenStatusTimer invalidate];
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (void)viewWillAppear {
    [super viewWillAppear];
    // Update token status every 15 seconds while view is visible
    [self.tokenStatusTimer invalidate];
    __weak typeof(self) weakSelf = self;
    self.tokenStatusTimer = [NSTimer scheduledTimerWithTimeInterval:15.0
                                                           repeats:YES
                                                             block:^(NSTimer *t) {
        [weakSelf updateAuthUI];
    }];
}

- (void)viewWillDisappear {
    [super viewWillDisappear];
    [self.tokenStatusTimer invalidate];
    self.tokenStatusTimer = nil;
}

- (void)loadView {
    NSView *container = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 450, 480)];

    CGFloat leftMargin = 20;
    __block CGFloat currentY = 20;
    CGFloat rowHeight = 24;
    CGFloat sectionGap = 16;
    // Rows are placed `currentY` below this anchor. The account section is a
    // stack whose height follows what it shows (device code, browser sign-in
    // panel), so everything after it hangs off its bottom instead.
    __block NSLayoutYAxisAnchor *topRef = container.topAnchor;

    // Helper to add a view
    void (^addRow)(NSView *, CGFloat) = ^(NSView *view, CGFloat height) {
        view.translatesAutoresizingMaskIntoConstraints = NO;
        [container addSubview:view];
        [NSLayoutConstraint activateConstraints:@[
            [view.topAnchor constraintEqualToAnchor:topRef constant:currentY],
            [view.leadingAnchor constraintEqualToAnchor:container.leadingAnchor constant:leftMargin],
            [view.trailingAnchor constraintLessThanOrEqualToAnchor:container.trailingAnchor constant:-leftMargin],
        ]];
        currentY += height;
    };

    void (^addIndentedRow)(NSView *, CGFloat) = ^(NSView *view, CGFloat height) {
        view.translatesAutoresizingMaskIntoConstraints = NO;
        [container addSubview:view];
        [NSLayoutConstraint activateConstraints:@[
            [view.topAnchor constraintEqualToAnchor:topRef constant:currentY],
            [view.leadingAnchor constraintEqualToAnchor:container.leadingAnchor constant:leftMargin + 16],
            [view.trailingAnchor constraintLessThanOrEqualToAnchor:container.trailingAnchor constant:-leftMargin],
        ]];
        currentY += height;
    };

    // ===== Title =====
    NSTextField *title = JLCreatePreferencesTitle(@"Tidal Integration");
    addRow(title, 30);
    JLAddPreferencesInfoButton(container, title, self, @selector(showComponentInfo:));

    // ===== Account Section =====
    NSTextField *accountLabel = [NSTextField labelWithString:@"Account"];
    accountLabel.font = [NSFont systemFontOfSize:11 weight:NSFontWeightMedium];
    accountLabel.textColor = [NSColor secondaryLabelColor];
    addRow(accountLabel, rowHeight);

    // Profile image and auth status row
    NSStackView *profileRow = [[NSStackView alloc] init];
    profileRow.orientation = NSUserInterfaceLayoutOrientationHorizontal;
    profileRow.spacing = 12;
    profileRow.alignment = NSLayoutAttributeCenterY;

    // Profile image (rounded, 48x48)
    self.profileImageView = [[NSImageView alloc] init];
    self.profileImageView.translatesAutoresizingMaskIntoConstraints = NO;
    self.profileImageView.imageScaling = NSImageScaleProportionallyUpOrDown;
    self.profileImageView.wantsLayer = YES;
    self.profileImageView.layer.cornerRadius = 24;
    self.profileImageView.layer.masksToBounds = YES;
    self.profileImageView.layer.borderWidth = 1;
    self.profileImageView.layer.borderColor = [[NSColor separatorColor] CGColor];
    [NSLayoutConstraint activateConstraints:@[
        [self.profileImageView.widthAnchor constraintEqualToConstant:48],
        [self.profileImageView.heightAnchor constraintEqualToConstant:48]
    ]];
    // Default placeholder icon
    if (@available(macOS 11.0, *)) {
        self.profileImageView.image = [NSImage imageWithSystemSymbolName:@"person.circle.fill"
                                                accessibilityDescription:@"Profile"];
        self.profileImageView.contentTintColor = [NSColor tertiaryLabelColor];
    }
    [profileRow addArrangedSubview:self.profileImageView];

    // Vertical stack for username and status
    NSStackView *infoStack = [[NSStackView alloc] init];
    infoStack.orientation = NSUserInterfaceLayoutOrientationVertical;
    infoStack.spacing = 2;
    infoStack.alignment = NSLayoutAttributeLeading;

    self.usernameLabel = [NSTextField labelWithString:@""];
    self.usernameLabel.font = [NSFont boldSystemFontOfSize:13];
    self.usernameLabel.textColor = [NSColor labelColor];
    [infoStack addArrangedSubview:self.usernameLabel];

    self.authStatusLabel = [NSTextField labelWithString:@"Not signed in"];
    self.authStatusLabel.font = [NSFont systemFontOfSize:11];
    self.authStatusLabel.textColor = [NSColor secondaryLabelColor];
    [infoStack addArrangedSubview:self.authStatusLabel];

    self.tokenStatusLabel = [NSTextField labelWithString:@""];
    self.tokenStatusLabel.font = [NSFont systemFontOfSize:10];
    self.tokenStatusLabel.textColor = [NSColor tertiaryLabelColor];
    self.tokenStatusLabel.hidden = YES;
    self.tokenStatusLabel.maximumNumberOfLines = 0;
    self.tokenStatusLabel.lineBreakMode = NSLineBreakByWordWrapping;
    [self.tokenStatusLabel.cell setWraps:YES];
    [infoStack addArrangedSubview:self.tokenStatusLabel];

    self.signInTypeLabel = [NSTextField labelWithString:@""];
    self.signInTypeLabel.font = [NSFont systemFontOfSize:10];
    self.signInTypeLabel.textColor = [NSColor secondaryLabelColor];
    self.signInTypeLabel.hidden = YES;
    [infoStack addArrangedSubview:self.signInTypeLabel];

    [profileRow addArrangedSubview:infoStack];

    self.authSpinner = [[NSProgressIndicator alloc] init];
    self.authSpinner.style = NSProgressIndicatorStyleSpinning;
    self.authSpinner.controlSize = NSControlSizeSmall;
    [self.authSpinner setHidden:YES];
    [profileRow addArrangedSubview:self.authSpinner];

    // Account section: one vertical stack. Hidden parts (device code,
    // browser sign-in panel, message) take no space.
    NSStackView *accountStack = [[NSStackView alloc] init];
    accountStack.orientation = NSUserInterfaceLayoutOrientationVertical;
    accountStack.alignment = NSLayoutAttributeLeading;
    accountStack.spacing = 8;
    [profileRow.heightAnchor constraintGreaterThanOrEqualToConstant:52].active = YES;
    [accountStack addArrangedSubview:profileRow];

    // User code label (shown during auth)
    self.userCodeLabel = [NSTextField labelWithString:@""];
    self.userCodeLabel.font = [NSFont monospacedSystemFontOfSize:24 weight:NSFontWeightMedium];
    self.userCodeLabel.hidden = YES;
    [accountStack addArrangedSubview:self.userCodeLabel];

    // Auth buttons row (Reconnect + Disconnect side by side when expired)
    NSStackView *authButtonRow = [[NSStackView alloc] init];
    authButtonRow.orientation = NSUserInterfaceLayoutOrientationHorizontal;
    authButtonRow.alignment = NSLayoutAttributeLeading;
    authButtonRow.spacing = 8;
    self.authButtonRow = authButtonRow;

    self.reconnectButton = [NSButton buttonWithTitle:@"Reconnect"
                                              target:self
                                              action:@selector(reconnectButtonClicked:)];
    self.reconnectButton.hidden = YES;
    [authButtonRow addArrangedSubview:self.reconnectButton];

    self.browserButton = [NSButton buttonWithTitle:@"Sign in with browser (FLAC)"
                                            target:self
                                            action:@selector(browserButtonClicked:)];
    [authButtonRow addArrangedSubview:self.browserButton];

    self.authButton = [NSButton buttonWithTitle:@"Sign in with device code (AAC only)"
                                         target:self
                                         action:@selector(authButtonClicked:)];
    [authButtonRow addArrangedSubview:self.authButton];

    [accountStack addArrangedSubview:authButtonRow];

    // Browser sign-in panel (shown while a browser sign-in is pending)
    self.browserPanel = [[NSStackView alloc] init];
    self.browserPanel.orientation = NSUserInterfaceLayoutOrientationVertical;
    self.browserPanel.alignment = NSLayoutAttributeLeading;
    self.browserPanel.spacing = 6;
    self.browserPanel.hidden = YES;

    NSTextField *browserInstruction = [NSTextField wrappingLabelWithString:
        @"Sign in in the browser. When TIDAL shows a page that says it can't be found or "
        @"similar, copy that page's address and paste it here."];
    browserInstruction.font = [NSFont systemFontOfSize:11];
    browserInstruction.textColor = [NSColor labelColor];
    browserInstruction.preferredMaxLayoutWidth = 380;
    [browserInstruction.widthAnchor constraintLessThanOrEqualToConstant:380].active = YES;
    [self.browserPanel addArrangedSubview:browserInstruction];

    self.browserPasteField = [NSTextField textFieldWithString:@""];
    self.browserPasteField.placeholderString = @"https://tidal.com/android/login/auth?code=...";
    self.browserPasteField.font = [NSFont systemFontOfSize:11];
    self.browserPasteField.usesSingleLineMode = YES;
    self.browserPasteField.cell.scrollable = YES;
    self.browserPasteField.cell.wraps = NO;
    self.browserPasteField.target = self;
    self.browserPasteField.action = @selector(browserFinishClicked:);
    // Return finishes; leaving the field must not.
    self.browserPasteField.cell.sendsActionOnEndEditing = NO;
    [self.browserPasteField.widthAnchor constraintEqualToConstant:380].active = YES;
    [self.browserPanel addArrangedSubview:self.browserPasteField];

    NSStackView *browserButtonRow = [[NSStackView alloc] init];
    browserButtonRow.orientation = NSUserInterfaceLayoutOrientationHorizontal;
    browserButtonRow.spacing = 8;
    self.browserFinishButton = [NSButton buttonWithTitle:@"Finish sign-in"
                                                  target:self
                                                  action:@selector(browserFinishClicked:)];
    [browserButtonRow addArrangedSubview:self.browserFinishButton];
    self.browserCancelButton = [NSButton buttonWithTitle:@"Cancel"
                                                  target:self
                                                  action:@selector(browserCancelClicked:)];
    [browserButtonRow addArrangedSubview:self.browserCancelButton];
    self.browserSpinner = [[NSProgressIndicator alloc] init];
    self.browserSpinner.style = NSProgressIndicatorStyleSpinning;
    self.browserSpinner.controlSize = NSControlSizeSmall;
    self.browserSpinner.hidden = YES;
    [browserButtonRow addArrangedSubview:self.browserSpinner];
    [self.browserPanel addArrangedSubview:browserButtonRow];

    [accountStack addArrangedSubview:self.browserPanel];

    // Why the last browser sign-in step failed (stays after the panel closes,
    // e.g. for a rejected code, until the next attempt)
    self.browserMessageLabel = [NSTextField wrappingLabelWithString:@""];
    self.browserMessageLabel.font = [NSFont systemFontOfSize:11];
    self.browserMessageLabel.textColor = [NSColor systemRedColor];
    self.browserMessageLabel.preferredMaxLayoutWidth = 380;
    [self.browserMessageLabel.widthAnchor constraintLessThanOrEqualToConstant:380].active = YES;
    self.browserMessageLabel.hidden = YES;
    [accountStack addArrangedSubview:self.browserMessageLabel];

    addIndentedRow(accountStack, 0);
    topRef = accountStack.bottomAnchor;
    currentY = sectionGap;

    // ===== Audio Quality Section =====
    NSTextField *qualityLabel = [NSTextField labelWithString:@"Audio Quality"];
    qualityLabel.font = [NSFont systemFontOfSize:11 weight:NSFontWeightMedium];
    qualityLabel.textColor = [NSColor secondaryLabelColor];
    addRow(qualityLabel, rowHeight);

    self.qualityPopup = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:NO];
    [self.qualityPopup addItemWithTitle:@"HiFi Plus (up to 24-bit/192kHz)"];
    [self.qualityPopup addItemWithTitle:@"Lossless (16-bit/44.1kHz FLAC)"];
    [self.qualityPopup addItemWithTitle:@"High (320kbps AAC)"];
    [self.qualityPopup addItemWithTitle:@"Normal (96kbps AAC)"];
    [self.qualityPopup setTarget:self];
    [self.qualityPopup setAction:@selector(qualityChanged:)];
    addIndentedRow(self.qualityPopup, rowHeight + 4);

    NSTextField *qualityNote = [NSTextField wrappingLabelWithString:
        @"Actual quality depends on your Tidal subscription. "
        @"DRM-protected HiFi content falls back to lower quality."];
    qualityNote.textColor = [NSColor tertiaryLabelColor];
    qualityNote.font = [NSFont systemFontOfSize:10];
    [qualityNote.widthAnchor constraintLessThanOrEqualToConstant:380].active = YES;
    addIndentedRow(qualityNote, 36);

    self.replayGainCheckbox = [NSButton checkboxWithTitle:@"Use TIDAL ReplayGain"
                                                   target:self
                                                   action:@selector(replayGainChanged:)];
    addIndentedRow(self.replayGainCheckbox, rowHeight);

    NSTextField *replayGainNote = [NSTextField wrappingLabelWithString:
        @"Turn off if your local files have no ReplayGain tags: with foobar2000's "
        @"ReplayGain processing on, Tidal tracks would otherwise play quieter."];
    replayGainNote.textColor = [NSColor tertiaryLabelColor];
    replayGainNote.font = [NSFont systemFontOfSize:10];
    [replayGainNote.widthAnchor constraintLessThanOrEqualToConstant:380].active = YES;
    addIndentedRow(replayGainNote, 36 + sectionGap);

    // ===== Debug Section =====
    NSTextField *debugLabel = [NSTextField labelWithString:@"Advanced"];
    debugLabel.font = [NSFont systemFontOfSize:11 weight:NSFontWeightMedium];
    debugLabel.textColor = [NSColor secondaryLabelColor];
    addRow(debugLabel, rowHeight);

    self.debugCheckbox = [NSButton checkboxWithTitle:@"Enable debug logging"
                                              target:self
                                              action:@selector(debugChanged:)];
    addIndentedRow(self.debugCheckbox, rowHeight);

    self.dashCheckbox = [NSButton checkboxWithTitle:@"Download LOSSLESS via DASH segments"
                                             target:self
                                             action:@selector(dashChanged:)];
    addIndentedRow(self.dashCheckbox, rowHeight + 4);

    NSTextField *signInDisplayLabel = [NSTextField labelWithString:@"Browser status line:"];
    signInDisplayLabel.font = [NSFont systemFontOfSize:11];
    signInDisplayLabel.textColor = [NSColor labelColor];
    addIndentedRow(signInDisplayLabel, rowHeight - 4);

    self.signInDisplayPopup = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:NO];
    // Order must match tidal::SignInDisplay (Hidden, Email, Username)
    [self.signInDisplayPopup addItemWithTitle:@"Show nothing"];
    [self.signInDisplayPopup addItemWithTitle:@"Show email"];
    [self.signInDisplayPopup addItemWithTitle:@"Show username"];
    [self.signInDisplayPopup setTarget:self];
    [self.signInDisplayPopup setAction:@selector(signInDisplayChanged:)];
    addIndentedRow(self.signInDisplayPopup, rowHeight + sectionGap);

    // ===== Library Section (personal music.hq export) =====
    // Hidden behind tidal.TI_download_on in the fb2k config store; see
    // docs/hidden-options.md. Built only when enabled, so the rows below simply
    // do not advance the layout when the feature is off.
    if (tidal::TidalConfig::isDownloadFeatureEnabled()) {
    NSTextField *libraryLabel = [NSTextField labelWithString:@"Library"];
    libraryLabel.font = [NSFont systemFontOfSize:11 weight:NSFontWeightMedium];
    libraryLabel.textColor = [NSColor secondaryLabelColor];
    addRow(libraryLabel, rowHeight);

    NSStackView *libraryRow = [[NSStackView alloc] init];
    libraryRow.orientation = NSUserInterfaceLayoutOrientationHorizontal;
    libraryRow.spacing = 8;

    self.libraryPathField = [NSTextField labelWithString:@"Not configured"];
    self.libraryPathField.font = [NSFont systemFontOfSize:11];
    self.libraryPathField.textColor = [NSColor secondaryLabelColor];
    self.libraryPathField.lineBreakMode = NSLineBreakByTruncatingMiddle;
    [self.libraryPathField.widthAnchor constraintLessThanOrEqualToConstant:250].active = YES;
    [libraryRow addArrangedSubview:self.libraryPathField];

    NSButton *chooseButton = [NSButton buttonWithTitle:@"Choose…"
                                                target:self
                                                action:@selector(chooseLibraryRoot:)];
    chooseButton.controlSize = NSControlSizeSmall;
    [libraryRow addArrangedSubview:chooseButton];

    NSButton *clearButton = [NSButton buttonWithTitle:@"Clear"
                                               target:self
                                               action:@selector(clearLibraryRoot:)];
    clearButton.controlSize = NSControlSizeSmall;
    [libraryRow addArrangedSubview:clearButton];

    addIndentedRow(libraryRow, rowHeight);

    NSTextField *libraryNote = [NSTextField wrappingLabelWithString:
        @"Enables \"Save to library\" in the playlist context menu: selected tracks "
        @"are downloaded into this folder using the music.hq layout. Leave unset to "
        @"disable the feature."];
    libraryNote.textColor = [NSColor tertiaryLabelColor];
    libraryNote.font = [NSFont systemFontOfSize:10];
    [libraryNote.widthAnchor constraintLessThanOrEqualToConstant:380].active = YES;
    addIndentedRow(libraryNote, 40);

    NSTextField *incomeLabel = [NSTextField labelWithString:@"Intake folder:"];
    incomeLabel.font = [NSFont systemFontOfSize:11];
    incomeLabel.textColor = [NSColor labelColor];
    addIndentedRow(incomeLabel, rowHeight - 4);

    NSStackView *incomeRow = [[NSStackView alloc] init];
    incomeRow.orientation = NSUserInterfaceLayoutOrientationHorizontal;
    incomeRow.spacing = 8;

    self.incomePathField = [NSTextField labelWithString:@"Not configured"];
    self.incomePathField.font = [NSFont systemFontOfSize:11];
    self.incomePathField.textColor = [NSColor secondaryLabelColor];
    self.incomePathField.lineBreakMode = NSLineBreakByTruncatingMiddle;
    [self.incomePathField.widthAnchor constraintLessThanOrEqualToConstant:250].active = YES;
    [incomeRow addArrangedSubview:self.incomePathField];

    NSButton *chooseIncomeButton = [NSButton buttonWithTitle:@"Choose…"
                                                      target:self
                                                      action:@selector(chooseIncomeFolder:)];
    chooseIncomeButton.controlSize = NSControlSizeSmall;
    [incomeRow addArrangedSubview:chooseIncomeButton];

    NSButton *clearIncomeButton = [NSButton buttonWithTitle:@"Clear"
                                                     target:self
                                                     action:@selector(clearIncomeFolder:)];
    clearIncomeButton.controlSize = NSControlSizeSmall;
    [incomeRow addArrangedSubview:clearIncomeButton];

    addIndentedRow(incomeRow, rowHeight);

    NSTextField *incomeNote = [NSTextField wrappingLabelWithString:
        @"Enables \"Save to intake folder\": tracks are saved here in album folders and "
        @"their playlist entries switch to the saved files. Run intake scan to file them."];
    incomeNote.textColor = [NSColor tertiaryLabelColor];
    incomeNote.font = [NSFont systemFontOfSize:10];
    [incomeNote.widthAnchor constraintLessThanOrEqualToConstant:380].active = YES;
    addIndentedRow(incomeNote, 40);
    }  // isDownloadFeatureEnabled

    self.view = container;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    [self loadSettings];
    [self updateAuthUI];
}

- (void)loadSettings {
    // Quality
    JLTidalQuality quality = JLTidalQualityFromCore(tidal::TidalConfig::getPreferredQuality());
    [self.qualityPopup selectItemAtIndex:popupIndexForQuality(quality)];

    // Debug
    self.debugCheckbox.state = tidal::TidalConfig::isDebugLoggingEnabled() ? NSControlStateValueOn : NSControlStateValueOff;

    // DASH experimental toggle
    self.dashCheckbox.state = tidal::TidalConfig::isDASHEnabled() ? NSControlStateValueOn : NSControlStateValueOff;

    self.replayGainCheckbox.state = tidal::TidalConfig::isReplayGainEnabled()
        ? NSControlStateValueOn : NSControlStateValueOff;

    // Browser status line (index order matches tidal::SignInDisplay)
    [self.signInDisplayPopup selectItemAtIndex:tidal::TidalConfig::getSignInDisplay()];

    [self updateLibraryPathField];
    [self updateIncomePathField];
}

- (void)updateLibraryPathField {
    // Not built when the download feature is gated off
    if (!self.libraryPathField) return;

    std::string root = tidal::TidalConfig::getLibraryRoot();
    if (root.empty()) {
        self.libraryPathField.stringValue = @"Not configured";
        self.libraryPathField.textColor = [NSColor secondaryLabelColor];
    } else {
        self.libraryPathField.stringValue = [NSString stringWithUTF8String:root.c_str()];
        self.libraryPathField.textColor = [NSColor labelColor];
    }
}

- (void)updateIncomePathField {
    // Not built when the download feature is gated off
    if (!self.incomePathField) return;

    std::string folder = tidal::TidalConfig::getIncomeFolder();
    if (folder.empty()) {
        self.incomePathField.stringValue = @"Not configured";
        self.incomePathField.textColor = [NSColor secondaryLabelColor];
    } else {
        self.incomePathField.stringValue = [NSString stringWithUTF8String:folder.c_str()];
        self.incomePathField.textColor = [NSColor labelColor];
    }
}

- (void)updateAuthUI {
    JLTidalAuthState state = [[JLTidalAuthService shared] state];
    JLTidalSession *session = [[JLTidalAuthService shared] session];

    // Update profile image
    if (self.cachedProfileImage) {
        self.profileImageView.image = self.cachedProfileImage;
        self.profileImageView.contentTintColor = nil;
    } else {
        if (@available(macOS 11.0, *)) {
            self.profileImageView.image = [NSImage imageWithSystemSymbolName:@"person.circle.fill"
                                                    accessibilityDescription:@"Profile"];
            self.profileImageView.contentTintColor = [NSColor tertiaryLabelColor];
        }
    }

    // Hide token detail label in non-authenticated states; will be re-shown if needed below
    self.tokenStatusLabel.hidden = YES;
    self.signInTypeLabel.hidden = YES;

    // Browser sign-in panel: independent of `state`, so it shows over a
    // signed-in account too (switching from the device code).
    JLTidalAuthService *auth = [JLTidalAuthService shared];
    BOOL browserPending = auth.browserSignInPending;
    BOOL browserExchanging = auth.browserExchangeInFlight;
    NSString *browserMessage = auth.browserSignInMessage;
    self.browserPanel.hidden = !browserPending;
    self.browserPasteField.enabled = !browserExchanging;
    self.browserFinishButton.enabled = !browserExchanging;
    self.browserSpinner.hidden = !browserExchanging;
    if (browserExchanging) {
        [self.browserSpinner startAnimation:nil];
    } else {
        [self.browserSpinner stopAnimation:nil];
    }
    self.browserMessageLabel.stringValue = browserMessage ?: @"";
    self.browserMessageLabel.hidden = browserMessage.length == 0;
    // Shown again below for the states that offer it.
    self.browserButton.hidden = YES;
    self.authButton.hidden = NO;
    self.authButtonRow.orientation = NSUserInterfaceLayoutOrientationHorizontal;
    self.authButtonRow.alignment = NSLayoutAttributeCenterY;

    switch (state) {
        case JLTidalAuthStateIdle:
            self.usernameLabel.stringValue = @"Not signed in";
            self.authStatusLabel.stringValue = @"Sign in to play Tidal music";
            self.authStatusLabel.textColor = [NSColor secondaryLabelColor];
            [self showSignedOutButtonsWhileBrowserPending:browserPending];
            self.userCodeLabel.hidden = YES;
            self.reconnectButton.hidden = YES;
            [self.authSpinner setHidden:YES];
            [self.authSpinner stopAnimation:nil];
            break;

        case JLTidalAuthStateRequestingDeviceCode:
            self.usernameLabel.stringValue = @"Connecting...";
            self.authStatusLabel.stringValue = @"";
            [self.authButton setTitle:@"Sign in with device code (AAC only)"];
            self.authButton.enabled = NO;
            self.userCodeLabel.hidden = YES;
            self.reconnectButton.hidden = YES;
            [self.authSpinner setHidden:NO];
            [self.authSpinner startAnimation:nil];
            break;

        case JLTidalAuthStateWaitingForApproval: {
            NSString *userCode = [[JLTidalAuthService shared] userCode];
            self.usernameLabel.stringValue = @"Enter code at link.tidal.com:";
            self.authStatusLabel.stringValue = @"";
            self.userCodeLabel.stringValue = userCode ?: @"";
            self.userCodeLabel.hidden = NO;
            self.reconnectButton.hidden = YES;
            [self.authButton setTitle:@"Cancel"];
            self.authButton.enabled = YES;
            [self.authSpinner setHidden:NO];
            [self.authSpinner startAnimation:nil];
            break;
        }

        case JLTidalAuthStateExchangingToken:
            self.usernameLabel.stringValue = @"Completing...";
            self.authStatusLabel.stringValue = @"";
            [self.authButton setTitle:@"Sign in with device code (AAC only)"];
            self.authButton.enabled = NO;
            self.userCodeLabel.hidden = YES;
            self.reconnectButton.hidden = YES;
            [self.authSpinner setHidden:NO];
            [self.authSpinner startAnimation:nil];
            break;

        case JLTidalAuthStateAuthenticated: {
            // Show user info
            NSString *displayName = session.username;
            if (!displayName.length && session.userId.length) {
                displayName = [NSString stringWithFormat:@"User %@", session.userId];
            }
            if (!displayName.length) {
                displayName = @"Tidal User";
            }
            self.usernameLabel.stringValue = displayName;

            // Show status with country code
            NSMutableString *status = [NSMutableString stringWithString:@"Signed in"];
            if (session.countryCode.length > 0) {
                [status appendFormat:@" [%@]", session.countryCode];
            }
            if (session.isExpired) {
                [status appendString:@" — Token expired"];
                self.authStatusLabel.textColor = [NSColor systemOrangeColor];
                self.reconnectButton.hidden = NO;
                self.reconnectButton.enabled = YES;
            } else {
                self.authStatusLabel.textColor = [NSColor secondaryLabelColor];
                self.reconnectButton.hidden = YES;
            }
            self.authStatusLabel.stringValue = status;

            // Token detail line: expiry countdown + warning state
            self.tokenStatusLabel.hidden = NO;
            self.tokenStatusLabel.stringValue = [self formatTokenStatus:session];
            if (session.isExpired) {
                self.tokenStatusLabel.textColor = [NSColor systemOrangeColor];
            } else if (session.needsRefresh) {
                self.tokenStatusLabel.textColor = [NSColor systemYellowColor];
            } else {
                self.tokenStatusLabel.textColor = [NSColor tertiaryLabelColor];
            }

            BOOL viaBrowser = session.clientKind == JLTidalClientKindPKCE;
            self.signInTypeLabel.stringValue = viaBrowser
                ? @"Sign-in type: Browser (FLAC)"
                : @"Sign-in type: Device code (AAC only)";
            self.signInTypeLabel.hidden = NO;
            // The device-code session stays until the browser one is stored.
            if (!viaBrowser && !browserPending) {
                [self.browserButton setTitle:@"Switch to browser sign-in"];
                self.browserButton.enabled = YES;
                self.browserButton.hidden = NO;
            }

            [self.authButton setTitle:@"Disconnect"];
            self.authButton.enabled = YES;
            self.userCodeLabel.hidden = YES;
            [self.authSpinner setHidden:YES];
            [self.authSpinner stopAnimation:nil];
            break;
        }

        case JLTidalAuthStateCancelled:
            self.usernameLabel.stringValue = @"Cancelled";
            self.authStatusLabel.stringValue = @"Authentication cancelled";
            self.authStatusLabel.textColor = [NSColor secondaryLabelColor];
            [self showSignedOutButtonsWhileBrowserPending:browserPending];
            self.userCodeLabel.hidden = YES;
            self.reconnectButton.hidden = YES;
            [self.authSpinner setHidden:YES];
            [self.authSpinner stopAnimation:nil];
            break;

        case JLTidalAuthStateError: {
            NSString *error = [[JLTidalAuthService shared] errorMessage] ?: @"Authentication failed";
            self.usernameLabel.stringValue = @"Error";
            self.authStatusLabel.stringValue = error;
            self.authStatusLabel.textColor = [NSColor systemRedColor];
            // Both sign-in buttons, not one "Try Again": a retry is an
            // explicit choice of flow, never a silent drop to the device code.
            [self showSignedOutButtonsWhileBrowserPending:browserPending];
            self.userCodeLabel.hidden = YES;
            self.reconnectButton.hidden = YES;
            [self.authSpinner setHidden:YES];
            [self.authSpinner stopAnimation:nil];
            break;
        }
    }
}

// Signed out: browser sign-in first, device code as the AAC-only fallback.
// While a browser sign-in is pending its panel is the way forward, so both
// are hidden (the panel's Cancel brings them back).
- (void)showSignedOutButtonsWhileBrowserPending:(BOOL)browserPending {
    // One above the other: side by side the two titles are wider than the page.
    self.authButtonRow.orientation = NSUserInterfaceLayoutOrientationVertical;
    self.authButtonRow.alignment = NSLayoutAttributeLeading;
    [self.browserButton setTitle:@"Sign in with browser (FLAC)"];
    self.browserButton.enabled = YES;
    self.browserButton.hidden = browserPending;
    [self.authButton setTitle:@"Sign in with device code (AAC only)"];
    self.authButton.enabled = YES;
    self.authButton.hidden = browserPending;
}

- (NSString *)formatTokenStatus:(JLTidalSession *)session {
    if (!session) return @"";

    NSTimeInterval secondsLeft = [session.expiryDate timeIntervalSinceNow];
    NSString *base;
    if (secondsLeft <= 0) {
        NSTimeInterval ago = -secondsLeft;
        base = [NSString stringWithFormat:@"Token expired %@ ago — playback will fail until reconnect",
                [self formatDuration:ago]];
    } else if (secondsLeft < 300) {
        base = [NSString stringWithFormat:@"Token expires in %@ — refreshing soon",
                [self formatDuration:secondsLeft]];
    } else {
        base = [NSString stringWithFormat:@"Token valid · expires in %@",
                [self formatDuration:secondsLeft]];
    }

    JLTidalAuthService *svc = [JLTidalAuthService shared];
    NSDate *lastAttempt = svc.lastRefreshAttempt;
    if (lastAttempt) {
        NSTimeInterval since = -[lastAttempt timeIntervalSinceNow];
        NSString *whenStr = [self formatDuration:since];
        if (svc.lastRefreshError) {
            base = [base stringByAppendingFormat:@"\nLast refresh: failed %@ ago — %@",
                    whenStr, svc.lastRefreshError];
        } else {
            base = [base stringByAppendingFormat:@"\nLast refresh: ok %@ ago", whenStr];
        }
    }
    return base;
}

- (NSString *)formatDuration:(NSTimeInterval)seconds {
    if (seconds < 0) seconds = 0;
    long s = (long)seconds;
    long h = s / 3600;
    long m = (s % 3600) / 60;
    long sec = s % 60;
    if (h > 0) {
        return [NSString stringWithFormat:@"%ldh %ldm", h, m];
    } else if (m > 0) {
        return [NSString stringWithFormat:@"%ldm %lds", m, sec];
    } else {
        return [NSString stringWithFormat:@"%lds", sec];
    }
}

- (void)authStateChanged:(NSNotification *)notification {
    dispatch_async(dispatch_get_main_queue(), ^{
        [self updateAuthUI];
    });
}

- (void)authButtonClicked:(id)sender {
    JLTidalAuthState state = [[JLTidalAuthService shared] state];

    if (state == JLTidalAuthStateAuthenticated) {
        [[JLTidalAuthService shared] signOut];
        self.cachedProfileImage = nil;
    } else if (state == JLTidalAuthStateWaitingForApproval ||
               state == JLTidalAuthStateRequestingDeviceCode) {
        [[JLTidalAuthService shared] cancelAuthentication];
    } else {
        [[JLTidalAuthService shared] startAuthenticationWithCompletion:^(BOOL success, NSError *error) {
            if (!success && error) {
                tidal::logError([[NSString stringWithFormat:@"Auth failed: %@", error.localizedDescription] UTF8String]);
            }
        }];
    }
}

- (void)reconnectButtonClicked:(id)sender {
    // Show reconnecting state
    self.reconnectButton.enabled = NO;
    self.authStatusLabel.stringValue = @"Reconnecting...";
    self.authStatusLabel.textColor = [NSColor secondaryLabelColor];
    [self.authSpinner setHidden:NO];
    [self.authSpinner startAnimation:nil];

    tidal::logInfo("Reconnect: starting token refresh");

    // Try refreshing the token first
    __weak typeof(self) weakSelf = self;
    [[JLTidalAuthService shared] refreshTokenForced:YES completion:^(BOOL success) {
        dispatch_async(dispatch_get_main_queue(), ^{
            typeof(self) strongSelf = weakSelf;
            if (!strongSelf) return;

            if (success) {
                tidal::logInfo("Reconnect: token refreshed successfully");
                // State was already Authenticated, so setState: won't fire a notification.
                // Must update UI explicitly.
                [strongSelf updateAuthUI];
                return;
            }

            // The outage that makes the user click Reconnect is usually the
            // same outage that makes the refresh fail, so wiping the session
            // here turned a self-healing state into a full re-pairing -- on a
            // network that cannot complete a device flow either. Only a
            // rejected grant is worth discarding the tokens for.
            if (![[JLTidalAuthService shared] lastRefreshWasTerminal]) {
                NSString *detail = [[JLTidalAuthService shared] lastRefreshError] ?: @"unknown error";
                tidal::logInfo([[NSString stringWithFormat:
                                 @"Reconnect: refresh failed transiently (%@); keeping the session",
                                 detail] UTF8String]);
                [strongSelf updateAuthUI];
                return;
            }

            // A browser session signs in with the browser again; dropping it
            // to the device code would silently cap it at AAC.
            JLTidalSession *rejected = [[JLTidalAuthService shared] session];
            if (rejected.clientKind == JLTidalClientKindPKCE) {
                tidal::logInfo("Reconnect: refresh token rejected, starting the browser sign-in");
                [[JLTidalAuthService shared] signOut];
                [[JLTidalAuthService shared] beginBrowserSignIn];
                [strongSelf updateAuthUI];
                return;
            }

            {
                // Refresh rejected - sign out cleanly, then start full OAuth flow
                tidal::logInfo("Reconnect: refresh token rejected, starting full OAuth flow");
                [[JLTidalAuthService shared] signOut];
                [[JLTidalAuthService shared] startAuthenticationWithCompletion:^(BOOL authSuccess, NSError *error) {
                    dispatch_async(dispatch_get_main_queue(), ^{
                        typeof(self) strongSelf2 = weakSelf;
                        if (!strongSelf2) return;
                        if (!authSuccess) {
                            tidal::logError([[NSString stringWithFormat:@"Reconnect auth failed: %@",
                                             error.localizedDescription ?: @"unknown"] UTF8String]);
                            // Ensure UI recovers from "Reconnecting..." state
                            [strongSelf2 updateAuthUI];
                        }
                    });
                }];
            }
        });
    }];
}

- (void)browserButtonClicked:(id)sender {
    self.browserPasteField.stringValue = @"";
    if ([[JLTidalAuthService shared] beginBrowserSignIn]) {
        [self.view.window makeFirstResponder:self.browserPasteField];
    }
    [self updateAuthUI];
}

- (void)browserFinishClicked:(id)sender {
    JLTidalAuthService *auth = [JLTidalAuthService shared];
    if (!auth.browserSignInPending || auth.browserExchangeInFlight) return;
    __weak typeof(self) weakSelf = self;
    [auth finishBrowserSignInWithPastedText:self.browserPasteField.stringValue
                                 completion:^(BOOL success, NSString *message) {
        typeof(self) strongSelf = weakSelf;
        if (!strongSelf) return;
        if (success) {
            strongSelf.browserPasteField.stringValue = @"";
        }
        [strongSelf updateAuthUI];
    }];
    [self updateAuthUI];
}

- (void)browserCancelClicked:(id)sender {
    self.browserPasteField.stringValue = @"";
    [[JLTidalAuthService shared] cancelBrowserSignIn];
    [self updateAuthUI];
}

- (void)qualityChanged:(id)sender {
    NSInteger index = [self.qualityPopup indexOfSelectedItem];
    tidal::TidalConfig::setPreferredQuality(JLTidalCoreQuality(qualityForPopupIndex(index)));
}

- (void)debugChanged:(id)sender {
    bool enabled = (self.debugCheckbox.state == NSControlStateValueOn);
    tidal::TidalConfig::setDebugLoggingEnabled(enabled);
}

- (void)signInDisplayChanged:(id)sender {
    tidal::TidalConfig::setSignInDisplay((int)self.signInDisplayPopup.indexOfSelectedItem);
    // The browser panel refreshes its status line on this notification.
    [[NSNotificationCenter defaultCenter] postNotificationName:JLTidalAuthStateDidChangeNotification
                                                        object:nil];
}

- (void)chooseLibraryRoot:(id)sender {
    NSOpenPanel *panel = [NSOpenPanel openPanel];
    panel.canChooseFiles = NO;
    panel.canChooseDirectories = YES;
    panel.canCreateDirectories = YES;
    panel.allowsMultipleSelection = NO;
    panel.message = @"Choose the music library root (e.g. music.hq)";
    if ([panel runModal] == NSModalResponseOK && panel.URL.path.length > 0) {
        tidal::TidalConfig::setLibraryRoot(std::string(panel.URL.path.UTF8String));
        [self updateLibraryPathField];
    }
}

- (void)clearLibraryRoot:(id)sender {
    tidal::TidalConfig::setLibraryRoot("");
    [self updateLibraryPathField];
}

- (void)chooseIncomeFolder:(id)sender {
    NSOpenPanel *panel = [NSOpenPanel openPanel];
    panel.canChooseFiles = NO;
    panel.canChooseDirectories = YES;
    panel.canCreateDirectories = YES;
    panel.allowsMultipleSelection = NO;
    panel.message = @"Choose intake's income folder";
    std::string current = tidal::TidalConfig::getIncomeFolder();
    if (!current.empty()) {
        panel.directoryURL = [NSURL fileURLWithPath:[NSString stringWithUTF8String:current.c_str()]
                                        isDirectory:YES];
    }
    if ([panel runModal] == NSModalResponseOK && panel.URL.path.length > 0) {
        tidal::TidalConfig::setIncomeFolder(std::string(panel.URL.path.UTF8String));
        [self updateIncomePathField];
    }
}

- (void)clearIncomeFolder:(id)sender {
    tidal::TidalConfig::setIncomeFolder("");
    [self updateIncomePathField];
}

- (void)replayGainChanged:(id)sender {
    bool enabled = (self.replayGainCheckbox.state == NSControlStateValueOn);
    tidal::TidalConfig::setReplayGainEnabled(enabled);
    if (enabled) {
        // Stored info cannot be restored without re-reading it; playback picks
        // the values up at open, and Reload info brings them back elsewhere.
        tidal::logInfo("TIDAL ReplayGain on: applies from the next track opened");
        return;
    }
    // Stored info carries the values the info reader wrote; clear them now
    // rather than waiting for each track to be read again.
    try {
        size_t changed = tidal::stripStoredTidalReplayGain();
        tidal::logInfo([[NSString stringWithFormat:@"TIDAL ReplayGain off: cleared stored values on %zu track(s)",
                         changed] UTF8String]);
    } catch (const std::exception &e) {
        tidal::logError((std::string("TIDAL ReplayGain off: could not clear stored values: ") + e.what()).c_str());
    }
}

- (void)dashChanged:(id)sender {
    bool enabled = (self.dashCheckbox.state == NSControlStateValueOn);
    tidal::TidalConfig::setDASHEnabled(enabled);
    // Stream cache may hold pre-DASH entries — clear so the next play re-resolves
    // and picks up DASH-vs-direct selection based on the new setting.
    tidal::sharedStreamCache().clear();
}

- (void)showComponentInfo:(NSButton *)sender {
    JLShowComponentInfo(sender, JLComponentInfoRows());
}

@end
