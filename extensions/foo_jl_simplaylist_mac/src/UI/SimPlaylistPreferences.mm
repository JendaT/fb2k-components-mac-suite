//
//  SimPlaylistPreferences.mm
//  foo_simplaylist_mac
//
//  Preferences page for SimPlaylist: cards in two to four columns as the pane's width allows (p9-design P9-4, P10-2),
//  laid out by UI/SimPlaylistPrefsPage.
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
#include "../Core/KindStyle.h"
#include "../Core/PanelHostParams.h"
#include "../Core/PatternWarnings.h"
#include "../Core/PlaylistRef.h"
#include "../Core/PrefsRules.h"
#include "../Core/PrefsText.h"
#include "../Integration/ComponentInfo.h"
#include "../Integration/LibrarySelectionSort.h"
#include "../Integration/PlayRouterService.h"
#include "../Integration/SDKGuard.h"
#include "../Integration/SdkPlaylistHost.h"
#import "../Integration/ShellDependency.h"
#include "../Integration/ShellTrialService.h"
#include "../Integration/SimPlaylistSettingsLoader.h"
#import "../Integration/WelcomeCoordinator.h"
#import "SimPlaylistPrefsPage.h"

#include <cmath>

// What artDragBaseColumnWidth holds between drags. No width is below 0.
static const double kNoArtDrag = -1;

// The page in cards (p9-design P9-4): UI/SimPlaylistPrefsPage lays it out, SDK-free; this controller loads the values,
// saves and handles the controls. Every key, default, debounce and notification is as before P9-4. Opening the page writes
// nothing (P9-D8): loading only reads, and a pattern field's end of editing saves only what differs from what's stored.
@interface SimPlaylistPreferencesController () <NSTextFieldDelegate, SimPlaylistPrefsPageActions>
@property (nonatomic, strong) SimPlaylistPrefsControls *controls;
@property (nonatomic, strong) NSPopUpButton *presetPopup;
@property (nonatomic, strong) NSTextField *headerPatternField;
@property (nonatomic, strong) NSTextField *subgroupPatternField;
@property (nonatomic, strong) NSTextField *headerPatternLine;    // its typo warning, or "Preview: ..."
@property (nonatomic, strong) NSTextField *subgroupPatternLine;
// The rows under the lines (P11-2): a field's note, or the button that replaces a typo.
@property (nonatomic, strong) SimPlaylistPatternNoteRow *headerPatternNoteRow;
@property (nonatomic, strong) SimPlaylistPatternNoteRow *subgroupPatternNoteRow;
@property (nonatomic, strong) SimPlaylistPatternNoteRow *groupPatternNoteRow;
@property (nonatomic, strong) SimPlaylistPatternNoteRow *librarySortNoteRow;
@property (nonatomic, copy) NSString *headerPatternPreview;      // the preview last computed (debounced), for the line
@property (nonatomic, copy) NSString *subgroupPatternPreview;
// "Use different pattern for the group" (P9-6, after PR #26 by Scannou), its field and the field's line.
@property (nonatomic, strong) NSButton *groupPatternCheckbox;
@property (nonatomic, strong) NSTextField *groupPatternField;
@property (nonatomic, strong) NSTextField *groupPatternLine;
@property (nonatomic, copy) NSString *groupPatternPreview;
@property (nonatomic, strong) NSSlider *albumArtSizeSlider;
@property (nonatomic, strong) NSTextField *albumArtSizeLabel;
@property (nonatomic, strong) NSTextField *artCacheSizeLabel;
@property (nonatomic, strong) NSPopUpButton *headerStylePopup;  // enabled in List only
@property (nonatomic, strong) NSButton *nowPlayingShadingCheckbox;
@property (nonatomic, strong) NSButton *showFirstSubgroupCheckbox;
@property (nonatomic, strong) NSButton *hideSingleSubgroupCheckbox;
@property (nonatomic, strong) NSButton *dimParenthesesCheckbox;
@property (nonatomic, strong) NSButton *showGroupDurationCheckbox;
@property (nonatomic, strong) NSPopUpButton *displaySizePopup;
@property (nonatomic, strong) NSPopUpButton *headerSizePopup;
@property (nonatomic, strong) NSPopUpButton *headerAccentPopup;
@property (nonatomic, strong) NSPopUpButton *groupHeaderSpacingPopup;
@property (nonatomic, strong) NSPopUpButton *inlineAlbumSpacingPopup;
@property (nonatomic, strong) NSButton *glassBackgroundCheckbox;
@property (nonatomic, strong) NSButton *albumColorsCheckbox;
@property (nonatomic, strong) NSButton *debugRenderingCheckbox;
@property (nonatomic, strong) NSButton *dragToFinderMoveCheckbox;
@property (nonatomic, strong) NSButton *preserveQueueCheckbox;
@property (nonatomic, strong) NSButton *keepPlayingPlaylistCheckbox;
@property (nonatomic, strong) NSButton *sortLibrarySelectionCheckbox;
@property (nonatomic, strong) NSTextField *librarySortPatternField;
@property (nonatomic, strong) NSTextField *librarySortNote;  // or the pattern's typo warning
// The library sort pattern the selection was last sorted by from here, or as stored when the page opened (N14).
@property (nonatomic, copy) NSString *librarySortPatternApplied;
@property (nonatomic, strong) NSPopUpButton *queueDisplayStylePopup;
@property (nonatomic, strong) NSPopUpButton *displayStylePopup;
@property (nonatomic, strong) NSPopUpButton *linkedStylePopup;       // linked_display_style (A2b)
@property (nonatomic, strong) NSPopUpButton *searchStylePopup;       // search_display_style (A2b)
@property (nonatomic, strong) NSPopUpButton *rowsGroupHeadersPopup;  // enabled while Rows is in use only
@property (nonatomic, strong) NSPopUpButton *gridTileSizePopup;  // enabled while Grid is in use only
@property (nonatomic, strong) NSPopUpButton *finderOpenBehaviorPopup;
@property (nonatomic, strong) NSPopUpButton *layoutLinePlaylistPopup;  // every playlist, its GUID as each item's object
@property (nonatomic, strong) NSButton *layoutLineCopyButton;
@property (nonatomic, strong) NSButton *browsingCheckbox;         // jl.browsing.enabled (S20, Core/BrowsingPrefs.h)
@property (nonatomic, strong) NSPopUpButton *searchEnginePopup;  // search_engine
@property (nonatomic, strong) NSPopUpButton *searchModePopup;         // search_mode (S43, K2)
@property (nonatomic, strong) NSButton *searchSplitLocalCheckbox;  // search_split_local (S43, K5)
@property (nonatomic, strong) NSArray<GroupPreset *> *presets;
@property (nonatomic, assign) NSInteger currentPresetIndex;
@property (nonatomic, assign) double artDragBaseColumnWidth;  // From before the slider drag, kNoArtDrag between drags
@end

// The value right of Album Art's Size heading, and the cover cache's size (Core/PrefsText.h).
static NSString *albumArtSizeText(long long pixels) {
    return [NSString stringWithFormat:@(simplaylist::prefs_text::kAlbumArtSizeFormat), pixels];
}

static NSString *coverCacheText(uint64_t bytes) {
    return [NSString stringWithFormat:@(simplaylist::prefs_text::kCoverCacheFormat), (unsigned long long)(bytes >> 20)];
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
    // performSelector:afterDelay: keeps a pending save or preview alive on the
    // run loop; firing it after the page closes would touch dead fields.
    [NSObject cancelPreviousPerformRequestsWithTarget:self];
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (void)loadView {
    // Cards in two to four columns as the pane's width allows (P10-2), in a scroll view for a preferences window shorter
    // than the page or narrower than two columns (N14). The scroll view fits the columns whenever the host sets its frame.
    NSView *page = [SimPlaylistPrefsPage newPage];
    self.view = [SimPlaylistPrefsPage scrollViewForPage:page];
    SimPlaylistPrefsControls *c = [SimPlaylistPrefsPage buildInto:page target:self];
    _controls = c;

    _presetPopup = c.presetPopup;
    _headerPatternField = c.headerPatternField;
    _subgroupPatternField = c.subgroupPatternField;
    _headerPatternLine = c.headerPatternLine;
    _subgroupPatternLine = c.subgroupPatternLine;
    _groupPatternCheckbox = c.groupPatternCheckbox;
    _groupPatternField = c.groupPatternField;
    _groupPatternLine = c.groupPatternLine;
    _headerPatternNoteRow = c.headerPatternNoteRow;
    _subgroupPatternNoteRow = c.subgroupPatternNoteRow;
    _groupPatternNoteRow = c.groupPatternNoteRow;
    _librarySortNoteRow = c.librarySortNoteRow;
    _showFirstSubgroupCheckbox = c.showFirstSubgroupCheckbox;
    _hideSingleSubgroupCheckbox = c.hideSingleSubgroupCheckbox;
    _headerStylePopup = c.headerStylePopup;
    _groupHeaderSpacingPopup = c.groupHeaderSpacingPopup;
    _inlineAlbumSpacingPopup = c.inlineAlbumSpacingPopup;
    _showGroupDurationCheckbox = c.showGroupDurationCheckbox;
    _headerSizePopup = c.headerSizePopup;
    _headerAccentPopup = c.headerAccentPopup;
    _albumArtSizeSlider = c.albumArtSizeSlider;
    _albumArtSizeLabel = c.albumArtSizeLabel;
    _artCacheSizeLabel = c.artCacheSizeLabel;
    _displayStylePopup = c.displayStylePopup;
    _linkedStylePopup = c.linkedStylePopup;
    _searchStylePopup = c.searchStylePopup;
    _rowsGroupHeadersPopup = c.rowsGroupHeadersPopup;
    _gridTileSizePopup = c.gridTileSizePopup;
    _glassBackgroundCheckbox = c.glassBackgroundCheckbox;
    _albumColorsCheckbox = c.albumColorsCheckbox;
    _displaySizePopup = c.displaySizePopup;
    _nowPlayingShadingCheckbox = c.nowPlayingShadingCheckbox;
    _dimParenthesesCheckbox = c.dimParenthesesCheckbox;
    _queueDisplayStylePopup = c.queueDisplayStylePopup;
    _preserveQueueCheckbox = c.preserveQueueCheckbox;
    _keepPlayingPlaylistCheckbox = c.keepPlayingPlaylistCheckbox;
    _sortLibrarySelectionCheckbox = c.sortLibrarySelectionCheckbox;
    _librarySortPatternField = c.librarySortPatternField;
    _librarySortNote = c.librarySortNote;
    _finderOpenBehaviorPopup = c.finderOpenBehaviorPopup;
    _dragToFinderMoveCheckbox = c.dragToFinderMoveCheckbox;
    _debugRenderingCheckbox = c.debugRenderingCheckbox;
    _layoutLinePlaylistPopup = c.layoutLinePlaylistPopup;
    _layoutLineCopyButton = c.layoutLineCopyButton;
    _browsingCheckbox = c.browsingCheckbox;
    _searchEnginePopup = c.searchEnginePopup;
    _searchModePopup = c.searchModePopup;
    _searchSplitLocalCheckbox = c.searchSplitLocalCheckbox;

    _headerPatternField.delegate = self;
    _subgroupPatternField.delegate = self;
    _groupPatternField.delegate = self;
    _librarySortPatternField.delegate = self;
    _artDragBaseColumnWidth = kNoArtDrag;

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
    _albumArtSizeLabel.stringValue = albumArtSizeText(artSize);

    // Load header display style
    int64_t headerStyle = simplaylist_config::getConfigInt(
        simplaylist_config::kHeaderDisplayStyle,
        simplaylist_config::kDefaultHeaderDisplayStyle);
    selectClampedItem(_headerStylePopup, headerStyle);

    // Load the shared List album spacing from the original Inline key.
    int64_t inlineAlbumSpacing = simplaylist_config::getConfigInt(
        simplaylist_config::kInlineAlbumSpacing,
        simplaylist_config::kDefaultInlineAlbumSpacing);
    selectClampedItem(_inlineAlbumSpacingPopup, inlineAlbumSpacing);
    [_controls showSpacingForHeaderStyle:headerStyle];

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

    // Load album colors (experimental)
    const bool albumColors = simplaylist_config::getConfigBool(simplaylist_config::kAlbumColors,
                                                               simplaylist_config::kDefaultAlbumColors);
    _albumColorsCheckbox.state = albumColors ? NSControlStateValueOn : NSControlStateValueOff;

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

    // Validate the loaded pattern fields once so warnings show for any saved typos.
    [self refreshPatternWarnings];

    [self reloadLayoutLinePlaylists];
}

// The display style and its options as the panels read them (the loader accepts the style, clamps the options), and each
// kind's style as accepted (Core/KindStyle.h's acceptedKindStyle; a missing key shows its default). Reads; writes nothing
// (display-profiles design A.5: opening Preferences writes no key).
- (void)loadDisplayStyleControls {
    const simplaylist::SimPlaylistSettings styleSettings = simplaylist::loadSettings();
    selectClampedItem(_displayStylePopup,
                      simplaylist::prefsSelectedItem(simplaylist::DisplayStylePrefsControl::Style, styleSettings));
    selectClampedItem(_linkedStylePopup,
                      simplaylist::kindPopupItemOf(simplaylist::loadKindStyle(simplaylist::PlaylistKind::Linked)));
    selectClampedItem(_searchStylePopup,
                      simplaylist::kindPopupItemOf(simplaylist::loadKindStyle(simplaylist::PlaylistKind::Search)));
    selectClampedItem(_rowsGroupHeadersPopup,
                      simplaylist::prefsSelectedItem(simplaylist::DisplayStylePrefsControl::RowsGroupHeaders, styleSettings));
    selectClampedItem(_gridTileSizePopup,
                      simplaylist::prefsSelectedItem(simplaylist::DisplayStylePrefsControl::GridTileSize, styleSettings));
    [self updateDisplayStyleOptions];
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
    selectClampedItem(_displaySizePopup, simplaylist_config::getConfigInt(simplaylist_config::kDisplaySize,
                                                                          simplaylist_config::kDefaultDisplaySize));
    [self loadDisplayStyleControls];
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

#pragma mark - Browsing and Search (S20, U2-2)

// The checkbox as the key reads (Core/BrowsingPrefs.h: checked at 1 only). Reads; writes nothing.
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

- (void)updateFieldsForPreset:(GroupPreset *)preset {
    _headerPatternField.stringValue = preset.headerPattern ?: @"";
    _subgroupPatternField.stringValue = preset.subgroupPattern ?: @"";
    // The box shows the option on only with a pattern (Core/PrefsRules.h): a stored flag with no pattern reads as off, as
    // the next save stores it.
    _groupPatternField.stringValue = preset.groupingPattern ?: @"";
    _groupPatternCheckbox.state =
        simplaylist::groupPatternOn(preset.groupingPatternEnabled, preset.groupingPattern.length > 0) ? NSControlStateValueOn
                                                                                                     : NSControlStateValueOff;
    [self refreshGroupPatternControls];
    [self refreshPatternWarnings];
}

// "Use different pattern for the group" can be ticked only while the header pattern isn't empty, and its field takes input
// only while the box is ticked too (Core/PrefsRules.h). The field's line shows only while it does: a preview under a pattern
// that isn't in use would read as one that is.
- (void)refreshGroupPatternControls {
    const bool header = _headerPatternField.stringValue.length > 0;
    const bool ticked = _groupPatternCheckbox.state == NSControlStateValueOn;
    _groupPatternCheckbox.enabled = simplaylist::groupPatternCheckboxEnabled(header);
    _groupPatternField.enabled = simplaylist::groupPatternFieldEnabled(header, ticked);
    [self refreshGroupPatternWarning];
}

// The typo line for a pattern (Core/PatternWarnings.h, p9-design P9-3): known typos only, never "unknown" fields, as
// custom tags are valid in foobar2000. nil when there is none.
+ (NSString *)warningForPattern:(NSString *)pattern {
    if (pattern.length == 0) return nil;
    const std::string warning = simplaylist::patternTypoWarning(pattern.UTF8String ?: "");
    if (warning.empty()) return nil;
    return [NSString stringWithUTF8String:warning.c_str()];
}

// The note for a pattern holding a field that reads a tag of its own name, such as %albumartist% (Core/PatternWarnings.h,
// P9-Q, D356): the trade-off between it and foobar2000's own field. A sort pattern gets only the notes that hold for
// sorting. nil when there is none.
+ (NSString *)noteForPattern:(NSString *)pattern use:(simplaylist::PatternUse)use {
    if (pattern.length == 0) return nil;
    const std::string note = simplaylist::patternFieldNote(pattern.UTF8String ?: "", use);
    if (note.empty()) return nil;
    return [NSString stringWithUTF8String:note.c_str()];
}

// The title of the button that replaces the pattern's first typo (P11-2), nil when it holds none.
+ (NSString *)replaceTitleForPattern:(NSString *)pattern {
    if (pattern.length == 0) return nil;
    const simplaylist::PatternTypoFix fix = simplaylist::patternTypoFix(pattern.UTF8String ?: "");
    if (!fix.typo) return nil;
    return [NSString stringWithUTF8String:simplaylist::patternTypoFixTitle(*fix.typo).c_str()];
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

// The line under a pattern field (P9-4, P11-2): the typo warning in orange when there is one, at once as the pattern
// changes, with the button that replaces its first typo in the row under it; otherwise "Preview: " and the preview last
// computed, which the debounce brings up to date (empty for an empty pattern), and in the row a field's note (P9-Q,
// D356) after its info symbol, as at once.
- (void)showPatternLine:(NSTextField *)line
                    row:(SimPlaylistPatternNoteRow *)row
                pattern:(NSString *)pattern
                preview:(NSString *)preview {
    NSString *warning = [SimPlaylistPreferencesController warningForPattern:pattern];
    if (warning) {
        line.stringValue = warning;
        line.textColor = [NSColor systemOrangeColor];
        NSString *title = [SimPlaylistPreferencesController replaceTitleForPattern:pattern];
        [_controls showNote:nil replaceTitle:title inRow:row];
        return;
    }
    line.stringValue = preview.length > 0 ? [@(simplaylist::prefs_text::kPreviewPrefix) stringByAppendingString:preview] : @"";
    line.textColor = [NSColor secondaryLabelColor];
    NSString *note = [SimPlaylistPreferencesController noteForPattern:pattern use:simplaylist::PatternUse::Grouping];
    [_controls showNote:note replaceTitle:nil inRow:row];
}

- (void)refreshHeaderPatternPreview {
    _headerPatternPreview = [SimPlaylistPreferencesController previewForPattern:_headerPatternField.stringValue];
    [self refreshHeaderPatternWarning];
}

- (void)refreshSubgroupPatternPreview {
    _subgroupPatternPreview = [SimPlaylistPreferencesController previewForPattern:_subgroupPatternField.stringValue];
    [self refreshSubgroupPatternWarning];
}

// The group pattern's preview is its key for the focused track: neighbouring tracks with the same key stay in one group.
- (void)refreshGroupPatternPreview {
    _groupPatternPreview = [SimPlaylistPreferencesController previewForPattern:_groupPatternField.stringValue];
    [self refreshGroupPatternWarning];
}

- (void)refreshHeaderPatternWarning {
    [self showPatternLine:_headerPatternLine
                      row:_headerPatternNoteRow
                  pattern:_headerPatternField.stringValue
                  preview:_headerPatternPreview];
}

- (void)refreshSubgroupPatternWarning {
    [self showPatternLine:_subgroupPatternLine
                      row:_subgroupPatternNoteRow
                  pattern:_subgroupPatternField.stringValue
                  preview:_subgroupPatternPreview];
}

- (void)refreshGroupPatternWarning {
    if (!_groupPatternField.enabled) {
        _groupPatternLine.stringValue = @"";
        [_controls showNote:nil replaceTitle:nil inRow:_groupPatternNoteRow];
        return;
    }
    [self showPatternLine:_groupPatternLine
                      row:_groupPatternNoteRow
                  pattern:_groupPatternField.stringValue
                  preview:_groupPatternPreview];
}

- (void)refreshPatternWarnings {
    [self refreshHeaderPatternPreview];
    [self refreshSubgroupPatternPreview];
    [self refreshGroupPatternPreview];
}

// Copy the visible pattern fields into the preset they were typed for. Split
// out of -saveAndNotify so -presetChanged: can flush an in-flight edit into the
// OUTGOING preset before _currentPresetIndex moves.
- (void)commitFieldsToPresetAtIndex:(NSInteger)index {
    if (index < 0 || index >= (NSInteger)_presets.count) return;
    GroupPreset *preset = _presets[index];
    preset.headerPattern = _headerPatternField.stringValue;
    preset.subgroupPattern = _subgroupPatternField.stringValue;
    // The group pattern: on only with a pattern (N5), so a cleared field saves as off, with both keys taken out; unticked,
    // the pattern stays, stored with the flag false (P9-D9).
    preset.groupingPattern = _groupPatternField.stringValue;
    preset.groupingPatternEnabled = simplaylist::groupPatternOn(_groupPatternCheckbox.state == NSControlStateValueOn,
                                                                preset.groupingPattern.length > 0);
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

    // The incoming preset may have the group pattern off, which disables its field: an edit in it ends first, saved to the
    // outgoing preset if it changed (P9-D8), so the field isn't disabled under its editor.
    if (_groupPatternField.currentEditor) [_groupPatternField.window makeFirstResponder:nil];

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

// "Use different pattern for the group" (P9-6): every field committed as -presetChanged: does (a pending debounced save
// goes first), then the tick: ticking a preset with no pattern fills in PR #26's, unticking keeps the text. Saved at once and
// the panels told: the group pattern is a kGrouping change, so they detect again.
- (void)groupPatternEnabledChanged:(id)sender {
    if (_currentPresetIndex < 0 || _currentPresetIndex >= (NSInteger)_presets.count) return;
    // An untick while the field is being edited ends its editing first, so the field isn't disabled under its editor. Its
    // end of editing saves the text if it changed (P9-D8), with the box already unticked.
    if (_groupPatternField.currentEditor) [_groupPatternField.window makeFirstResponder:nil];
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(saveAndNotify) object:nil];
    [self commitFieldsToPresetAtIndex:_currentPresetIndex];
    GroupPreset *preset = _presets[_currentPresetIndex];
    [preset setGroupingPatternTicked:(_groupPatternCheckbox.state == NSControlStateValueOn)];
    _groupPatternField.stringValue = preset.groupingPattern ?: @"";
    [self refreshGroupPatternControls];
    [self refreshGroupPatternPreview];
    [self persistPresetsAndNotify];
}

// Whether a pattern field holds other text than the preset at index as last loaded or saved, which is what's stored: every
// change to _presets is saved at once (-saveAndNotify, -presetChanged:).
- (BOOL)patternFieldsDifferFromPresetAtIndex:(NSInteger)index {
    if (index < 0 || index >= (NSInteger)_presets.count) return NO;
    GroupPreset *preset = _presets[index];
    return ![_headerPatternField.stringValue isEqualToString:preset.headerPattern ?: @""] ||
           ![_subgroupPatternField.stringValue isEqualToString:preset.subgroupPattern ?: @""] ||
           ![_groupPatternField.stringValue isEqualToString:preset.groupingPattern ?: @""];
}

#pragma mark - NSTextFieldDelegate

- (void)controlTextDidEndEditing:(NSNotification *)notification {
    if ([notification.object isKindOfClass:[NSTextField class]]) [self patternEditingEndedInField:notification.object];
}

- (void)controlTextDidChange:(NSNotification *)notification {
    if ([notification.object isKindOfClass:[NSTextField class]]) [self patternTextChangedInField:notification.object];
}

// The end of editing in a pattern field: what leaving the field after typing does.
- (void)patternEditingEndedInField:(NSTextField *)field {
    if (field == _librarySortPatternField) {
        [self librarySortPatternEditingEnded];
        return;
    }
    // Cancel the debounced save first: otherwise tabbing out of a field saves
    // here and again when the pending perform fires, for nothing.
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(saveAndNotify) object:nil];
    // P9-D8: and save only a change. The window can make a field first responder by itself, and its end of editing when
    // the window closes would otherwise write the preset list back as it is.
    if ([self patternFieldsDifferFromPresetAtIndex:_currentPresetIndex]) [self saveAndNotify];
    // Clearing the group pattern turns the option off (N5): the save above, or the debounced one before it, stored it off
    // with both keys gone, and the box says so now that editing has ended (not while typing, which may go on past empty).
    if (field == _groupPatternField && _groupPatternField.stringValue.length == 0 &&
        _groupPatternCheckbox.state == NSControlStateValueOn) {
        _groupPatternCheckbox.state = NSControlStateValueOff;
        [self refreshGroupPatternControls];
    }
}

// A change of text in a pattern field: what each keystroke does.
- (void)patternTextChangedInField:(NSTextField *)field {
    // Not part of the preset: saved on its own, without rebuilding the panels.
    if (field == _librarySortPatternField) {
        [self refreshLibrarySortNote];
        [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(saveLibrarySortPattern) object:nil];
        [self performSelector:@selector(saveLibrarySortPattern) withObject:nil afterDelay:0.5];
        return;
    }
    // Live warnings update immediately so the user gets feedback as they type;
    // only the edited field's preview is (re)scheduled.
    if (field == _headerPatternField) {
        [self refreshHeaderPatternWarning];
        [self refreshGroupPatternControls];  // the group pattern's box needs a header pattern
        [NSObject cancelPreviousPerformRequestsWithTarget:self
                                                 selector:@selector(refreshHeaderPatternPreview)
                                                   object:nil];
        [self performSelector:@selector(refreshHeaderPatternPreview)
                   withObject:nil
                   afterDelay:kPreviewDebounceSeconds];
    } else if (field == _subgroupPatternField) {
        [self refreshSubgroupPatternWarning];
        [NSObject cancelPreviousPerformRequestsWithTarget:self
                                                 selector:@selector(refreshSubgroupPatternPreview)
                                                   object:nil];
        [self performSelector:@selector(refreshSubgroupPatternPreview)
                   withObject:nil
                   afterDelay:kPreviewDebounceSeconds];
    } else if (field == _groupPatternField) {
        [self refreshGroupPatternWarning];
        [NSObject cancelPreviousPerformRequestsWithTarget:self
                                                 selector:@selector(refreshGroupPatternPreview)
                                                   object:nil];
        [self performSelector:@selector(refreshGroupPatternPreview)
                   withObject:nil
                   afterDelay:kPreviewDebounceSeconds];
    } else {
        return;
    }
    // Debounce save/notify to avoid rebuilding on every keystroke
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(saveAndNotify) object:nil];
    [self performSelector:@selector(saveAndNotify) withObject:nil afterDelay:0.5];
}

// A note row's button (P11-2): its field's first typo replaced wherever it stands, through the same path as typing it
// and leaving the field: the line and the row at once, the preview debounced, and the change saved now (the library
// sort pattern saved and the selection sorted again). An edit in the field ends first, saving what it changed (P9-D8),
// so its field editor can't put the old text back over the replacement.
- (void)replacePatternTypo:(id)sender {
    NSTextField *field = nil;
    if (sender == _headerPatternNoteRow.replaceButton) field = _headerPatternField;
    if (sender == _groupPatternNoteRow.replaceButton) field = _groupPatternField;
    if (sender == _subgroupPatternNoteRow.replaceButton) field = _subgroupPatternField;
    if (sender == _librarySortNoteRow.replaceButton) field = _librarySortPatternField;
    if (!field || !field.enabled) return;
    if (field.currentEditor) [field.window makeFirstResponder:nil];
    const simplaylist::PatternTypoFix fix = simplaylist::patternTypoFix(field.stringValue.UTF8String ?: "");
    if (!fix.typo) return;
    field.stringValue = nsText(fix.fixed);
    [self patternTextChangedInField:field];
    [self patternEditingEndedInField:field];
}

- (void)refreshArtCacheSize {
    __weak SimPlaylistPreferencesController *weakSelf = self;
    [[AlbumArtCache sharedCache] artStoreBytesWithCompletion:^(uint64_t bytes) {
        weakSelf.artCacheSizeLabel.stringValue = coverCacheText(bytes);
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
    _albumArtSizeLabel.stringValue = albumArtSizeText(size);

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
    [_controls showSpacingForHeaderStyle:style];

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

// Applied by every panel's -handleSettingsChanged:, a redraw; the art cache hears it too and, on the way on, reloads
// the covers with their washes, panel or none.
- (void)albumColorsChanged:(id)sender {
    const bool enabled = (_albumColorsCheckbox.state == NSControlStateValueOn);
    simplaylist_config::setConfigBool(simplaylist_config::kAlbumColors, enabled);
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
    _librarySortPatternField.enabled = simplaylist::librarySortFieldEnabled(enabled);
    [self refreshLibrarySortNote];  // its replace button only while the field takes input
    simplaylist::sortLibrarySelection();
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

- (void)queueDisplayStyleChanged:(id)sender {
    int64_t style = [_queueDisplayStylePopup indexOfSelectedItem];
    simplaylist_config::setConfigInt(simplaylist_config::kQueueDisplayStyle, style);
    [[NSNotificationCenter defaultCenter] postNotificationName:SimPlaylistRedrawNeededNotification object:nil];
}

// The Rows and Grid pop-ups are enabled only while their style is in use, and List's Header display and spacing only
// while List is (P10-1, display-profiles design M1): in use by Main's style or a kind's, as the three pop-ups select. Their
// headings dim with them: the page's -enableSettingsForSelectedStyles.
- (void)updateDisplayStyleOptions {
    [_controls enableSettingsForSelectedStyles];
}

// The chosen item's one key write (Core/DisplayStyleOptions.h), stored as the Display Style menu stores its choices, then
// SettingsChanged, as Header Display posts, so every panel applies it. A style or an option is a kLayout change: no panel
// detects again. No preview here: a choice applies at once.
- (void)storeDisplayStyleItemOf:(NSPopUpButton *)popup control:(simplaylist::DisplayStylePrefsControl)control {
    const std::optional<simplaylist::DisplayStyleKeyWrite> write =
        simplaylist::prefsItemKeyWrite(control, (long)popup.indexOfSelectedItem);
    if (!write) return;
    simplaylist::storeDisplayStyleKeyWrite(*write);
    if (control == simplaylist::DisplayStylePrefsControl::Style) [self updateDisplayStyleOptions];
    [[NSNotificationCenter defaultCenter] postNotificationName:SimPlaylistSettingsChangedNotification object:nil];
}

// A kind pop-up's chosen item (display-profiles design A.5): its one write to the kind's key, through the same store, then
// SettingsChanged, so the panels showing that kind fold it (-handleSettingsChanged: reads the kind's style again).
- (void)storeKindStyleItemOf:(NSPopUpButton *)popup kind:(simplaylist::PlaylistKind)kind {
    const std::optional<simplaylist::DisplayStyleKeyWrite> write =
        simplaylist::kindPopupKeyWrite(kind, (long)popup.indexOfSelectedItem);
    if (!write) return;
    simplaylist::storeDisplayStyleKeyWrite(*write);
    [self updateDisplayStyleOptions];
    [[NSNotificationCenter defaultCenter] postNotificationName:SimPlaylistSettingsChangedNotification object:nil];
}

- (void)displayStyleChanged:(id)sender {
    [self storeDisplayStyleItemOf:_displayStylePopup control:simplaylist::DisplayStylePrefsControl::Style];
}

- (void)linkedDisplayStyleChanged:(id)sender {
    [self storeKindStyleItemOf:_linkedStylePopup kind:simplaylist::PlaylistKind::Linked];
}

- (void)searchDisplayStyleChanged:(id)sender {
    [self storeKindStyleItemOf:_searchStylePopup kind:simplaylist::PlaylistKind::Search];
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
