//
//  SimPlaylistBehaviorPreferences.mm
//  foo_simplaylist_mac
//
//  The Behavior page under SimPlaylist's in Preferences (S47): what the list does, in two cards side by side, Behavior
//  (playback, clicks on links, the library selection, Finder, troubleshooting) and Browsing and Search, laid out by
//  UI/SimPlaylistPrefsPage. Both cards were on SimPlaylist's page before; every key, default, debounce and notification is
//  as there. link_click is new.
//

#import "SimPlaylistBehaviorPreferences.h"

#import "../Core/SimPlaylistNotifications.h"
#import "../fb2k_sdk.h"
#import "../../../../shared/PreferencesCommon.h"
#include "Bridge.h"
#include "simplaylist/BrowsingPrefs.h"
#include "simplaylist/PanelHostParams.h"
#include "simplaylist/PrefsEditors.h"
#include "simplaylist/PrefsText.h"
#include "../Core/CoreNames.h"
#include "../Integration/ComponentInfo.h"
#include "../Integration/HostServices.h"
#include "../Integration/PlaylistPolicies.h"
#include "../Integration/PlayRouterService.h"
#include "../Integration/SDKGuard.h"
#import "SimPlaylistPrefsPage.h"

// UI/SimPlaylistPrefsPage lays the page out, SDK-free, from core's rows; the core says what each stores and whom it tells
// (core/simplaylist/PrefsPages.h) and edits the sort pattern (PrefsEditors.h). This controller connects them. Opening the
// page writes nothing (P9-D8).
@interface SimPlaylistBehaviorPreferencesController () <NSTextFieldDelegate, SimPlaylistBehaviorPageActions>
@property (nonatomic, strong) SimPlaylistPrefsControls *controls;
@end

@implementation SimPlaylistBehaviorPreferencesController {
    std::shared_ptr<LibrarySortEditor> _sorting;
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (void)loadView {
    NSView *page = [SimPlaylistPrefsPage newPage];
    self.view = [SimPlaylistPrefsPage scrollViewForPage:page];
    SimPlaylistPrefsControls *c = [SimPlaylistPrefsPage buildBehaviorInto:page target:self];
    _controls = c;

    c.librarySortPatternField.delegate = self;
    __weak SimPlaylistBehaviorPreferencesController *weakSelf = self;
    // A copy: a save that waits may outlive the page.
    const PrefsRow pattern = *findRow(behaviorPrefsPage(), prefs_row::kLibrarySortPattern);
    _sorting = LibrarySortEditor::make(simplaylist::hostExecutor(), {
        .stored = [pattern] { return pattern.readPattern(simplaylist::hostSettings()); },
        .store = [pattern](const std::string &text) { pattern.writePattern(simplaylist::hostSettings(), text); },
        .sort = [] { simplaylist::sortLibrarySelection(); },
        .showText = [weakSelf] { [weakSelf showSortPattern]; },
        .showStates = [weakSelf] { [weakSelf showSortPatternState]; },
    });

    [self loadSettings];

    // The play router's event (p7-design K4): the switch as it is now, whoever changed it (jl_search's prompt, a band's
    // Turn On, another component).
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(browsingModeApplied:)
                                                 name:SimPlaylistBrowsingChangedNotification
                                               object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(settingsChanged:)
                                                 name:SimPlaylistSettingsChangedNotification
                                               object:nil];
}

- (void)loadSettings {
    [_controls showSettingsFrom:simplaylist::hostSettings()];
    _sorting->load(_controls.sortLibrarySelectionCheckbox.state == NSControlStateValueOn);
}

- (void)settingChanged:(NSControl *)control {
    const PrefsRow *const row = [_controls storeSettingOf:control into:simplaylist::hostSettings()];
    if (!row) return;
    switch (row->tell) {
        case Tell::Settings:
            [[NSNotificationCenter defaultCenter] postNotificationName:SimPlaylistSettingsChangedNotification object:nil];
            break;
        case Tell::Redraw:
            [[NSNotificationCenter defaultCenter] postNotificationName:SimPlaylistRedrawNeededNotification object:nil];
            break;
        case Tell::SortLibrary:
            _sorting->enable(_controls.sortLibrarySelectionCheckbox.state == NSControlStateValueOn);
            simplaylist::sortLibrarySelection();
            break;
        case Tell::Browsing:
        case Tell::Nobody:
            break;
    }
}

- (void)preserveQueueChanged:(id)sender { [self settingChanged:sender]; }
- (void)keepPlayingPlaylistChanged:(id)sender { [self settingChanged:sender]; }
- (void)linkClickChanged:(id)sender { [self settingChanged:sender]; }
- (void)sortLibrarySelectionChanged:(id)sender { [self settingChanged:sender]; }
- (void)finderOpenBehaviorChanged:(id)sender { [self settingChanged:sender]; }
- (void)dragToFinderMoveChanged:(id)sender { [self settingChanged:sender]; }
- (void)debugRenderingChanged:(id)sender { [self settingChanged:sender]; }
- (void)searchEngineChanged:(id)sender { [self settingChanged:sender]; }
- (void)searchModeChanged:(id)sender { [self settingChanged:sender]; }
- (void)searchSplitLocalChanged:(id)sender { [self settingChanged:sender]; }

#pragma mark - Browsing and Search (S20, U2-2)

- (void)browsingModeApplied:(NSNotification *)notification {
    [_controls showSetting:SimPlaylistPrefsBrowsingId ofStore:simplaylist::hostSettings()];
}

// The router stores the switch and applies it one hop later (K4), the path jl_search's [Turn On Browsing] takes too.
- (void)browsingChanged:(id)sender {
    simplaylist::storeBrowsingMode(browsingModeOfBox(_controls.browsingCheckbox.state == NSControlStateValueOn));
}

// The search strip's menu changes these two while the page is open.
- (void)settingsChanged:(NSNotification *)notification {
    [_controls showSetting:@"search_mode" ofStore:simplaylist::hostSettings()];
    [_controls showSetting:@"search_split_local" ofStore:simplaylist::hostSettings()];
}

- (void)copyPanelLine:(const std::string &)line {
    NSPasteboard *pasteboard = [NSPasteboard generalPasteboard];
    [pasteboard clearContents];
    [pasteboard setString:@(line.c_str()) forType:NSPasteboardTypeString];
}

- (void)copySearchPanelLine:(id)sender {
    [self copyPanelLine:simplaylist::searchLayoutLine()];
}

- (void)copyBrowserPanelLine:(id)sender {
    [self copyPanelLine:simplaylist::roleLayoutLine(simplaylist::PanelRole::Browser)];
}

- (void)copyNowPlayingPanelLine:(id)sender {
    [self copyPanelLine:simplaylist::roleLayoutLine(simplaylist::PanelRole::NowPlaying)];
}

- (void)copyFileInfoPanelLine:(id)sender {
    [self copyPanelLine:simplaylist::fileInfoLayoutLine()];
}

#pragma mark - The library sort pattern

- (void)showSortPattern {
    _controls.librarySortPatternField.stringValue = jl::ns(_sorting->text());
}

- (void)showSortPatternState {
    _controls.librarySortPatternField.enabled = _sorting->enabled();
    [_controls showPatternLine:_sorting->line() inRow:_controls.librarySortNoteRow];
}

// A text that the field shows otherwise than it is stored isn't a change.
- (void)takeSortPattern {
    NSString *text = _controls.librarySortPatternField.stringValue;
    if (![text isEqualToString:jl::ns(_sorting->text())]) _sorting->take(jl::str(text));
}

- (void)controlTextDidChange:(NSNotification *)notification {
    if (notification.object != _controls.librarySortPatternField) return;
    [self takeSortPattern];
    _sorting->typed(_sorting->text());
}

- (void)controlTextDidEndEditing:(NSNotification *)notification {
    if (notification.object != _controls.librarySortPatternField) return;
    [self takeSortPattern];
    _sorting->editingEnded();
}

// The note row's button (P11-2). The field's editing ends first, so its field editor can't put the old text back.
- (void)replacePatternTypo:(id)sender {
    NSTextField *field = _controls.librarySortPatternField;
    if (sender != _controls.librarySortNoteRow.replaceButton || !field.enabled) return;
    if (field.currentEditor) [field.window makeFirstResponder:nil];
    [self takeSortPattern];
    _sorting->replaceTypo();
}

- (void)showComponentInfo:(NSButton *)sender {
    JLShowComponentInfo(sender, JLComponentInfoRows());
}

#if SIMPLAYLIST_PROBE
- (SimPlaylistPrefsControls *)probeControls {
    return _controls;
}
#endif

@end

#pragma mark - Preferences Page Registration

namespace {

// SimPlaylist's own page, the parent (UI/SimPlaylistPreferences.mm).
const GUID guid_simplaylist_preferences =
    { 0x8a9e2c41, 0x3b7d, 0x4f52, { 0x9e, 0x1a, 0x5c, 0x8b, 0x3d, 0x6f, 0x4e, 0x2a } };

const GUID guid_simplaylist_behavior =
    { 0x9279f7a9, 0x2f15, 0x46e0, { 0xa7, 0x8b, 0xc5, 0xf7, 0x9d, 0x1d, 0x5b, 0x79 } };

// Beside Columns and Custom Columns (UI/SimPlaylistCustomColumnsPreferences.mm), of their priority, so foobar2000 sorts
// the three by name: Behavior first.
class simplaylist_behavior_page : public preferences_page_v2 {
public:
    const char* get_name() override {
        return simplaylist::prefs_text::kBehaviorPageTitle;
    }

    GUID get_guid() override {
        return guid_simplaylist_behavior;
    }

    GUID get_parent_guid() override {
        return guid_simplaylist_preferences;
    }

    double get_sort_priority() override {
        return 0;
    }

    service_ptr instantiate() override {
        return fb2k::wrapNSObject([[SimPlaylistBehaviorPreferencesController alloc] init]);
    }
};

FB2K_SERVICE_FACTORY(simplaylist_behavior_page);

} // namespace

void SimPlaylistShowBehaviorPage(void) {
    simplaylist::runGuarded("Opening SimPlaylist's Behavior preferences", ^{
        auto uiControl = ui_control::get();
        if (uiControl.is_valid()) uiControl->show_preferences(guid_simplaylist_behavior);
    });
}
