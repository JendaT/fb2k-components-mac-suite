//
//  SimPlaylistPreferences.mm
//  foo_simplaylist_mac
//
//  Preferences page for SimPlaylist, what the list looks like: cards in two to four columns as the pane's width allows
//  (p9-design P9-4, P10-2), laid out by UI/SimPlaylistPrefsPage. What the list does is on the Behavior page
//  (UI/SimPlaylistBehaviorPreferences.mm, S47).
//

#import "SimPlaylistPreferences.h"
#import "../Core/AlbumArtCache.h"
#import "../Core/SimPlaylistNotifications.h"
#import "../Core/GroupPresetStore.h"
#import "../fb2k_sdk.h"
#import "../../../../shared/PreferencesCommon.h"
#include "Bridge.h"
#include "simplaylist/PrefsEditors.h"
#include "simplaylist/PrefsText.h"
#include "simplaylist/fb2k/PrefsTracks.h"
#include "../Core/CoreNames.h"
#include "../Integration/ComponentInfo.h"
#include "../Integration/HostServices.h"
#include "../Integration/SDKGuard.h"
#import "../Integration/ShellDependency.h"
#include "../Integration/ShellTrialService.h"
#import "../Integration/WelcomeCoordinator.h"
#import "SimPlaylistPrefsPage.h"

#include <cmath>

// UI/SimPlaylistPrefsPage lays the page out, SDK-free, from core's rows; the core says what each stores and whom it tells
// (core/simplaylist/PrefsPages.h) and edits the patterns (PrefsEditors.h). This controller connects them. Opening the page
// writes nothing (P9-D8).
@interface SimPlaylistPreferencesController () <NSTextFieldDelegate, NSMenuDelegate, SimPlaylistPrefsPageActions>
@property (nonatomic, strong) SimPlaylistPrefsControls *controls;
@end

static void tellPanels(Tell tell) {
    if (tell != Tell::Settings && tell != Tell::Redraw) return;
    [[NSNotificationCenter defaultCenter]
        postNotificationName:tell == Tell::Settings ? SimPlaylistSettingsChangedNotification : SimPlaylistRedrawNeededNotification
                      object:nil];
}

static NSString *nsText(const std::string &text) {
    return [NSString stringWithUTF8String:text.c_str()] ?: @"";
}

// A trial record's time as the card and the Back confirmation show it: the date and the time, in the user's format.
static std::string shellDateText(int64_t seconds) {
    if (seconds <= 0) return std::string();
    NSDateFormatter *formatter = [[NSDateFormatter alloc] init];
    formatter.dateStyle = NSDateFormatterMediumStyle;
    formatter.timeStyle = NSDateFormatterShortStyle;
    NSString *text = [formatter stringFromDate:[NSDate dateWithTimeIntervalSince1970:(NSTimeInterval)seconds]];
    return text.UTF8String ?: "";
}

// Try JL Shell's install gate: jl_dependency's, which the page asks to refresh once it is in a window (P9-L). The gate
// starts its 2 s poll of another component's install only from an update with a window, and the refresh the page asks as
// it opens runs before it has one; the manager's refresh then posts its state, the gate updates with its window and the
// poll starts. A subclass here, as shared/jl_dependency stays byte for byte origin/main's (P9-D16). Reads only.
@interface SimPlaylistShellGate : JLDependencyGate <SimPlaylistPrefsSizedView>
@end

@implementation SimPlaylistShellGate {
    JLDependencyManager *_dependency;
}

- (instancetype)initWithFrame:(NSRect)frame manager:(JLDependencyManager *)manager {
    if ((self = [super initWithFrame:frame manager:manager])) _dependency = manager;
    return self;
}

- (void)refreshInWindow {
    [_dependency refresh];
}
@end

@implementation SimPlaylistPreferencesController {
    std::shared_ptr<PresetEditor> _editor;
    ArtSizeDrag _artDrag;
    std::vector<LinePlaylist> _linePlaylists;     // Layout Lines' pop-up's items
    // Try JL Shell (P9-10)
    SimPlaylistShellGate *_shellGate;             // made the first time the card shows it, kept while the page lives
    simplaylist::ShellCardNotice _shellNotice;    // this page's last switch or restore, until the page closes
    std::string _shellNoticeReason;
    BOOL _shellLayoutQueued;                      // a layout after a gate change is on its way
#if SIMPLAYLIST_PROBE
    std::optional<simplaylist::ShellCardInputs> _probeShellInputs;
    std::optional<bool> _probeShellGate;          // nullopt: as jl_dependency says
#endif
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (void)loadView {
    // Cards in two to four columns as the pane's width allows (P10-2), in a scroll view for a preferences window shorter
    // than the page or narrower than two columns (N14). The scroll view fits the columns whenever the host sets its frame.
    NSView *page = [SimPlaylistPrefsPage newPage];
    self.view = [SimPlaylistPrefsPage scrollViewForPage:page];
    SimPlaylistPrefsControls *c = [SimPlaylistPrefsPage buildInto:page target:self];
    _controls = c;

    c.headerPatternField.delegate = self;
    c.subgroupPatternField.delegate = self;
    c.groupPatternField.delegate = self;
    c.layoutLinePlaylistPopup.menu.delegate = self;  // -menuNeedsUpdate:
    __weak SimPlaylistPreferencesController *weakSelf = self;
    _editor = PresetEditor::make(presetStore(), simplaylist::hostExecutor(), {
        .preview = [](std::string_view pattern) { return patternPreview(pattern); },
        .saved = [](bool stored) {
            if (!stored) FB2K_console_formatter() << "[SimPlaylist] Group presets not saved";
            tellPanels(Tell::Settings);
        },
        .showTexts = [weakSelf] { [weakSelf showPatternTexts]; },
        .showStates = [weakSelf] { [weakSelf showPatternStates]; },
    });

    // Load current settings
    [self loadSettings];

    // Try JL Shell (P9-10): its mode from the trial's files, and the gate's refresh. Reads only (P9-D8): no network, no
    // write. Then the gate's changes as an install goes on lay it out again, and so does a switch from the install's
    // restart question (P17).
    [self layoutShellCardRefreshingGate:YES];
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(shellDependencyChanged:)
                                                 name:JLDependencyStateDidChange
                                               object:simplaylistShellDependency()];
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(shellSwitchedFromInstall:)
                                                 name:SimPlaylistShellSwitchedNotification
                                               object:simplaylistShellDependency()];
}

- (void)loadSettings {
    presetStore().load();  // sets a damaged list aside, which the editor leaves to the first save
    _editor->load();
    [_controls.presetPopup removeAllItems];
    for (const std::string &name : _editor->names()) [_controls.presetPopup addItemWithTitle:jl::ns(name)];
    if (_controls.presetPopup.numberOfItems > 0) [_controls.presetPopup selectItemAtIndex:(NSInteger)_editor->active()];

    [self refreshArtCacheSize];
    [_controls showSettingsFrom:simplaylist::hostSettings()];
    [_controls enableSettingsForSelectedStyles];
    [self reloadLayoutLinePlaylists];
}

// Z7 (p8-design 4.6): the welcome sheet on this page's window, preselected from the values as they are now. At its end the
// controls of the keys it writes (the style, the row and tile sizes; the page has no control of the mode since P9-1) are
// read again as -loadSettings reads them:
// the page isn't refreshed otherwise while open (D198). Only those: a whole -loadSettings would put the stored group
// presets back into the pattern fields, over an edit whose debounced save is still due.
- (void)showWelcomeSheet:(id)sender {
    __weak SimPlaylistPreferencesController *weakSelf = self;
    simplaylist::showWelcomeFromPreferences(self.view.window, ^{
        [weakSelf reloadWelcomeSheetControls];
    });
}

- (void)reloadWelcomeSheetControls {
    for (NSString *key in @[ @"display_size", @"display_style", @"linked_display_style", @"search_display_style",
                             @"radio_display_style", @"rows_group_headers", @"grid_tile_size" ]) {
        [_controls showSetting:key ofStore:simplaylist::hostSettings()];
    }
    [_controls enableSettingsForSelectedStyles];
}

// Every playlist in tab order, the active one selected. Items go through the menu, as two playlists can share a name and
// -addItemWithTitle: keeps only one of a title. Copy Line is off with no playlist.
- (void)reloadLayoutLinePlaylists {
    NSPopUpButton *popup = _controls.layoutLinePlaylistPopup;
    [popup.menu removeAllItems];
    LinePlaylists found = linePlaylists();
    _linePlaylists = std::move(found.playlists);
    for (const LinePlaylist &playlist : _linePlaylists) {
        [popup.menu addItemWithTitle:jl::ns(playlist.name) action:nil keyEquivalent:@""];
    }
    if (found.active) [popup selectItemAtIndex:(NSInteger)*found.active];
    _controls.layoutLineCopyButton.enabled = !_linePlaylists.empty();
}

// Playlists come, go and are renamed while the page is open: read again as the pop-up opens, the chosen one kept while it is
// there.
- (void)menuNeedsUpdate:(NSMenu *)menu {
    NSPopUpButton *popup = _controls.layoutLinePlaylistPopup;
    if (menu != popup.menu) return;
    const NSInteger item = popup.indexOfSelectedItem;
    const std::string chosen = item >= 0 && item < (NSInteger)_linePlaylists.size() ? _linePlaylists[(std::size_t)item].line : "";
    [self reloadLayoutLinePlaylists];
    for (std::size_t i = 0; i < _linePlaylists.size(); i++) {
        if (_linePlaylists[i].line == chosen) [popup selectItemAtIndex:(NSInteger)i];   // the line has the playlist's GUID
    }
}

// The selected playlist's layout line on the general pasteboard, as plain text.
- (void)copyLayoutLine:(id)sender {
    const NSInteger item = _controls.layoutLinePlaylistPopup.indexOfSelectedItem;
    if (item < 0 || item >= (NSInteger)_linePlaylists.size()) return;
    NSPasteboard *pasteboard = [NSPasteboard generalPasteboard];
    [pasteboard clearContents];
    [pasteboard setString:jl::ns(_linePlaylists[(std::size_t)item].line) forType:NSPasteboardTypeString];
}

#pragma mark - The group presets

- (NSTextField *)fieldOf:(PatternField)field {
    switch (field) {
        case PatternField::Header: return _controls.headerPatternField;
        case PatternField::Group: return _controls.groupPatternField;
        case PatternField::Subgroup: return _controls.subgroupPatternField;
    }
}

- (std::optional<PatternField>)patternFieldOf:(id)control {
    for (const PatternField field : kPatternFields) {
        if (control == [self fieldOf:field]) return field;
    }
    return std::nullopt;
}

- (void)showPatternTexts {
    for (const PatternField field : kPatternFields) [self fieldOf:field].stringValue = jl::ns(_editor->text(field));
    _controls.groupPatternCheckbox.state = _editor->ticked() ? NSControlStateValueOn : NSControlStateValueOff;
}

- (void)showPatternStates {
    _controls.groupPatternCheckbox.enabled = _editor->boxEnabled();
    _controls.groupPatternField.enabled = _editor->enabled(PatternField::Group);
    [_controls showPatternLine:_editor->line(PatternField::Header) inRow:_controls.headerPatternNoteRow];
    [_controls showPatternLine:_editor->line(PatternField::Subgroup) inRow:_controls.subgroupPatternNoteRow];
    [_controls showPatternLine:_editor->line(PatternField::Group) inRow:_controls.groupPatternNoteRow];
}

// What the fields and the box hold, for the editor. A text that the field shows otherwise
// than it is stored isn't a change.
- (void)takePatterns {
    for (const PatternField field : kPatternFields) {
        NSString *text = [self fieldOf:field].stringValue;
        if (![text isEqualToString:jl::ns(_editor->text(field))]) _editor->take(field, jl::str(text));
    }
    _editor->takeTick(_controls.groupPatternCheckbox.state == NSControlStateValueOn);
}

// The group pattern's field may be about to be disabled: an edit in it ends first, which saves it if it changed.
- (void)endEditingOf:(NSTextField *)field {
    if (field.currentEditor) [field.window makeFirstResponder:nil];
}

- (void)presetChanged:(id)sender {
    const NSInteger index = _controls.presetPopup.indexOfSelectedItem;
    if (index < 0 || (std::size_t)index == _editor->active()) return;
    [self endEditingOf:_controls.groupPatternField];
    [self takePatterns];
    _editor->choose((std::size_t)index);
}

- (void)groupPatternEnabledChanged:(id)sender {
    const bool ticked = _controls.groupPatternCheckbox.state == NSControlStateValueOn;
    [self endEditingOf:_controls.groupPatternField];
    [self takePatterns];
    _editor->tick(ticked);
}

- (void)controlTextDidChange:(NSNotification *)notification {
    const std::optional<PatternField> field = [self patternFieldOf:notification.object];
    if (!field) return;
    [self takePatterns];
    _editor->typed(*field, _editor->text(*field));
}

- (void)controlTextDidEndEditing:(NSNotification *)notification {
    const std::optional<PatternField> field = [self patternFieldOf:notification.object];
    if (!field) return;
    [self takePatterns];
    _editor->editingEnded(*field);
}

// A note row's button (P11-2). The field's editing ends first, so its field editor can't put the old text back.
- (void)replacePatternTypo:(id)sender {
    std::optional<PatternField> field;
    if (sender == _controls.headerPatternNoteRow.replaceButton) field = PatternField::Header;
    if (sender == _controls.groupPatternNoteRow.replaceButton) field = PatternField::Group;
    if (sender == _controls.subgroupPatternNoteRow.replaceButton) field = PatternField::Subgroup;
    if (!field || ![self fieldOf:*field].enabled) return;
    [self endEditingOf:[self fieldOf:*field]];
    [self takePatterns];
    _editor->replaceTypo(*field);
}

#pragma mark - Album art

- (void)refreshArtCacheSize {
    __weak SimPlaylistPreferencesController *weakSelf = self;
    [[AlbumArtCache sharedCache] artStoreBytesWithCompletion:^(uint64_t bytes) {
        weakSelf.controls.artCacheSizeLabel.stringValue = jl::ns(coverCacheText(bytes));
    }];
}

- (void)clearArtCache:(id)sender {
    __weak SimPlaylistPreferencesController *weakSelf = self;
    [[AlbumArtCache sharedCache] clearArtStoreWithCompletion:^{
        [weakSelf refreshArtCacheSize];
    }];
}

// The slider is continuous, and every step previews in the panels: a change of art size costs them a derive and a draw, no
// detection. The last step, on mouse-up, is what stays.
- (void)albumArtSizeChanged:(id)sender {
    const NSEventType type = NSApp.currentEvent.type;
    const NSInteger size = _controls.albumArtSizeSlider.integerValue;
    _controls.albumArtSizeLabel.stringValue = jl::ns(artSizeText(size));
    _artDrag.change(simplaylist::hostSettings(), size,
                    type == NSEventTypeLeftMouseDown || type == NSEventTypeLeftMouseDragged);
    tellPanels(Tell::Settings);
}

#pragma mark - The other settings

- (void)settingChanged:(NSControl *)control {
    const PrefsRow *const row = [_controls storeSettingOf:control into:simplaylist::hostSettings()];
    if (!row) return;
    [_controls enableSettingsForSelectedStyles];
    tellPanels(row->tell);
}

- (void)inlineAlbumSpacingChanged:(id)sender { [self settingChanged:sender]; }
- (void)headerStyleChanged:(id)sender { [self settingChanged:sender]; }
- (void)nowPlayingShadingChanged:(id)sender { [self settingChanged:sender]; }
- (void)showFirstSubgroupChanged:(id)sender { [self settingChanged:sender]; }
- (void)hideSingleSubgroupChanged:(id)sender { [self settingChanged:sender]; }
- (void)dimParenthesesChanged:(id)sender { [self settingChanged:sender]; }
- (void)showGroupDurationChanged:(id)sender { [self settingChanged:sender]; }
- (void)displaySizeChanged:(id)sender { [self settingChanged:sender]; }
- (void)headerSizeChanged:(id)sender { [self settingChanged:sender]; }
- (void)headerAccentChanged:(id)sender { [self settingChanged:sender]; }
- (void)groupHeaderSpacingChanged:(id)sender { [self settingChanged:sender]; }
- (void)glassBackgroundChanged:(id)sender { [self settingChanged:sender]; }
- (void)albumColorsChanged:(id)sender { [self settingChanged:sender]; }
- (void)queueDisplayStyleChanged:(id)sender { [self settingChanged:sender]; }
- (void)displayStyleChanged:(id)sender { [self settingChanged:sender]; }
- (void)linkedDisplayStyleChanged:(id)sender { [self settingChanged:sender]; }
- (void)searchDisplayStyleChanged:(id)sender { [self settingChanged:sender]; }
- (void)radioDisplayStyleChanged:(id)sender { [self settingChanged:sender]; }
- (void)rowsGroupHeadersChanged:(id)sender { [self settingChanged:sender]; }
- (void)gridTileSizeChanged:(id)sender { [self settingChanged:sender]; }

- (void)showComponentInfo:(NSButton *)sender {
    JLShowComponentInfo(sender, JLComponentInfoRows());
}

#pragma mark - Try JL Shell (P9-10)

// What the card goes by: the trial's files (ShellTrialFiles' facts: state.txt, and UI-Layout.txt and the saved copy read
// and hashed, at most 64 KiB each; nothing written, no folder made), whether jl_shell resolves and its loaded version,
// the profile folder, and this page's last action. In probe builds, the probe's inputs when it set some.
- (simplaylist::ShellCardInputs)shellCardInputs {
#if SIMPLAYLIST_PROBE
    if (_probeShellInputs) return *_probeShellInputs;
#endif
    simplaylist::ShellCardInputs inputs;
    const simplaylist::ShellTrialFacts facts = simplaylist::shellTrialFiles().facts();
    inputs.mode = simplaylist::shellTrialMode(facts);
    inputs.shellResolves = simplaylist::shellElementResolves();
    inputs.shellVersion = simplaylist::loadedShellVersion().value_or(std::string());
    if (facts.record) {
        inputs.switchedAt = shellDateText(facts.record->switchedAt);
        inputs.hasRecord = true;
        inputs.savedExisted = facts.record->existed;
    }
    inputs.layoutPresent = facts.layout != simplaylist::ShellFileState::Absent;
    inputs.layoutReason = facts.layoutReason;
    inputs.profile = simplaylist::shellProfileForDisplay();
    inputs.notice = _shellNotice;
    inputs.noticeReason = _shellNoticeReason;
    return inputs;
}

// Whether the card shows the install gate: whenever jl_dependency needs it (missing, older than the minimum version,
// working, waiting for a restart, failed, busy elsewhere, or the note after an install). refresh asks the manager to look
// at the disk, the lock and the service again, which only reads; otherwise its state as it last posted, so laying out
// after a change it posted doesn't make it post again.
- (BOOL)shellGateWantedRefreshing:(BOOL)refresh {
    JLDependencyManager *dependency = simplaylistShellDependency();
    BOOL needed = refresh ? [dependency needsGate]
                          : (dependency.state != jl_dep::GateState::Available || dependency.installedNote != nil);
#if SIMPLAYLIST_PROBE
    if (_probeShellGate) needed = *_probeShellGate;
#endif
    return needed;
}

// The gate when the card shows it, made the first time, then the same view.
- (NSView *)shellGateRefreshing:(BOOL)refresh {
    if (![self shellGateWantedRefreshing:refresh]) return nil;
    JLDependencyManager *dependency = simplaylistShellDependency();
    if (!_shellGate) {
        const CGFloat width = [SimPlaylistPrefsPage shellCardInnerWidth];
        _shellGate = [[SimPlaylistShellGate alloc] initWithFrame:NSMakeRect(0, 0, width, 62) manager:dependency];
    }
    return _shellGate;
}

// The card laid out again from the inputs, the gate when it shows, and the shell's default panels as they resolve now
// (its drawing dashes the ones that don't, P16).
- (void)layoutShellCardRefreshingGate:(BOOL)refresh {
    if (!_controls) return;
    const simplaylist::ShellCardInputs inputs = [self shellCardInputs];
    NSView *gate = [self shellGateRefreshing:refresh];
    const std::string help = simplaylist::shellTrialHelpText(inputs.profile, simplaylist::shellWayBackCopies(inputs));
    [_controls layoutShellCard:simplaylist::shellCardRow(inputs)
                          help:nsText(help)
                          gate:gate
                      elements:simplaylist::resolvedShellElements()];
}

// The manager posts each change of the gate's state, every step of a download included: on the next turn, after the gate
// has updated itself, once however many came, the card is laid out again when the gate comes, goes or changes its height.
// Nothing else on the card goes by the gate.
- (void)shellDependencyChanged:(NSNotification *)notification {
    if (_shellLayoutQueued) return;
    _shellLayoutQueued = YES;
    __weak SimPlaylistPreferencesController *weakSelf = self;
    dispatch_async(dispatch_get_main_queue(), ^{
        SimPlaylistPreferencesController *me = weakSelf;
        if (!me) return;
        me->_shellLayoutQueued = NO;
        const BOOL wanted = [me shellGateWantedRefreshing:NO];
        NSView *shown = me->_controls.shellGate;
        if (wanted && shown && shown == me->_shellGate &&
            std::fabs(std::ceil([me->_shellGate preferredHeight]) - NSHeight(shown.frame)) < 0.5) {
            return;
        }
        if (!wanted && !shown) return;
        [me layoutShellCardRefreshingGate:NO];
    });
}

// An alert as a sheet on the Preferences window, then whether its first button was chosen. With no window the page isn't
// showing, and nothing is asked or done.
- (void)runShellAlert:(NSAlert *)alert then:(void (^)(BOOL first))then {
    NSWindow *window = self.view.window;
    if (!window) return;
    [alert beginSheetModalForWindow:window
                  completionHandler:^(NSModalResponse response) {
                      if (then) then(response == NSAlertFirstButtonReturn);
                  }];
}

- (void)showShellFailureTitled:(const char *)title text:(const std::string &)text {
    NSAlert *alert = [[NSAlert alloc] init];
    alert.alertStyle = NSAlertStyleWarning;
    alert.messageText = @(title);
    alert.informativeText = nsText(text);
    [self runShellAlert:alert then:nil];
}

// [Switch to JL Shell…]: the confirmation, with the way back by hand (N8) for the switch about to run, which saves
// UI-Layout.txt when it's there and records that it wasn't otherwise, then the switch.
- (void)switchToShell:(id)sender {
    const simplaylist::ShellCardInputs inputs = [self shellCardInputs];
    NSAlert *alert = [[NSAlert alloc] init];
    alert.messageText = @(simplaylist::prefs_text::kSwitchConfirmTitle);
    alert.informativeText = nsText(simplaylist::shellSwitchConfirmText(inputs.profile, inputs.layoutPresent));
    [alert addButtonWithTitle:@(simplaylist::prefs_text::kSwitchConfirmButton)];
    [alert addButtonWithTitle:@(simplaylist::prefs_text::kCancelButton)];
    __weak SimPlaylistPreferencesController *weakSelf = self;
    [self runShellAlert:alert then:^(BOOL confirmed) {
        if (confirmed) [weakSelf performShellSwitch];
    }];
}

// The switch with the bare `jl_shell` line, then foobar2000's own restart (ShellTrialService's
// performShellSwitchAndRestart, shared with the install's restart question). The restart only resolving is all
// main_restart() tells; on false the card says to quit and reopen. Anything but Done is said in a sheet, and the card
// shows the mode the files then read as.
- (void)performShellSwitch {
    using Result = simplaylist::ShellTrialFiles::Outcome::Result;
    const simplaylist::ShellSwitchResult result = simplaylist::performShellSwitchAndRestart();
    _shellNotice = result.restartFailed ? simplaylist::ShellCardNotice::SwitchedRestartFailed
                                        : simplaylist::ShellCardNotice::None;
    _shellNoticeReason.clear();
    if (result.outcome.result != Result::Done) {
        [self showShellFailureTitled:simplaylist::prefs_text::kSwitchFailedTitle
                                text:simplaylist::shellSwitchFailureText(result.outcome.reason,
                                                                         result.outcome.layoutChanged)];
    }
    [self layoutShellCardRefreshingGate:NO];
}

// The install's restart question switched, or tried to (P17, R2): the card goes by the files again, with the note when
// the restart didn't run. The manager has already said anything that didn't end Done, on the sheet's window. Laid out
// here and not through shellDependencyChanged:, which skips a layout while the gate keeps its height, as it does here:
// the gate still waits for the restart.
- (void)shellSwitchedFromInstall:(NSNotification *)notification {
    const BOOL restartFailed = [notification.userInfo[SimPlaylistShellSwitchRestartFailedKey] boolValue];
    _shellNotice = restartFailed ? simplaylist::ShellCardNotice::SwitchedRestartFailed : simplaylist::ShellCardNotice::None;
    _shellNoticeReason.clear();
    [self layoutShellCardRefreshingGate:NO];
}

// [Back to My Layout…]: the confirmation, naming what is kept first (nothing when UI-Layout.txt is missing), then the
// restore.
- (void)backToMyLayout:(id)sender {
    const simplaylist::ShellCardInputs inputs = [self shellCardInputs];
    NSAlert *alert = [[NSAlert alloc] init];
    alert.messageText = @(simplaylist::prefs_text::kBackConfirmTitle);
    alert.informativeText = nsText(
        simplaylist::shellBackConfirmText(inputs.mode, inputs.switchedAt, inputs.savedExisted, inputs.layoutPresent));
    [alert addButtonWithTitle:@(simplaylist::prefs_text::kBackConfirmButton)];
    [alert addButtonWithTitle:@(simplaylist::prefs_text::kCancelButton)];
    __weak SimPlaylistPreferencesController *weakSelf = self;
    [self runShellAlert:alert then:^(BOOL confirmed) {
        if (confirmed) [weakSelf performShellRestore];
    }];
}

// The restore (ShellTrialFiles, P9-9, N17), then the restart. A restore whose state.txt couldn't be removed has put the
// layout back all the same: the card says so and still offers the restart (RecordNotRemoved).
- (void)performShellRestore {
    using Result = simplaylist::ShellTrialFiles::Outcome::Result;
    simplaylist::ShellTrialFiles files = simplaylist::shellTrialFiles();
    const simplaylist::ShellTrialFiles::Outcome outcome = files.restoreLayout();
    _shellNotice = simplaylist::ShellCardNotice::None;
    _shellNoticeReason.clear();
    if (outcome.result == Result::Done) {
        if (!simplaylist::restartForShellTrial()) _shellNotice = simplaylist::ShellCardNotice::RestoredRestartFailed;
    } else if (outcome.result == Result::RecordNotRemoved) {
        _shellNotice = simplaylist::ShellCardNotice::RecordNotRemoved;
        _shellNoticeReason = outcome.reason;
    } else {
        [self showShellFailureTitled:simplaylist::prefs_text::kBackFailedTitle
                                text:simplaylist::shellBackFailureText(outcome.reason, outcome.layoutChanged)];
    }
    [self layoutShellCardRefreshingGate:NO];
}

// [Restart foobar2000], after a restore that left state.txt behind.
- (void)restartForShell:(id)sender {
    if (!simplaylist::restartForShellTrial()) {
        _shellNotice = simplaylist::ShellCardNotice::RestoredRestartFailed;
        _shellNoticeReason.clear();
    }
    [self layoutShellCardRefreshingGate:NO];
}

// Finder with the saved copy selected, or its folder when the copy isn't there. Reads only.
- (void)revealShellSavedLayout {
    const std::string profile = simplaylist::shellTrialProfileDirectory();
    if (profile.empty()) return;
    const simplaylist::ShellTrialFiles files(profile);
    NSFileManager *manager = [NSFileManager defaultManager];
    for (const std::string &path : {files.savedPath(), files.folderPath(), profile}) {
        NSString *candidate = nsText(path);
        if (![manager fileExistsAtPath:candidate]) continue;
        [[NSWorkspace sharedWorkspace] activateFileViewerSelectingURLs:@[ [NSURL fileURLWithPath:candidate] ]];
        return;
    }
}

- (void)showSavedLayout:(id)sender {
    [self revealShellSavedLayout];
}

// BackupDamaged's [Show in Finder]: the copy that doesn't match, in its folder.
- (void)showShellFolder:(id)sender {
    [self revealShellSavedLayout];
}

#if SIMPLAYLIST_PROBE
- (SimPlaylistPrefsControls *)probeControls {
    return _controls;
}

- (void)probeShowShellCardInputs:(const simplaylist::ShellCardInputs *)inputs gate:(int)gate {
    if (inputs) {
        _probeShellInputs = *inputs;
    } else {
        _probeShellInputs.reset();
    }
    if (gate < 0) {
        _probeShellGate.reset();
    } else {
        _probeShellGate = gate == 1;
    }
    [self layoutShellCardRefreshingGate:NO];
}

- (simplaylist::ShellCardInputs)probeShellCardInputs {
    return [self shellCardInputs];
}

- (BOOL)probeShellGateWanted {
    return [self shellGateWantedRefreshing:NO];
}
#endif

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

NSString *SimPlaylistPreferencesPageGUIDString(void) {
    return @(pfc::print_guid(guid_simplaylist_preferences).c_str());
}
