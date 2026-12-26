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
#include "tidal/AccountPanel.h"
#include "tidal/PreferencesText.h"
#include "tidal/fb2k/TidalConfig.h"
#include "tidal/fb2k/TidalPreferences.h"
#import "../Core/SharedStreamCache.h"
#import "../../../../shared/PreferencesCommon.h"
#import "../../../../shared/mac/Services.h"
#include "../Integration/ComponentInfo.h"

using jl::ns;
using jl::str;
using tidal::AccountView;
namespace prefs = tidal::prefs;

static NSColor *colorOf(AccountView::Tone tone) {
    switch (tone) {
        case AccountView::Tone::Normal: return [NSColor secondaryLabelColor];
        case AccountView::Tone::Faint: return [NSColor tertiaryLabelColor];
        case AccountView::Tone::Bad: return [NSColor systemRedColor];
        case AccountView::Tone::Warning: return [NSColor systemYellowColor];
        case AccountView::Tone::Alarm: return [NSColor systemOrangeColor];
    }
}

/// Hidden, with its last text, when there is none.
static void showText(NSTextField *label, const std::optional<std::string> &text) {
    label.hidden = !text;
    if (text) label.stringValue = ns(*text);
}

static void showButton(NSButton *button, const std::optional<AccountView::Button> &look) {
    button.hidden = !look;
    if (!look) return;
    button.title = ns(look->title);
    button.enabled = look->isEnabled;
}

static void showSpinner(NSProgressIndicator *spinner, bool isBusy) {
    spinner.hidden = !isBusy;
    if (isBusy) [spinner startAnimation:nil];
    else [spinner stopAnimation:nil];
}

static void showFolder(NSTextField *field, const std::string &folder) {
    field.stringValue = folder.empty() ? @(prefs::kNoFolder) : ns(folder);
    field.textColor = folder.empty() ? [NSColor secondaryLabelColor] : [NSColor labelColor];
}

/// Nil when cancelled.
static NSString *pickFolder(const char *message, const std::string &start) {
    NSOpenPanel *panel = [NSOpenPanel openPanel];
    panel.canChooseFiles = NO;
    panel.canChooseDirectories = YES;
    panel.canCreateDirectories = YES;
    panel.allowsMultipleSelection = NO;
    panel.message = @(message);
    if (!start.empty()) panel.directoryURL = [NSURL fileURLWithPath:ns(start) isDirectory:YES];
    return [panel runModal] == NSModalResponseOK && panel.URL.path.length > 0 ? panel.URL.path : nil;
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

// Token countdown timer
@property (nonatomic, strong) NSTimer *tokenStatusTimer;
@end

@implementation JLTidalPreferencesController {
    std::unique_ptr<tidal::AccountPanel> _account;
}

- (void)dealloc {
    [_tokenStatusTimer invalidate];
}

- (void)viewWillAppear {
    [super viewWillAppear];
    [self.tokenStatusTimer invalidate];
    __weak typeof(self) weakSelf = self;
    self.tokenStatusTimer = [NSTimer scheduledTimerWithTimeInterval:std::chrono::duration<double>(tidal::kAccountUpdateInterval).count()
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
    NSTextField *title = JLCreatePreferencesTitle(@(prefs::kTitle));
    addRow(title, 30);
    JLAddPreferencesInfoButton(container, title, self, @selector(showComponentInfo:));

    // ===== Account Section =====
    NSTextField *accountLabel = [NSTextField labelWithString:@(prefs::kAccount)];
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

    self.authStatusLabel = [NSTextField labelWithString:@""];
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

    self.reconnectButton = [NSButton buttonWithTitle:@(prefs::kReconnect)
                                              target:self
                                              action:@selector(reconnectButtonClicked:)];
    self.reconnectButton.hidden = YES;
    [authButtonRow addArrangedSubview:self.reconnectButton];

    self.browserButton = [NSButton buttonWithTitle:@""
                                            target:self
                                            action:@selector(browserButtonClicked:)];
    [authButtonRow addArrangedSubview:self.browserButton];

    self.authButton = [NSButton buttonWithTitle:@""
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

    NSTextField *browserInstruction = [NSTextField wrappingLabelWithString:@(prefs::kBrowserHelp)];
    browserInstruction.font = [NSFont systemFontOfSize:11];
    browserInstruction.textColor = [NSColor labelColor];
    browserInstruction.preferredMaxLayoutWidth = 380;
    [browserInstruction.widthAnchor constraintLessThanOrEqualToConstant:380].active = YES;
    [self.browserPanel addArrangedSubview:browserInstruction];

    self.browserPasteField = [NSTextField textFieldWithString:@""];
    self.browserPasteField.placeholderString = @(prefs::kPastePlaceholder);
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
    self.browserFinishButton = [NSButton buttonWithTitle:@(prefs::kFinishBrowser)
                                                  target:self
                                                  action:@selector(browserFinishClicked:)];
    [browserButtonRow addArrangedSubview:self.browserFinishButton];
    self.browserCancelButton = [NSButton buttonWithTitle:@(prefs::kCancelBrowser)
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
    NSTextField *qualityLabel = [NSTextField labelWithString:@(prefs::kQuality)];
    qualityLabel.font = [NSFont systemFontOfSize:11 weight:NSFontWeightMedium];
    qualityLabel.textColor = [NSColor secondaryLabelColor];
    addRow(qualityLabel, rowHeight);

    self.qualityPopup = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:NO];
    for (const prefs::QualityChoice &choice : prefs::kQualities) [self.qualityPopup addItemWithTitle:@(choice.title)];
    [self.qualityPopup setTarget:self];
    [self.qualityPopup setAction:@selector(qualityChanged:)];
    addIndentedRow(self.qualityPopup, rowHeight + 4);

    NSTextField *qualityNote = [NSTextField wrappingLabelWithString:@(prefs::kQualityNote)];
    qualityNote.textColor = [NSColor tertiaryLabelColor];
    qualityNote.font = [NSFont systemFontOfSize:10];
    [qualityNote.widthAnchor constraintLessThanOrEqualToConstant:380].active = YES;
    addIndentedRow(qualityNote, 36);

    self.replayGainCheckbox = [NSButton checkboxWithTitle:@(prefs::kReplayGain)
                                                   target:self
                                                   action:@selector(replayGainChanged:)];
    addIndentedRow(self.replayGainCheckbox, rowHeight);

    NSTextField *replayGainNote = [NSTextField wrappingLabelWithString:@(prefs::kReplayGainNote)];
    replayGainNote.textColor = [NSColor tertiaryLabelColor];
    replayGainNote.font = [NSFont systemFontOfSize:10];
    [replayGainNote.widthAnchor constraintLessThanOrEqualToConstant:380].active = YES;
    addIndentedRow(replayGainNote, 36 + sectionGap);

    // ===== Debug Section =====
    NSTextField *debugLabel = [NSTextField labelWithString:@(prefs::kAdvanced)];
    debugLabel.font = [NSFont systemFontOfSize:11 weight:NSFontWeightMedium];
    debugLabel.textColor = [NSColor secondaryLabelColor];
    addRow(debugLabel, rowHeight);

    self.debugCheckbox = [NSButton checkboxWithTitle:@(prefs::kDebugLog)
                                              target:self
                                              action:@selector(debugChanged:)];
    addIndentedRow(self.debugCheckbox, rowHeight);

    self.dashCheckbox = [NSButton checkboxWithTitle:@(prefs::kDash)
                                             target:self
                                             action:@selector(dashChanged:)];
    addIndentedRow(self.dashCheckbox, rowHeight + 4);

    NSTextField *signInDisplayLabel = [NSTextField labelWithString:@(prefs::kStatusLine)];
    signInDisplayLabel.font = [NSFont systemFontOfSize:11];
    signInDisplayLabel.textColor = [NSColor labelColor];
    addIndentedRow(signInDisplayLabel, rowHeight - 4);

    self.signInDisplayPopup = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:NO];
    for (const char *choice : prefs::kStatusLines) [self.signInDisplayPopup addItemWithTitle:@(choice)];
    [self.signInDisplayPopup setTarget:self];
    [self.signInDisplayPopup setAction:@selector(signInDisplayChanged:)];
    addIndentedRow(self.signInDisplayPopup, rowHeight + sectionGap);

    // ===== Library Section (personal music.hq export) =====
    // Hidden behind tidal.TI_download_on in the fb2k config store; see
    // docs/hidden-options.md. Built only when enabled, so the rows below simply
    // do not advance the layout when the feature is off.
    if (tidal::TidalConfig::isDownloadFeatureEnabled()) {
    NSTextField *libraryLabel = [NSTextField labelWithString:@(prefs::kLibrary)];
    libraryLabel.font = [NSFont systemFontOfSize:11 weight:NSFontWeightMedium];
    libraryLabel.textColor = [NSColor secondaryLabelColor];
    addRow(libraryLabel, rowHeight);

    NSStackView *libraryRow = [[NSStackView alloc] init];
    libraryRow.orientation = NSUserInterfaceLayoutOrientationHorizontal;
    libraryRow.spacing = 8;

    self.libraryPathField = [NSTextField labelWithString:@(prefs::kNoFolder)];
    self.libraryPathField.font = [NSFont systemFontOfSize:11];
    self.libraryPathField.textColor = [NSColor secondaryLabelColor];
    self.libraryPathField.lineBreakMode = NSLineBreakByTruncatingMiddle;
    [self.libraryPathField.widthAnchor constraintLessThanOrEqualToConstant:250].active = YES;
    [libraryRow addArrangedSubview:self.libraryPathField];

    NSButton *chooseButton = [NSButton buttonWithTitle:@(prefs::kChoose)
                                                target:self
                                                action:@selector(chooseLibraryRoot:)];
    chooseButton.controlSize = NSControlSizeSmall;
    [libraryRow addArrangedSubview:chooseButton];

    NSButton *clearButton = [NSButton buttonWithTitle:@(prefs::kClear)
                                               target:self
                                               action:@selector(clearLibraryRoot:)];
    clearButton.controlSize = NSControlSizeSmall;
    [libraryRow addArrangedSubview:clearButton];

    addIndentedRow(libraryRow, rowHeight);

    NSTextField *libraryNote = [NSTextField wrappingLabelWithString:@(prefs::kLibraryNote)];
    libraryNote.textColor = [NSColor tertiaryLabelColor];
    libraryNote.font = [NSFont systemFontOfSize:10];
    [libraryNote.widthAnchor constraintLessThanOrEqualToConstant:380].active = YES;
    addIndentedRow(libraryNote, 40);

    NSTextField *incomeLabel = [NSTextField labelWithString:@(prefs::kIntake)];
    incomeLabel.font = [NSFont systemFontOfSize:11];
    incomeLabel.textColor = [NSColor labelColor];
    addIndentedRow(incomeLabel, rowHeight - 4);

    NSStackView *incomeRow = [[NSStackView alloc] init];
    incomeRow.orientation = NSUserInterfaceLayoutOrientationHorizontal;
    incomeRow.spacing = 8;

    self.incomePathField = [NSTextField labelWithString:@(prefs::kNoFolder)];
    self.incomePathField.font = [NSFont systemFontOfSize:11];
    self.incomePathField.textColor = [NSColor secondaryLabelColor];
    self.incomePathField.lineBreakMode = NSLineBreakByTruncatingMiddle;
    [self.incomePathField.widthAnchor constraintLessThanOrEqualToConstant:250].active = YES;
    [incomeRow addArrangedSubview:self.incomePathField];

    NSButton *chooseIncomeButton = [NSButton buttonWithTitle:@(prefs::kChoose)
                                                      target:self
                                                      action:@selector(chooseIncomeFolder:)];
    chooseIncomeButton.controlSize = NSControlSizeSmall;
    [incomeRow addArrangedSubview:chooseIncomeButton];

    NSButton *clearIncomeButton = [NSButton buttonWithTitle:@(prefs::kClear)
                                                     target:self
                                                     action:@selector(clearIncomeFolder:)];
    clearIncomeButton.controlSize = NSControlSizeSmall;
    [incomeRow addArrangedSubview:clearIncomeButton];

    addIndentedRow(incomeRow, rowHeight);

    NSTextField *incomeNote = [NSTextField wrappingLabelWithString:@(prefs::kIntakeNote)];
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
    __weak typeof(self) weakSelf = self;
    _account = std::make_unique<tidal::AccountPanel>(
        [JLTidalAuthService shared].flow, jl::makeExecutor(), jl::makeClock(),
        tidal::AccountPanel::Host{.show = [weakSelf] { [weakSelf showAccount]; },
                                  .clearPasted = [weakSelf] { weakSelf.browserPasteField.stringValue = @""; }});
    [self showAccount];
}

- (void)loadSettings {
    const auto box = [](bool isOn) { return isOn ? NSControlStateValueOn : NSControlStateValueOff; };
    [self.qualityPopup selectItemAtIndex:(NSInteger)prefs::qualityIndex(tidal::TidalConfig::getPreferredQuality())];
    self.debugCheckbox.state = box(tidal::TidalConfig::isDebugLoggingEnabled());
    self.dashCheckbox.state = box(tidal::TidalConfig::isDASHEnabled());
    self.replayGainCheckbox.state = box(tidal::TidalConfig::isReplayGainEnabled());
    [self.signInDisplayPopup selectItemAtIndex:tidal::TidalConfig::getSignInDisplay()];
    [self showFolders];
}

/// The fields are nil while downloads are off.
- (void)showFolders {
    showFolder(self.libraryPathField, tidal::TidalConfig::getLibraryRoot());
    showFolder(self.incomePathField, tidal::TidalConfig::getIncomeFolder());
}

#pragma mark - Account

- (void)updateAuthUI {
    _account->update();
}

- (void)showAccount {
    const AccountView &view = _account->view();
    self.usernameLabel.stringValue = ns(view.name);
    self.authStatusLabel.stringValue = ns(view.status);
    self.authStatusLabel.textColor = colorOf(view.statusTone);
    showText(self.tokenStatusLabel, view.token);
    self.tokenStatusLabel.textColor = colorOf(view.tokenTone);
    showText(self.signInTypeLabel, view.kind);
    showText(self.userCodeLabel, view.userCode);
    showSpinner(self.authSpinner, view.isBusy);

    showButton(self.reconnectButton, view.reconnect);
    showButton(self.browserButton, view.browser);
    showButton(self.authButton, view.account);
    self.authButtonRow.orientation = view.isStacked ? NSUserInterfaceLayoutOrientationVertical : NSUserInterfaceLayoutOrientationHorizontal;
    self.authButtonRow.alignment = view.isStacked ? NSLayoutAttributeLeading : NSLayoutAttributeCenterY;

    self.browserPanel.hidden = !view.isPasting;
    self.browserPasteField.enabled = !view.isExchanging;
    self.browserFinishButton.enabled = !view.isExchanging;
    showSpinner(self.browserSpinner, view.isExchanging);
    showText(self.browserMessageLabel, view.message);
}

- (void)authButtonClicked:(id)sender {
    _account->pressAccount();
}

- (void)reconnectButtonClicked:(id)sender {
    _account->pressReconnect();
}

- (void)browserButtonClicked:(id)sender {
    if (_account->pressBrowser()) [self.view.window makeFirstResponder:self.browserPasteField];
}

- (void)browserFinishClicked:(id)sender {
    _account->finishBrowser(str(self.browserPasteField.stringValue));
}

- (void)browserCancelClicked:(id)sender {
    _account->cancelBrowser();
}

#pragma mark - Settings

- (void)qualityChanged:(id)sender {
    const NSInteger index = self.qualityPopup.indexOfSelectedItem;
    if (index >= 0) tidal::TidalConfig::setPreferredQuality(prefs::kQualities.at((std::size_t)index).quality);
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
    if (NSString *folder = pickFolder(prefs::kPickLibrary, "")) tidal::TidalConfig::setLibraryRoot(str(folder));
    [self showFolders];
}

- (void)clearLibraryRoot:(id)sender {
    tidal::TidalConfig::setLibraryRoot("");
    [self showFolders];
}

- (void)chooseIncomeFolder:(id)sender {
    if (NSString *folder = pickFolder(prefs::kPickIntake, tidal::TidalConfig::getIncomeFolder())) tidal::TidalConfig::setIncomeFolder(str(folder));
    [self showFolders];
}

- (void)clearIncomeFolder:(id)sender {
    tidal::TidalConfig::setIncomeFolder("");
    [self showFolders];
}

- (void)replayGainChanged:(id)sender {
    tidal::changeReplayGain(self.replayGainCheckbox.state == NSControlStateValueOn);
}

- (void)dashChanged:(id)sender {
    tidal::changeDash(self.dashCheckbox.state == NSControlStateValueOn, tidal::sharedStreamCache());
}

- (void)showComponentInfo:(NSButton *)sender {
    JLShowComponentInfo(sender, JLComponentInfoRows());
}

@end
