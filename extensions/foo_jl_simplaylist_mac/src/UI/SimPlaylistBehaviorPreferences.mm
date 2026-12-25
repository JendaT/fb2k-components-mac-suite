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

#import "../Core/ConfigHelper.h"
#import "../Core/SimPlaylistNotifications.h"
#import "../fb2k_sdk.h"
#import "../../../../shared/PreferencesCommon.h"
#include "simplaylist/BrowsingPrefs.h"
#include "simplaylist/PanelHostParams.h"
#include "simplaylist/PatternWarnings.h"
#include "simplaylist/PrefsRules.h"
#include "simplaylist/PrefsText.h"
#include "../Core/CoreNames.h"
#include "../Integration/ComponentInfo.h"
#include "../Integration/LibrarySelectionSort.h"
#include "../Integration/PlayRouterService.h"
#include "../Integration/SDKGuard.h"
#include "../Integration/SimPlaylistSettingsLoader.h"
#import "SimPlaylistPreferences.h"
#import "SimPlaylistPrefsCards.h"
#import "SimPlaylistPrefsPage.h"

using simplaylist::prefs_cards::selectClampedItem;

// UI/SimPlaylistPrefsPage lays the page out, SDK-free; this controller loads the values, saves and handles the controls.
// Opening the page writes nothing (P9-D8): loading only reads, and the sort pattern field's end of editing saves only what
// differs from what's stored.
@interface SimPlaylistBehaviorPreferencesController () <NSTextFieldDelegate, SimPlaylistBehaviorPageActions>
@property (nonatomic, strong) SimPlaylistPrefsControls *controls;
@property (nonatomic, strong) NSButton *debugRenderingCheckbox;
@property (nonatomic, strong) NSButton *dragToFinderMoveCheckbox;
@property (nonatomic, strong) NSButton *preserveQueueCheckbox;
@property (nonatomic, strong) NSButton *keepPlayingPlaylistCheckbox;
@property (nonatomic, strong) NSPopUpButton *linkClickPopup;  // link_click (S47)
@property (nonatomic, strong) NSButton *sortLibrarySelectionCheckbox;
@property (nonatomic, strong) NSTextField *librarySortPatternField;
@property (nonatomic, strong) NSTextField *librarySortNote;  // or the pattern's typo warning
// The library sort pattern the selection was last sorted by from here, or as stored when the page opened (N14).
@property (nonatomic, copy) NSString *librarySortPatternApplied;
@property (nonatomic, strong) SimPlaylistPatternNoteRow *librarySortNoteRow;  // under the note (P11-2)
@property (nonatomic, strong) NSPopUpButton *finderOpenBehaviorPopup;
@property (nonatomic, strong) NSButton *browsingCheckbox;         // jl.browsing.enabled (S20, core/simplaylist/BrowsingPrefs.h)
@property (nonatomic, strong) NSPopUpButton *searchEnginePopup;  // search_engine
@property (nonatomic, strong) NSPopUpButton *searchModePopup;         // search_mode (S43, K2)
@property (nonatomic, strong) NSButton *searchSplitLocalCheckbox;  // search_split_local (S43, K5)
@end

@implementation SimPlaylistBehaviorPreferencesController

- (void)dealloc {
    // performSelector:afterDelay: keeps a pending save alive on the run loop; firing it after the page closes would
    // touch dead fields.
    [NSObject cancelPreviousPerformRequestsWithTarget:self];
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (void)loadView {
    NSView *page = [SimPlaylistPrefsPage newPage];
    self.view = [SimPlaylistPrefsPage scrollViewForPage:page];
    SimPlaylistPrefsControls *c = [SimPlaylistPrefsPage buildBehaviorInto:page target:self];
    _controls = c;

    _preserveQueueCheckbox = c.preserveQueueCheckbox;
    _keepPlayingPlaylistCheckbox = c.keepPlayingPlaylistCheckbox;
    _linkClickPopup = c.linkClickPopup;
    _sortLibrarySelectionCheckbox = c.sortLibrarySelectionCheckbox;
    _librarySortPatternField = c.librarySortPatternField;
    _librarySortNote = c.librarySortNote;
    _librarySortNoteRow = c.librarySortNoteRow;
    _finderOpenBehaviorPopup = c.finderOpenBehaviorPopup;
    _dragToFinderMoveCheckbox = c.dragToFinderMoveCheckbox;
    _debugRenderingCheckbox = c.debugRenderingCheckbox;
    _browsingCheckbox = c.browsingCheckbox;
    _searchEnginePopup = c.searchEnginePopup;
    _searchModePopup = c.searchModePopup;
    _searchSplitLocalCheckbox = c.searchSplitLocalCheckbox;

    _librarySortPatternField.delegate = self;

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
    // Browsing and Search (S20): the switch as the key reads, and the engine. Reads; writes nothing.
    [self refreshBrowsingCheckbox];
    selectClampedItem(_searchEnginePopup,
                      simplaylist::searchEngineItem(simplaylist_config::getConfigInt(
                          simplaylist_config::kSearchEngine, simplaylist_config::kDefaultSearchEngine)));
    [self refreshSearchControls];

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

    [_linkClickPopup selectItemAtIndex:simplaylist::acceptedLinkClick(simplaylist_config::getConfigInt(
                                           simplaylist_config::kLinkClick, simplaylist_config::kDefaultLinkClick))];

    bool sortLibrarySelection = simplaylist_config::getConfigBool(
        simplaylist_config::kSortLibrarySelection,
        simplaylist_config::kDefaultSortLibrarySelection);
    _sortLibrarySelectionCheckbox.state = sortLibrarySelection ? NSControlStateValueOn : NSControlStateValueOff;
    std::string librarySortPattern = simplaylist_config::getConfigString(
        simplaylist_config::kLibrarySelectionSortPattern,
        simplaylist_config::kDefaultLibrarySelectionSortPattern);
    _librarySortPatternField.stringValue = @(librarySortPattern.c_str()) ?: @"";
    _librarySortPatternField.enabled = simplaylist::librarySortFieldEnabled(sortLibrarySelection);
    _librarySortPatternApplied = [self librarySortPatternOfField];
    [self refreshLibrarySortNote];

    // Load Finder-open behavior
    int64_t finderBehavior = simplaylist_config::getConfigInt(
        simplaylist_config::kFinderOpenBehavior,
        simplaylist_config::kDefaultFinderOpenBehavior);
    selectClampedItem(_finderOpenBehaviorPopup, finderBehavior);
}

#pragma mark - Browsing and Search (S20, U2-2)

// The checkbox as the key reads (core/simplaylist/BrowsingPrefs.h: checked at 1 only). Reads; writes nothing.
- (void)refreshBrowsingCheckbox {
    const int64_t mode = simplaylist_config::getSharedConfigInt(jl_router::kModeKey, 0);
    _browsingCheckbox.state = simplaylist::browsingBoxChecked(mode) ? NSControlStateValueOn : NSControlStateValueOff;
}

- (void)browsingModeApplied:(NSNotification *)notification {
    [self refreshBrowsingCheckbox];
}

// A click: 1 or 0 into jl.browsing.enabled, then the router applies it one hop later (K4), through storeBrowsingMode, the
// path jl_search's [Turn On Browsing] takes too (design 4.2).
- (void)browsingChanged:(id)sender {
    const bool checked = _browsingCheckbox.state == NSControlStateValueOn;
    simplaylist::storeBrowsingMode(simplaylist::browsingModeOfBox(checked));
}

// The engine's key alone; Local reads it at its next search and drops the other engine's index then (S30).
- (void)searchEngineChanged:(id)sender {
    simplaylist_config::setConfigInt(simplaylist_config::kSearchEngine, _searchEnginePopup.indexOfSelectedItem == 1 ? 1 : 0);
}

// The search mode and Local's split (S43, K2 and K5) as a jl_search element reads them. Reads; writes nothing.
- (void)refreshSearchControls {
    selectClampedItem(_searchModePopup, (int64_t)simplaylist::loadSearchMode());
    _searchSplitLocalCheckbox.state = simplaylist::loadSearchSplitLocal() ? NSControlStateValueOn : NSControlStateValueOff;
}

// The search strip's menu changes the same two while the page is open.
- (void)settingsChanged:(NSNotification *)notification {
    [self refreshSearchControls];
}

- (void)searchModeChanged:(id)sender {
    simplaylist::storeSearchMode(searchModeOf(_searchModePopup.indexOfSelectedItem));
}

- (void)searchSplitLocalChanged:(id)sender {
    simplaylist::storeSearchSplitLocal(_searchSplitLocalCheckbox.state == NSControlStateValueOn);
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

- (void)controlTextDidEndEditing:(NSNotification *)notification {
    if (notification.object == _librarySortPatternField) [self librarySortPatternEditingEnded];
}

- (void)controlTextDidChange:(NSNotification *)notification {
    if (notification.object == _librarySortPatternField) [self librarySortPatternTextChanged];
}

// What each keystroke does: saved on its own, without rebuilding the panels.
- (void)librarySortPatternTextChanged {
    [self refreshLibrarySortNote];
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(saveLibrarySortPattern) object:nil];
    [self performSelector:@selector(saveLibrarySortPattern) withObject:nil afterDelay:0.5];
}

// The note row's button (P11-2): the field's first typo replaced wherever it stands, through the same path as typing it
// and leaving the field: the note and the row at once, the pattern saved now and the selection sorted again. An edit in
// the field ends first, saving what it changed (P9-D8), so its field editor can't put the old text back over the
// replacement.
- (void)replacePatternTypo:(id)sender {
    NSTextField *field = _librarySortPatternField;
    if (sender != _librarySortNoteRow.replaceButton || !field.enabled) return;
    if (field.currentEditor) [field.window makeFirstResponder:nil];
    const simplaylist::PatternTypoFix fix = simplaylist::patternTypoFix(field.stringValue.UTF8String ?: "");
    if (!fix.typo) return;
    field.stringValue = [NSString stringWithUTF8String:fix.fixed.c_str()] ?: @"";
    [self librarySortPatternTextChanged];
    [self librarySortPatternEditingEnded];
}

// An empty field deletes the key (the config store's idiom), which brings back
// the default pattern shown as the placeholder.
- (void)saveLibrarySortPattern {
    simplaylist_config::setConfigString(simplaylist_config::kLibrarySelectionSortPattern,
                                        _librarySortPatternField.stringValue.UTF8String);
}

// The library sort pattern as stored, the default for none: what -loadSettings puts in the field.
- (NSString *)storedLibrarySortPattern {
    const std::string stored = simplaylist_config::getConfigString(simplaylist_config::kLibrarySelectionSortPattern,
                                                                   simplaylist_config::kDefaultLibrarySelectionSortPattern);
    return @(stored.c_str()) ?: @"";
}

// The pattern the field's text stores: an empty field deletes the key, which reads as the default.
- (NSString *)librarySortPatternOfField {
    NSString *text = _librarySortPatternField.stringValue;
    return text.length > 0 ? text : @(simplaylist_config::kDefaultLibrarySelectionSortPattern);
}

// N14 (P9-D8 for this field): its end of editing saves only a pattern other than the stored one, and sorts the library
// selection again only when that saves or the pattern differs from the one it last sorted by here, so a field that took
// focus and lost it writes and sorts nothing. Sort only once editing ends, not on every pause while typing.
- (void)librarySortPatternEditingEnded {
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(saveLibrarySortPattern) object:nil];
    NSString *pattern = [self librarySortPatternOfField];
    const BOOL save = ![pattern isEqualToString:[self storedLibrarySortPattern]];
    if (save) [self saveLibrarySortPattern];
    if (save || ![pattern isEqualToString:_librarySortPatternApplied]) {
        simplaylist::sortLibrarySelection();
        _librarySortPatternApplied = pattern;
    }
}

// The library sort pattern's typo warning in orange, with the button that replaces its first typo in the row under it
// while the field takes input; otherwise the library sort note in the hint colour, and in the row a note that holds for
// a sort pattern (%year%'s; the album artist notes speak of headers and groups, D356).
- (void)refreshLibrarySortNote {
    NSString *pattern = _librarySortPatternField.stringValue;
    NSString *warning = [SimPlaylistPreferencesController warningForPattern:pattern];
    _librarySortNote.stringValue = warning ?: @(simplaylist::prefs_text::kLibrarySortNote);
    _librarySortNote.textColor = warning ? [NSColor systemOrangeColor] : [NSColor secondaryLabelColor];
    if (warning) {
        NSString *title =
            _librarySortPatternField.enabled ? [SimPlaylistPreferencesController replaceTitleForPattern:pattern] : nil;
        [_controls showNote:nil replaceTitle:title inRow:_librarySortNoteRow];
    } else {
        NSString *note = [SimPlaylistPreferencesController noteForPattern:pattern use:simplaylist::PatternUse::Sorting];
        [_controls showNote:note replaceTitle:nil inRow:_librarySortNoteRow];
    }
}

#pragma mark - Playback, clicks, library, Finder, troubleshooting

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

- (void)linkClickChanged:(id)sender {
    simplaylist_config::setConfigInt(simplaylist_config::kLinkClick,
                                     simplaylist::acceptedLinkClick(_linkClickPopup.indexOfSelectedItem));

    // The view holds it from the last settings it took, so it has to hear of this.
    [[NSNotificationCenter defaultCenter] postNotificationName:SimPlaylistRedrawNeededNotification
                                                        object:nil];
}

- (void)sortLibrarySelectionChanged:(id)sender {
    bool enabled = (_sortLibrarySelectionCheckbox.state == NSControlStateValueOn);
    simplaylist_config::setConfigBool(simplaylist_config::kSortLibrarySelection, enabled);
    _librarySortPatternField.enabled = simplaylist::librarySortFieldEnabled(enabled);
    [self refreshLibrarySortNote];  // its replace button only while the field takes input
    simplaylist::sortLibrarySelection();
}

- (void)finderOpenBehaviorChanged:(id)sender {
    int64_t behavior = [_finderOpenBehaviorPopup indexOfSelectedItem];
    simplaylist_config::setConfigInt(simplaylist_config::kFinderOpenBehavior, behavior);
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
