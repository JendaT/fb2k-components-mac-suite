//
//  SimPlaylistController.mm
//  foo_simplaylist_mac
//
//  View controller for SimPlaylist UI element
//

// The view's delegate: every method of SimPlaylistViewDelegate but its first draw's is @required, and one missing fails the
// build. The first draw's, @optional, is the status category's (SimPlaylistController+Status.mm).
#pragma clang diagnostic error "-Wprotocol"

#import "SimPlaylistController.h"
#import "SimPlaylistController+Private.h"
#import "SimPlaylistController+Binding.h"
#import "SimPlaylistController+Find.h"
#import "SimPlaylistController+HeaderSort.h"
#import "SimPlaylistController+Links.h"
#import "SimPlaylistController+Styles.h"
#import "SimPlaylistController+TagEdit.h"
#include "../fb2k_sdk.h"
#import "SimPlaylistView.h"
#import "SimPlaylistHeaderBar.h"
#import "SimPlaylistColumnsController.h"
#import "SimPlaylistContextMenu.h"
#import "SimPlaylistMenuSearch.h"
#import "SimPlaylistPanelSide.h"
#import "SimPlaylistRoleBand.h"
#import "SimPlaylistBehaviorPreferences.h"
#import "SimPlaylistPreferences.h"
#import "SimPlaylistRowProvider.h"
#import "../Core/ConfigHelper.h"
#import "../Core/SimPlaylistNotifications.h"
#include "simplaylist/DisplayStyle.h"
#include "simplaylist/DisplayStyleOptions.h"
#include "simplaylist/FocusEcho.h"
#include "simplaylist/KindStyle.h"
#include "simplaylist/GroupLayout.h"
#include "../Core/OpenPathTimers.h"
#include "simplaylist/PanelHostParams.h"
#import "../Core/PlaylistCommands.h"
#include "simplaylist/PlaylistChangeFlush.h"
#include "simplaylist/PlaylistRef.h"
#include "simplaylist/PlaylistViewportSession.h"
#include "../Core/ShutdownGate.h"
#include "simplaylist/SimPlaylistSettings.h"
#include "simplaylist/StylePreview.h"
#include "../Core/CoreNames.h"
#include "../Integration/BackgroundLayoutBuilder.h"
#include "simplaylist/fb2k/ConfigAnchorStore.h"
#import "../Integration/DragSourceBuilder.h"
#include "../Integration/GroupDetectionService.h"
#include "../Integration/LayoutCache.h"
#import "../Integration/DecorationCoordinator.h"
#include "simplaylist/PanelTargets.h"
#import "../Integration/PlaylistCallbacks.h"
#include "../Integration/PlayRouterService.h"
#include "../Integration/PlaylistKindsService.h"
#include "../Integration/SDKGuard.h"
#include "../Integration/SdkPlaylistHost.h"
#include "../Integration/SearchPageShortcut.h"
#include "../Integration/SimPlaylistSettingsLoader.h"
#import "../Integration/StatusHost.h"
#include "Bridge.h"
#if SIMPLAYLIST_PROBE
#import "../Integration/OpenPathProbe.h"
#endif
#import "../../../../shared/UIStyles.h"

#include <algorithm>
#include <memory>
#include <optional>
#include <vector>

// The state the probe category reads too is in SimPlaylistController+Private.h, imported above so that its ivars are laid
// out after these (see there).
@interface SimPlaylistController () <SimPlaylistViewDelegate, SimPlaylistContextMenuHost, SimPlaylistColumnsHost> {
    // Held for the panel's lifetime: menu items target it, and execute_by_id needs its
    // stored manager after the menu has closed. Made in -initWithParameters:, after the commands its Sort goes through.
    SimPlaylistContextMenu *_contextMenu;
    // The Display Style menu's items (SimPlaylistController+Styles.h is its host), for the track menu, the column menu
    // and empty space in Rows and Grid. Held for the panel's lifetime, as its items target it. Made in -initWithParameters:.
    SimPlaylistStyleMenu *_styleMenu;
    // The settings as last loaded, in -loadView and -handleSettingsChanged:. A detection job
    // gets what it needs from it by value, so no worker reads config. glass is the stored
    // preference. The host can supply a backdrop even with Glass turned off. With
    // jl_style, displayStyle is that style, not the stored one (withLayoutStyle, D221).
    simplaylist::SimPlaylistSettings _settings;
    // Blur layer behind the header and scroll view while glass mode is on and the shell
    // isn't the host (-applyViewSettings). A subview of the controller's permanent root view — see
    // -updateGlassEffectView: for why the root is never replaced.
    NSVisualEffectView *_glassEffectView;
    // Selection holder — drives Selection Properties (sections=metadata) panel. Acquired and told to track, or a bound
    // panel's own tracks, by the panel side's followSelection (core/simplaylist/SelectionHolderPolicy.h).
    ui_selection_holder::ptr _selectionHolder;
    // Per panel: there can be several at once, and one's rebuild mustn't cancel another's
    // detection. What it's running doesn't keep this controller alive.
    simplaylist::GroupDetectionService _detector;
    // Stateless. Where a position outlasts the session.
    simplaylist::ConfigAnchorStore _anchorStore;
    // Stateless. The process's layout cache and its metadb epoch.
    simplaylist::CacheLayoutStore _layoutStore;
    // What the session reaches the clip view, the rows and the panel's own work through (SimPlaylistPanelSide.h): the
    // layout pushes, the host's selection, focus and playing row on the view, and selection tracking. Bound in
    // -initWithParameters:, given the view and the rows in -loadView.
    SimPlaylistPanelSide _panel;
    // What the user's actions do to the host's playlist: the selection push, the focus echo, the press's track, the
    // host's selection and focus read for the view, undo and redo, the double click's play, the queue and the remove,
    // the context menu's sort, reverse and randomize, and a drag's capture and its drop in this process. Made in
    // -initWithParameters:, after the session it asks for the playlist.
    PlaylistCommands *_commands;
    // The playlist a jl_bind=guid panel shows whichever is active (D205), or a role panel the router's playlist for its role
    // (W14), core/simplaylist/PanelTargets.h; set on the session in -initWithParameters: and never changed; null for every other
    // panel, which shows the active playlist as before. The session holds it by pointer and goes first
    // (SimPlaylistController+Private.h's ivars, _roleTarget among them, are destroyed before these).
    std::unique_ptr<simplaylist::PlaylistTarget> _target;
}
@property (nonatomic, strong) SimPlaylistView *playlistView;
@property (nonatomic, strong) SimPlaylistHeaderBar *headerBar;
@property (nonatomic, strong) NSScrollView *scrollView;
// The rows' art, decorations and column values, and the decorator coordinator: the view's data source. Made in
// -loadView, with the view.
@property (nonatomic, readonly) SimPlaylistRowProvider *rows;
@end

@implementation SimPlaylistController

#pragma mark - Lifecycle

- (instancetype)init {
    return [self initWithParameters:nil];
}

- (instancetype)initWithParameters:(NSDictionary *)params {
    self = [super initWithNibName:nil bundle:nil];
    if (self) {
        _hostParams = simplaylist::parsePanelHostParams(jl::hostParameters(params));
        // Parsed first, so the columns' first load and fit already fill the width in the shell (forceFill).
        _columnsController = [[SimPlaylistColumnsController alloc] initWithHost:self forceFill:_hostParams.shell];
        _host = std::make_shared<simplaylist::SdkPlaylistHost>();
        _session = std::make_unique<simplaylist::PlaylistViewportSession>(*_host, _anchorStore, _layoutStore, _detector,
                                                                          _panel, _panel, _panel);
        [self bindTarget];
        _knobWatcher = [[SimPlaylistKnobWatcher alloc] initWithSession:_session.get()];
        __weak SimPlaylistController *weakSelf = self;
        // A bound panel's commands act on its target (D206); every other panel's on the active playlist, as before.
        std::optional<simplaylist::PlaylistRef> (^target)(void) = nil;
        if (_target) {
            target = ^std::optional<simplaylist::PlaylistRef> {
                SimPlaylistController *strongSelf = weakSelf;
                if (!strongSelf) return std::nullopt;
                return strongSelf->_session->target();
            };
        }
        _commands = [[PlaylistCommands alloc] initWithHost:_host
            playlist:^std::optional<simplaylist::PlaylistRef> {
                SimPlaylistController *strongSelf = weakSelf;
                if (!strongSelf) return std::nullopt;
                return strongSelf->_session->current();
            }
            target:target
            hop:nil
            log:^(NSString *line) {
                console::info(line.UTF8String);
            }];
        // Nothing calls the panel side before this: the session's constructor only keeps it.
        _panel.bind(self, _session.get(), _host.get(), _commands, _knobWatcher, &_settings, &_selectionHolder);
        _contextMenu = [[SimPlaylistContextMenu alloc] initWithHost:self commands:_commands];
        _styleMenu = [[SimPlaylistStyleMenu alloc] initWithHost:self];
    }
    return self;
}

// jl_bind's playlist (D205): a guid bind gets a GuidTarget, so the panel shows that playlist whichever is active, and an
// empty list once it's gone. A role bind gets a RoleTarget (W14): the play router's playlist for the role with Browsing
// on, none with it off, so the panel shows an empty list under "Browsing is off" (D226) and nothing is read. Either way
// the panel is bound: it registers as one with the callbacks (SimPlaylistPanelSide::showing). One that doesn't parse
// (Unknown) shows the active playlist, as before, and says so once, here. Before the first open.
- (void)bindTarget {
    if (_hostParams.bind == simplaylist::PanelBindKind::Guid && _hostParams.bindRef) {
        _target = std::make_unique<simplaylist::GuidTarget>(*_host, *_hostParams.bindRef);
        _session->setTarget(_target.get());
    } else if (_hostParams.bind == simplaylist::PanelBindKind::Browser ||
               _hostParams.bind == simplaylist::PanelBindKind::NowPlaying) {
        _panelRole = _hostParams.bind == simplaylist::PanelBindKind::Browser ? simplaylist::PanelRole::Browser
                                                                              : simplaylist::PanelRole::NowPlaying;
        const simplaylist::PanelRole role = _panelRole;
        // The host is stateless and the controller's for its lifetime; the target goes with the controller.
        const std::shared_ptr<simplaylist::SdkPlaylistHost> host = _host;
        auto target = std::make_unique<simplaylist::RoleTarget>([host, role]() -> std::optional<simplaylist::PlaylistRef> {
            const std::optional<size_t> index = simplaylist::findRole(role);
            if (!index) return std::nullopt;
            return host->refAt(*index);
        });
        _roleTarget = target.get();
        _target = std::move(target);
        _session->setTarget(_target.get());
    } else if (_hostParams.bind == simplaylist::PanelBindKind::Unknown) {
        // What was typed, cut short at a character's start: a layout line is the user's own text.
        const std::string &typed = _hostParams.bindText;
        size_t cut = std::min<size_t>(typed.size(), 64);
        while (cut > 0 && cut < typed.size() && ((unsigned char)typed[cut] & 0xC0) == 0x80) cut--;
        FB2K_console_formatter() << "[SimPlaylist] jl_bind=" << typed.substr(0, cut).c_str()
                                 << " isn't guid:{8-4-4-4-12 hex}; the panel shows the active playlist";
    }
}

- (void)loadView {
    SPL_BEGIN(load_view);
    // With jl_style, its style in place of the stored one (D221), here and at every load after: the header, the group
    // column, the derive and the view all go by it. Without one, the style the kind of the playlist the first open shows
    // pins, if any (display-profiles design A.3): a role panel by its role, any other by its target. If the first open
    // shows another, its adopt corrects the style before anything draws (A.4 case b).
    _kindPin = [self kindPinFor:[self kindShown]];
    _settings = simplaylist::withLayoutStyle(simplaylist::loadSettings(), _kindPin.style);
    fb2k_ui::SizeVariant headerSize = static_cast<fb2k_ui::SizeVariant>(_settings.headerBarSize);
    fb2k_ui::AccentMode accentMode =
        static_cast<fb2k_ui::AccentMode>(simplaylist::headerAccent(_settings.accentMode, _hostParams));

    // The root view is created once and kept for the controller's lifetime;
    // glass mode is a blur layer added beneath the content, not a different
    // root. See -updateGlassEffectView:.
    NSView *container = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 400, 300)];
    container.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    self.view = container;

    // Header bar at the top, scroll view below it: -layoutHeaderAndScrollView sets both frames once both exist.
    _headerBar = [[SimPlaylistHeaderBar alloc] initWithFrame:NSZeroRect];
    _headerBar.autoresizingMask = NSViewWidthSizable | NSViewMinYMargin;
    _headerBar.headerSize = headerSize;
    _headerBar.accentMode = accentMode;
    [container addSubview:_headerBar];

    // A panel that shows a playlist by jl_bind=guid has a band above the header (D224), at its size and accent, which says
    // which playlist from the first open on (-refreshBand). Every other panel has none, and its frames are as before.
    if (simplaylist::showsBand(_hostParams)) {
        _band = [[SimPlaylistRoleBand alloc] initWithFrame:NSZeroRect];
        _band.headerSize = headerSize;
        _band.accentMode = accentMode;
        // A role panel's settings, Browsing and the search, are on the Behavior page (S47).
        const BOOL role = _hostParams.bind == simplaylist::PanelBindKind::Browser ||
                          _hostParams.bind == simplaylist::PanelBindKind::NowPlaying;
        _band.onPreferences = ^{
            if (role) {
                SimPlaylistShowBehaviorPage();
            } else {
                SimPlaylistShowPreferencesPage();
            }
        };
        [container addSubview:_band];
    }

    _scrollView = [[NSScrollView alloc] initWithFrame:NSZeroRect];
    [self layoutHeaderAndScrollView];
    _scrollView.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    _scrollView.hasVerticalScroller = YES;
    _scrollView.hasHorizontalScroller = YES;
    _scrollView.autohidesScrollers = YES;
    _scrollView.borderType = NSNoBorder;
    _scrollView.wantsLayer = YES;  // Enable smooth scrolling optimizations

    // Create playlist view
    _playlistView = [[SimPlaylistView alloc] initWithFrame:NSMakeRect(0, 0, 400, 300)];
    _playlistView.delegate = self;
    // A panel that opens in Rows or Grid has no group column from its first values (DisplayStyle.h). Its header was laid
    // out hidden above, from the same settings.
    [_columnsController setGroupColumnHidden:!simplaylist::styleShowsGroupColumn(_settings.displayStyle)];
    [_columnsController attachHeaderBar:_headerBar
                                   view:_playlistView
                             scrollView:_scrollView];
    _playlistView.wantsLayer = YES;  // Layer backing for smooth drawing
    // Row height, header style and spacing come from the settings here, the same
    // as after a settings change. commonInit has only plain defaults, so without
    // this Compact and Large users would get 22 pt rows after every launch.
    // The style's metrics are the view's alone (DisplayStyle.h): List's are its settings as they are.
    // Configure scroll view and set document view
    _scrollView.documentView = _playlistView;
    [container addSubview:_scrollView];
    [self loadRowsColumnsIfShown];
    // With both subviews in, the blur layer goes beneath them.
    [self applyViewSettings];
    [NSWorkspace.sharedWorkspace.notificationCenter addObserver:self
        selector:@selector(displayOptionsChanged:) name:NSWorkspaceAccessibilityDisplayOptionsDidChangeNotification object:nil];

    // Observe scroll changes to sync header
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(scrollViewDidScroll:)
                                                 name:NSViewBoundsDidChangeNotification
                                               object:_scrollView.contentView];
    _scrollView.contentView.postsBoundsChangedNotifications = YES;

    // A drag of the scroller's knob, for what detection sends back meanwhile (S23): the knob watcher's live scroll.
    [_knobWatcher observeLiveScrollOf:_scrollView];

    // Observe settings changes from preferences. The controller is the sole
    // observer for the whole panel: it drives [_playlistView applySettings:]
    // explicitly rather than letting the view register alongside it and relying
    // on notification delivery order (see the note in SimPlaylistView.mm). Both
    // names land in one handler, which goes by what differs.
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(handleSettingsChanged:)
                                                 name:SimPlaylistSettingsChangedNotification
                                               object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(handleSettingsChanged:)
                                                 name:SimPlaylistRedrawNeededNotification
                                               object:nil];
    // The router's "browsing changed" (K4), for every panel: the echo goes with Browsing (W17, BC-F), in a panel showing
    // the Browser whether or not it's a role panel. A role panel also hears it for its playlist (-roleBindWillLoad).
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(handleBrowsingChangedEcho:)
                                                 name:SimPlaylistBrowsingChangedNotification
                                               object:nil];

    // The rows' art, decorations and column values (SimPlaylistRowProvider), and the view's data source: it hears
    // the art cache's answers from here, and makes the decorator coordinator, nil with zero providers.
    __weak typeof(self) weakSelf = self;
    _rows = [[SimPlaylistRowProvider alloc] initWithView:_playlistView
                                                 columns:_columnsController
                                                    host:_host
                                                 session:_session.get()
                                          activePlaylist:^BOOL(t_size *outPlaylist) {
                                              typeof(self) strongSelf = weakSelf;
                                              return strongSelf ? [strongSelf resolvePanelPlaylist:outPlaylist] : NO;
                                          }
                                            textPlaylist:[self textPlaylistBlock]];
    // Nothing calls the panel side between the view's making and this: the first is the open below.
    _panel.attach(_playlistView, _rows);
    _playlistView.dataSource = _rows;
    if (_rows.decorationCoordinator) {
        // View and header bar must agree or columns misalign against headers
        const CGFloat gutterWidth = 16;
        _playlistView.decorationGutterWidth = gutterWidth;
        _playlistView.decorationsEnabled = YES;
        _headerBar.decorationGutterWidth = gutterWidth;
    }

    // Register for callbacks
    SimPlaylistCallbackManager_registerController(self);

    // A role panel hears the router's "browsing changed" (K4) from before its first open, and asks for its playlist one
    // hop after it (K17). Nothing for any other panel.
    [self roleBindWillLoad];

    // Initial data load
    [self rebuildFromPlaylist];

    [self roleBindDidLoad];

    // Start selection tracking so Selection Properties (sections=metadata) reflects this view; a bound panel's holder
    // waits for its view to become first responder (D209, K10).
    _panel.followSelection(simplaylist::SelectionMoment::Loaded);

    // Auto-resize columns to fit view
    [_columnsController refit];
    // Cmd+Shift+F in this window goes to its search field (design S37, H5): the app's one monitor, from the first panel.
    simplaylist::installSearchPageShortcut();
    SPL_END(load_view);
}

- (void)scrollViewDidScroll:(NSNotification *)notification {
    // Sync header bar horizontal scroll with content
    NSClipView *clipView = _scrollView.contentView;
    [_headerBar setScrollOffset:clipView.bounds.origin.x];
    [_playlistView markArtColumnOutsideView];
    [_playlistView viewportDidMove];  // the link under the mouse (K6)
    // The background builder waits a few seconds after the last of these (N1).
    simplaylist::backgroundBuilderNoteActivity();
    SPL_ON_SCROLL(_playlistView);
}

// The column header at the root's top, at its size's height, and the scroll view below it, through
// SimPlaylistLayoutPanelStack (SimPlaylistRoleBand.h). With jl_chrome=none (core/simplaylist/PanelHostParams.h, showsHeader), or in a
// display style with no column header (Rows and Grid, DisplayStyle.h), the header is hidden and the scroll view takes the
// root's full height. The hidden header keeps its frame, its columns and its place as the columns controller's header: it
// only takes no clicks, so that panel has no column menu, resize or reorder. A bound panel's band (D224) sits above the
// header at the same height, in every style, and the header and the scroll view are stacked under it. The root isn't
// flipped: y grows upward. While the find bar is open (H4, SimPlaylistController+Find.h) it sits at the root's top and the
// rest is stacked under it.
- (void)layoutHeaderAndScrollView {
    SimPlaylistLayoutPanelStack(self.view, _band, _headerBar, _scrollView, [self showsColumnHeaderFor:_settings],
                                fb2k_ui::headerHeight(_headerBar.headerSize), [self findBarHeight]);
    [self findPlaceBar];
}

// Whether the column header shows under these settings: the host's chrome has one and the display style does.
- (BOOL)showsColumnHeaderFor:(const simplaylist::SimPlaylistSettings &)settings {
    return simplaylist::showsHeader(_hostParams) && simplaylist::styleShowsColumnHeader(settings.displayStyle);
}

// Rows' columns (K3), as the panel's style becomes Rows and before the view takes the settings that draw it. While a Display
// Style preview is what shows Rows, the load only reads; the panel's next ordinary one comes after the choice or the end.
- (void)loadRowsColumnsIfShown {
    if (_settings.displayStyle != simplaylist::kDisplayStyleRows) return;
    [_columnsController loadRowsColumnsReadOnly:_stylePreview.active() && !_stylePreview.committed()];
}

// Only the controller knows whether the shell owns the backdrop. A style preview and an
// accessibility change must make the same decision as the initial load and a live toggle.
- (void)applyViewSettings {
    const auto background = simplaylist::panelBackground(_settings.glass, _hostParams, fb2k_ui::shouldReduceTransparency());
    [_playlistView applySettings:simplaylist::styledViewSettings(_settings)
                     transparent:!background.fill glassFinish:background.glassFinish];
    [self updateGlassEffectView:background.ownBlur];
    _headerBar.glassBackground = !background.fill;
    _headerBar.glassFinish = background.glassFinish;
    _band.glassBackground = !background.fill;
    fb2k_ui::configureScrollViewForGlass(_scrollView, !background.fill);
}

- (void)displayOptionsChanged:(NSNotification *)notification {
    [self applyViewSettings];
    [_headerBar setNeedsDisplay:YES];
    [_band setNeedsDisplay:YES];
}

// Add or remove the blur layer behind the header and scroll view.
//
// This used to build a new NSVisualEffectView or NSView, move the header and
// scroll view into it, and assign it to self.view. -[NSViewController setView:]
// does not re-parent: the host's split and tab containers kept displaying the
// old root, now emptied of its subviews, so toggling Glass background blanked
// every panel until restart — the opposite of the live toggle it announced.
// Adding and removing a background subview under a permanent root is the
// pattern the waveform seekbar uses, and it needs no cooperation from the host.
- (void)updateGlassEffectView:(BOOL)glass {
    if (glass == (_glassEffectView != nil)) return;

    if (glass) {
        // Shared helper, so the material and blending match the other
        // components' glass mode.
        _glassEffectView = (NSVisualEffectView *)fb2k_ui::createGlassContainer(self.view.bounds);
        _glassEffectView.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
        [self.view addSubview:_glassEffectView positioned:NSWindowBelow relativeTo:nil];
    } else {
        [_glassEffectView removeFromSuperview];
        _glassEffectView = nil;
    }
}

// A change costs what differs, whichever notification brought it: a redraw, a derive from
// the raw layout, or detection. No difference, no work.
- (void)handleSettingsChanged:(NSNotification *)notification {
    simplaylist::runGuarded("Settings change", ^{
        // Not one of the settings: the art size can pull it wider, and a gesture here may be
        // ahead of what's stored.
        [_columnsController applyStoredGroupColumnWidth];

        [[maybe_unused]] const unsigned classes = [self applyStoredSettingsFold];
        // When this is marked everything but detection is done. The probe's shots go by it,
        // since a change that needs no detection begins no rebuild.
        SPL_MARK(settings_applied, (int32_t)classes);
    });
}

// The settings as stored, as this panel shows them, with what differs from those it shows applied; the classes applied.
// While the Display Style menu shows an option on this panel, the option is kept over what's stored, so another panel's
// change, or the option's own keys once chosen, can't undo the preview (core/simplaylist/StylePreview.h). The stored settings carry the
// style the playlist's kind pins (-panelStoredSettings), under the overlay, so the menu previews other styles over it. With
// jl_style its style over either (D221), so a stored style change finds nothing here.
// A welcome session here ends, with no step, once the pin just resolved takes the playlist on screen off Main's style (I2,
// -endWelcomeLookIfPinnedAway): Browsing turned on with the Browser shown, a mark, a kind style chosen. The fold then
// applies the stored settings without the look, as the adopt does for a switch.
- (unsigned)applyStoredSettingsFold {
    const simplaylist::SimPlaylistSettings stored = [self panelStoredSettings];
    [self endWelcomeLookIfPinnedAway];
    const simplaylist::SimPlaylistSettings next =
        simplaylist::withLayoutStyle(_stylePreview.overlay(stored), _hostParams.style);
    const unsigned classes = simplaylist::diffSettings(_settings, next);
    if (classes != 0) [self applySettings:next classes:classes];
    // A style this panel showed as a preview and is now its own finds nothing to apply, and may owe the ordinary load.
    [self loadRowsColumnsIfShown];
    return classes;
}

#pragma mark - Display style by playlist kind (display-profiles design A.2-A.4)

// The panel's role bind as the kind goes by it: a role panel's kind is its role's, whatever it shows.
- (simplaylist::KindRoleBind)kindRoleBind {
    switch (_hostParams.bind) {
        case simplaylist::PanelBindKind::Browser: return simplaylist::KindRoleBind::Browser;
        case simplaylist::PanelBindKind::NowPlaying: return simplaylist::KindRoleBind::NowPlaying;
        default: return simplaylist::KindRoleBind::None;
    }
}

// The playlist whose kind the panel goes by: none for a role panel, which its role decides, so its router target is never
// asked; the playlist on screen; before the first open, the one that open will show.
- (std::optional<simplaylist::PlaylistRef>)kindShown {
    if ([self kindRoleBind] != simplaylist::KindRoleBind::None) return std::nullopt;
    if (_session->current()) return _session->current();
    if (_session->counts().opens == 0) return _session->target();
    return std::nullopt;
}

// What the panel would resolve for shown (Integration/PlaylistKindsService.h): its kind and the style its settings take,
// jl_style first. Reads the owner keys only with Browsing on and the kind keys only for a Linked or Search playlist.
- (simplaylist::KindPin)kindPinFor:(const std::optional<simplaylist::PlaylistRef> &)shown {
    return simplaylist::resolvePanelKindPin([self kindRoleBind], shown, _hostParams.style);
}

- (simplaylist::SimPlaylistSettings)panelStoredSettings {
    _kindPin = [self kindPinFor:[self kindShown]];
    return simplaylist::withLayoutStyle(simplaylist::loadSettings(), _kindPin.style);
}

// I2 (display-profiles design A.4 case b, A.5): the welcome sheet's look is Main's, so a welcome session on this panel ends
// once _kindPin, just resolved, takes the panel off Main's style (core/simplaylist/KindStyle.h's welcomeLookEnds): with no step, its
// column widths released, and no switch pin kept from it. Done's keep and Skip's revert then find no session here, and
// the caller applies the playlist's own settings: the adopt inside an open, the fold after a settings or browsing
// change. Whether it ended one.
- (BOOL)endWelcomeLookIfPinnedAway {
    const bool welcome = _stylePreview.active() && _stylePreview.owner() == simplaylist::StylePreviewOwner::Welcome;
    if (!simplaylist::welcomeLookEnds(_kindPin, welcome)) return NO;
    _switchPinHeldAtPreview = NO;
    _stylePreview.end(simplaylist::StylePreviewOwner::Welcome);
    [_columnsController releaseColumnWidthsForPreview];
    return YES;
}

// See SimPlaylistController+Styles.h. A switch between playlists that pin the same style (two Main playlists, a classic
// launch's every switch) reads nothing more than the kinds key and costs nothing more. Otherwise -handleSettingsChanged:'s
// fold for the incoming playlist, preview overlay included, so a menu session shows its option there too and its revert
// steps to that playlist's own style; and only its display style is taken (core/simplaylist/KindStyle.h's adoptedSettings), with the
// look's keys too when the welcome session ended here.
- (void)adoptStyleForOpen:(const std::optional<simplaylist::PlaylistRef> &)ref {
    simplaylist::refreshPlaylistKinds();
    const simplaylist::KindPin pin =
        [self kindPinFor:[self kindRoleBind] == simplaylist::KindRoleBind::None ? ref
                                                                                 : std::optional<simplaylist::PlaylistRef>()];
    const bool pinChanged = pin.style != _kindPin.style;
    _kindPin = pin;
    if (!pinChanged) return;
    // I2: the incoming playlist's style isn't Main's, so the welcome sheet's look doesn't belong on it. The session ends
    // with no step: this open shows the playlist in its own style, and Done's keep and Skip's revert find no session here.
    const bool endedLook = [self endWelcomeLookIfPinnedAway];
    const simplaylist::SimPlaylistSettings folded = simplaylist::withLayoutStyle(
        _stylePreview.overlay(simplaylist::withLayoutStyle(simplaylist::loadSettings(), pin.style)), _hostParams.style);
    const std::optional<simplaylist::SimPlaylistSettings> adopted = simplaylist::adoptedSettings(_settings, folded, endedLook);
#if SIMPLAYLIST_PROBE
    simplaylist::notePlaylistKindsAdopt(adopted.has_value());
#endif
    if (!adopted) {
        [self loadRowsColumnsIfShown];  // a welcome session that ended here had only read them
        return;
    }
    // The style-change half of -applySettings:classes:anchor:, while the view still has the outgoing rows: the group
    // column and the header, then the view. The open's push derives from _settings, so it derives once, in this style.
    const BOOL styleChanged = adopted->displayStyle != _settings.displayStyle;
    _settings = *adopted;
    [self loadRowsColumnsIfShown];
    if (styleChanged) {
        [_columnsController setGroupColumnHiddenDeferringPost:!simplaylist::styleShowsGroupColumn(_settings.displayStyle)];
        [self layoutHeaderAndScrollView];
    }
    [self applyViewSettings];
}

- (void)applySettings:(const simplaylist::SimPlaylistSettings &)next classes:(unsigned)classes {
    // Before anything changes: the session takes the anchor, then a new style's group column and header go or come,
    // then the view takes the settings, then the session does what the classes need with it.
    std::optional<simplaylist::ScrollAnchor> anchor = _session->beginSettingsChange();
    // A switch from or to Rows or Grid, or between their options (StylePreview.h, isStyleSwitch). Into another style the
    // track keeps its screen y where it can (D177): from the first track at or below the viewport's top, read through the
    // old rows before they change (DisplayStyle.h), re-based for the column header that went or came. Within one, the
    // anchor as captured. D190: the pin a switch takes is kept while the viewport stays where the switch left it, so the
    // next switch re-bases from it again rather than from a capture of the style in between; a fresh pin gives what the
    // capture alone gave. A change that detects again opens the list, which no pin outlives.
    const BOOL switched = anchor && simplaylist::isStyleSwitch(_settings, next);
    const BOOL keepsPin = switched && !(classes & simplaylist::kGrouping);
    if (switched) {
        const simplaylist::StylePin fresh = [self stylePinOfCapture:*anchor];
        const simplaylist::StylePin pin = keepsPin ? _styleSwitchPin.pinFor([self viewportMark], fresh) : fresh;
        anchor = simplaylist::pinnedAnchor(pin, next.displayStyle, [self columnHeaderTopFor:next]);
    }
    [self applySettings:next classes:classes anchor:anchor];
    if (keepsPin) {
        _styleSwitchPin.landed([self viewportMark]);
    } else {
        _styleSwitchPin.drop();
    }
}

- (void)applySettings:(const simplaylist::SimPlaylistSettings &)next
              classes:(unsigned)classes
               anchor:(const std::optional<simplaylist::ScrollAnchor> &)anchor {
    const BOOL styleChanged = next.displayStyle != _settings.displayStyle;
    const simplaylist::SimPlaylistSettings previous = _settings;
    _settings = next;
    [self loadRowsColumnsIfShown];
    const BOOL headerWasShown = [self showsColumnHeaderFor:previous];
    const BOOL headerShown = [self showsColumnHeaderFor:_settings];
    if (styleChanged) {
        // While the view still has its old rows, so what the width and the clip's height set off on the way reads one
        // geometry: the group column (DisplayStyle.h, styleShowsGroupColumn) and the header, which gives or takes the
        // scroll view's height. The header's size is still the old one; a new size lays it out again below.
        [_columnsController setGroupColumnHidden:!simplaylist::styleShowsGroupColumn(_settings.displayStyle)];
        [self layoutHeaderAndScrollView];
    }
    // As in -loadView. The push derives from _settings, whose displayStyle picks the styled derive.
    [self applyViewSettings];

    if (classes & simplaylist::kAppearance) {
        [self applyAppearanceChangedFrom:previous];
    }

    // A hidden header's size moves nothing on screen, unless there's a band, which takes the size whatever the style; a
    // header that came or went moved the viewport's top.
    _session->endSettingsChange(anchor, classes,
                                (previous.headerBarSize != _settings.headerBarSize && (headerShown || _band)) ||
                                    headerWasShown != headerShown);
}

// The offset the track after the anchor's reads as if it were the first in view, for anchorAtOrBelowTop; none for the
// last track.
- (std::optional<double>)offsetOfTrackAfter:(const simplaylist::ScrollAnchor &)anchor {
    double offset = 0;
    if (![_playlistView offsetOfPlaylistIndex:(NSInteger)anchor.index + 1 offset:&offset]) return std::nullopt;
    return offset;
}

- (const simplaylist::SimPlaylistSettings &)appliedSettings {
    return _settings;
}

- (SimPlaylistStyleMenu *)displayStyleMenu {
    return _styleMenu;
}

// The header's own height, from its size in these settings, where it shows (D177's re-base), under a bound panel's band
// at the same height. The band shows in every style, so across a style switch it's on both sides and cancels out (D224).
- (double)columnHeaderTopFor:(const simplaylist::SimPlaylistSettings &)settings {
    const double height = fb2k_ui::headerHeight(static_cast<fb2k_ui::SizeVariant>(settings.headerBarSize));
    const double band = _band ? height : 0;
    if (![self showsColumnHeaderFor:settings]) return band;
    return band + height;
}

- (simplaylist::ViewportMark)viewportMark {
    const NSRect clip = _scrollView.contentView.bounds;
    return simplaylist::ViewportMark{NSMinY(clip), NSWidth(clip), NSHeight(clip), NSHeight(_playlistView.frame),
                                     _playlistView.reloadGeneration};
}

- (simplaylist::StylePin)stylePinOfCapture:(const simplaylist::ScrollAnchor &)captured {
    return simplaylist::pinOfCapture(captured, [self offsetOfTrackAfter:captured], _settings.displayStyle,
                                     [self columnHeaderTopFor:_settings]);
}

- (void)applyAppearanceChangedFrom:(const simplaylist::SimPlaylistSettings &)previous {
    _headerBar.accentMode = static_cast<fb2k_ui::AccentMode>(simplaylist::headerAccent(_settings.accentMode, _hostParams));
    _band.accentMode = _headerBar.accentMode;

    if (previous.headerBarSize != _settings.headerBarSize) {
        _headerBar.headerSize = static_cast<fb2k_ui::SizeVariant>(_settings.headerBarSize);
        _band.headerSize = _headerBar.headerSize;
        const CGFloat scrollHeight = NSHeight(_scrollView.frame);
        [self layoutHeaderAndScrollView];
        // The clip view's height moved with the scroll view's, and a short list's document is as tall as that. Under
        // a hidden header it stays put, unless a band above it took the new size.
        if (NSHeight(_scrollView.frame) != scrollHeight) [_playlistView reloadData];
    }

    // Album colors (experimental): the view has taken the flag and asked for its redraw. The art cache follows the
    // stored option itself, from the same SettingsChanged, panel or none (AlbumArtCache.h).

    if (previous.showGroupDuration != _settings.showGroupDuration) {
        _panel.pushDurations(_session->raw());
    }

    // The queue style is in the strings. The view has already asked for its redraw.
    [_playlistView clearFormattedValuesCache];
    [_headerBar setNeedsDisplay:YES];
}

// A running job looks at this between chunks, and one still queued as it starts. A completion on
// its way to main looks once more. At quit the shutdown gate's flag, which they all read too, stops
// what this can't reach.
- (void)cancelGroupDetection {
    _session->cancelDetection();
}

// At quit, after the saves: the list, the lookups, a held press and a tag edit, which isn't saved, hold the host's
// handles, which mustn't be let go of past on_quit. An answer still to come finds nothing to go by.
- (void)releaseTracksForQuit {
    _session->releaseForQuit();
    [_knobWatcher stopKnobWatch];
    [_playlistView dropPress];
    [_playlistView cancelPendingLink];
    [_playlistView closeTagEdit];
    [self releaseTagEditsForQuit];
}

- (simplaylist::GroupSpec)backgroundBuildSpec {
    return simplaylist::groupSpec(_settings);
}

- (BOOL)isIdleForBackgroundBuild {
    return _session->idleForBackgroundBuild();
}

- (void)dealloc {
    // First: what the panel side queued for a later turn finds it gone, as it found this controller gone from its last
    // release when it held it weakly (SimPlaylistPanelSide::detach).
    _panel.detach();
    // Then: the rows' delayed redraws are cancelled and their pointers to this panel go, the art cache forgets its
    // plan and the decorator providers' callbacks go (-[SimPlaylistRowProvider detach]).
    [_rows detach];
    [_knobWatcher stopKnobWatch];
    [self cancelGroupDetection];
    // Remove notification observers, the knob watcher's live scroll ones with this controller's
    [NSWorkspace.sharedWorkspace.notificationCenter removeObserver:self];
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    [_knobWatcher stopObserving];
    // Unregister from callbacks
    SimPlaylistCallbackManager_unregisterController(self);
    // The status pill may have been this panel's: the host applies its rule again a hop later. Nothing is queued with no
    // status provider (p9s-design S5, C7). Safe off main.
    simplaylistStatusQueuePanelsChanged();
}

#pragma mark - Playlist Data Loading (SPARSE MODEL)

// The active playlist, opened by the session (PlaylistViewportSession.h).
- (void)rebuildFromPlaylist {
    _session->open();
}

- (void)storeColumnGestureForQuit {
    [_columnsController storeGroupColumnGestureForQuit];
}

- (void)persistPositionForQuit {
    _session->persistForQuit();
}

#pragma mark - Playlist Event Handlers

- (void)handlePlaylistSwitched {
    SPL_MARK(h_switch);
    // An open here ends a header sort's mark: another playlist, or this one again for a change no flush brought, which is
    // how the host's undo and redo of the active playlist reach the panel (D303).
    if (_session->openIfDifferent()) [self noteOpened];
}

// See SimPlaylistController+Styles.h.
- (void)noteOpened {
    [self headerSortNoteOpened];
    [self refreshBrowserKind];
}

// A playlist was created, removed, or the tab order was rearranged. Runs on the main queue after
// the SDK has finished mutating, so the active playlist is authoritative here.
//
// Usually the playlist on screen is still active and only its number moved, which changes nothing
// held by ref. Its position stays, and so does a restore or a center on its way. But creating and
// activating, or removing the active playlist, makes another one active, and this event comes
// before the switch: by now both have happened. Both events open it through the session, so
// whichever comes first opens the playlist and the other finds nothing to do.
- (void)handlePlaylistSetChanged {
    // A role panel's playlist may have come or gone: its target asks the router again (W14).
    [self roleTargetInvalidate];
    if (_session->openIfDifferent()) [self noteOpened];
}

// Resolve the playlist a user action should act on: the panel's playlist (the active one, or a bound panel's target),
// while it's the one on screen, with the host's number for it.
//
// A user action arrives from AppKit rather than the SDK, so it can land in the window between the
// active playlist changing and this controller being told. Every mutating delegate resolves
// through here and does nothing when the playlist on screen isn't the panel's: its rows aren't
// that playlist's, so applying the action would mutate the wrong tracks. A rebuild is already on
// its way in that case. A panel that follows the active playlist reads it exactly as before the seam.
- (BOOL)resolvePanelPlaylist:(t_size *)outPlaylist {
    const std::optional<simplaylist::PlaylistRef> &current = _session->current();
    if (!current) return NO;
    if (_session->followsActive()) {
        t_size active = playlist_manager::get()->get_active_playlist();
        if (_host->refAt(active) != current) return NO;
        if (outPlaylist) *outPlaylist = active;
        return YES;
    }
    if (_session->target() != current) return NO;
    const t_size index = _host->indexOf(*current);
    if (index == SIZE_MAX) return NO;
    if (outPlaylist) *outPlaylist = index;
    return YES;
}

// The playlist the rows' column and Rows text is formatted in, for the row provider: nil for a panel that follows the
// active playlist, which keeps the provider's own get_active_playlist(); a bound panel's, the host's number for the
// playlist on screen, SIZE_MAX for none.
- (nullable t_size (^)(void))textPlaylistBlock {
    if (_session->followsActive()) return nil;
    __weak typeof(self) weakSelf = self;
    return ^t_size {
        typeof(self) strongSelf = weakSelf;
        if (!strongSelf) return SIZE_MAX;
        const NSInteger index = strongSelf->_panel.currentPlaylistIndex();
        return index < 0 ? SIZE_MAX : (t_size)index;
    };
}

// One flush of the item and metadb callbacks (PlaylistCallbacks.mm, flushPendingNow): a turn's adds,
// removes, reorders, modifies, replacements and tag updates in one go, which the session applies
// (PlaylistViewportSession::applyChanges).
- (void)applyPlaylistChanges:(const simplaylist::PlaylistChangesPtr &)changes
               changedTracks:(const simplaylist::ChangedTracksPtr &)changedTracks {
    // The edits the session holds its position through, where it applies them (the list on screen, the active one): a
    // Display Style preview's pin moves through them too.
    if (_stylePreview.active() && changes->touchesPlaylist() && [self resolvePanelPlaylist:nullptr]) {
        [self stylePreviewWillApplyChanges:*changes inPlaylist:*_session->current()];
    }
    // A removal refreshed with implicit animations off, and still does: the panels' own callback's, and in a bound
    // panel the bound callback's too (D207). Anything else never did.
    const BOOL removed = changes->removals > 0 || (!_session->followsActive() && changes->boundRemovals > 0);
    if (removed) {
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
    }
    _session->applyChanges(*changes, changedTracks);
    if (removed) [CATransaction commit];
    // The Browser's style goes with what it holds now (S50), in this turn, so its new rows are never drawn in the old one.
    [self refreshKindForChanges:*changes];
    // A header sort's mark ends with an add, a remove, a reorder or a replace of its playlist (P9-D14, N14).
    [self headerSortNoteChanges:*changes];
    // So does a clicked link's wait (K6).
    [self linksNoteChanges:*changes];
    // A role panel's band reads its playlist's origin again after an edit of it (W14, K18).
    [self refreshRoleBandForChanges:*changes];
    // And with Browsing on, a panel showing the Browser its echo after an edit of another playlist, Now Playing (W17).
    [self refreshEchoForChanges:*changes];
    // An open find bar searches the edited playlist again, a moment later (H4).
    [self findNoteChanges:*changes];
}

- (void)refreshKindForChanges:(const simplaylist::PlaylistChanges &)changes {
    const std::optional<simplaylist::PlaylistRef> &current = _session->current();
    if (!current) return;
    for (const simplaylist::PlaylistDelta &delta : changes.deltas) {
        if (delta.ref != *current) continue;
        [self refreshBrowserKind];
        return;
    }
}

// The Browser came to hold a source's radio, or holds none any more (S50, R9): another kind, so its style, as after a
// setting's change. A panel on another playlist, and with Browsing off every panel, asks nothing.
- (void)refreshBrowserKind {
    if (_kindPin.kind != simplaylist::PlaylistKind::Search && _kindPin.kind != simplaylist::PlaylistKind::Radio) return;
    if (!_session->current() || !simplaylist::browsingOn()) return;
    // A saved radio's own edits get here too, and find the kind its mark gives it again.
    if (!simplaylist::browserKindTurns(_kindPin.kind, simplaylist::browserHoldsRadio())) return;
    const simplaylist::KindPin pin = [self kindPinFor:[self kindShown]];
    if (pin.style != _kindPin.style) {
        [self applyStoredSettingsFold];
    } else {
        _kindPin = pin;
    }
}

// After a flush, with Browsing on (W17, D225): a panel whose flush names a playlist other than its own, Now Playing when it
// shows the Browser, reads its echo again (SimPlaylistPanelSide::updateEchoIndicator, which reads nothing more while
// nothing plays). Its own playlist's edits reach it through the session's refresh. With Browsing off nothing is read but
// the cached mode.
- (void)refreshEchoForChanges:(const simplaylist::PlaylistChanges &)changes {
    if (!simplaylist::browsingOn()) return;
    const std::optional<simplaylist::PlaylistRef> &current = _session->current();
    for (const simplaylist::PlaylistDelta &delta : changes.deltas) {
        if (!current || delta.ref != *current) {
            _panel.updateEchoIndicator();
            return;
        }
    }
}

// A panel on the active playlist takes every change the panels' own callback reports, as it always has, and none of the
// bound callback's; a bound panel takes one only in the playlist it shows (PlaylistViewportSession::takesChangeIn).
- (void)handleSelectionChangedInPlaylist:(const std::optional<simplaylist::PlaylistRef> &)ref bound:(BOOL)bound {
    if (!_session->takesChangeIn(ref, bound)) return;
    // Always sync from the SDK. A previous generation-counter optimization
    // skipped "our own" changes here, but it leaked: pushing a selection that
    // matches pm's current state fires NO callback, leaving a generation
    // pending that swallowed the NEXT external change (e.g. Focus Playing Now
    // appearing to do nothing while stale albums stayed highlighted). The
    // sync is a cheap batch mask read; self-initiated changes are visual
    // no-ops because pm already holds exactly what the view shows.
    _panel.syncSelectionFromPlaylist();
    [_playlistView setNeedsDisplay:YES];
    // A bound panel whose view is first responder sets its tracks again (D209); tracking follows the active playlist, and
    // a panel on it that let go of tracking at a bound panel's set takes it back (BC-F).
    _panel.followSelection(simplaylist::SelectionMoment::SelectionChanged);
}

- (void)handleFocusChanged:(NSInteger)fromPlaylistIndex
                        to:(NSInteger)toPlaylistIndex
                inPlaylist:(const std::optional<simplaylist::PlaylistRef> &)ref
                     bound:(BOOL)bound {
    // As the selection's: a change this panel doesn't take neither marks nor moves anything.
    if (!_session->takesChangeIn(ref, bound)) return;
    SPL_MARK(h_focus, (int32_t)toPlaylistIndex);
    // A panel's focus push echoes back here, in every panel. The panel that pushed
    // ignores it: the echo is late, so under key repeat the view is already ahead
    // of it, and it must not scroll, since a group click focuses the group's first
    // track, which can be far above the click. Other panels take the focus and
    // stay put. Any other index came from outside (another component, Delete, a
    // drop), so forget the push and reveal it; panels later in this fan-out then
    // see nothing pushed, which they treat the same way. The commands keep the push
    // and forget it for an index from outside. One push a playlist (D208): a panel on the active playlist looks in the
    // playlist on screen, as before; a bound panel in the playlist the change is in, which is the one it shows.
    const simplaylist::FocusEchoAction action = _session->followsActive()
                                                    ? [_commands focusEchoFor:toPlaylistIndex]
                                                    : [_commands focusEchoFor:toPlaylistIndex inPlaylist:ref];
    if (action == simplaylist::FocusEchoAction::Ignore) return;

    // An edit's own pass reads the host's focus, and the callback for it comes after: the panel has it by then, and another
    // draw of the whole list would change nothing. Setting it redraws.
    if (_playlistView.focusIndex != toPlaylistIndex) _playlistView.focusIndex = toPlaylistIndex;
    if (action == simplaylist::FocusEchoAction::SetAndScroll) {
        if (toPlaylistIndex >= 0) {
            NSInteger row = [_playlistView rowForPlaylistIndex:toPlaylistIndex];
            if (row >= 0) {
                [_playlistView scrollRowToVisible:row];
            }
        }
    }
}

#pragma mark - Playback Event Handlers

- (void)handlePlaybackNewTrack {
    // Clear cached column values so %isplaying%-based columns (e.g. ">" in the Playing
    // column) are re-evaluated for the new track rather than showing stale results.
    [_playlistView clearFormattedValuesCache];
    _panel.updatePlayingIndicator();
    // The echo and Now Playing's band follow the new track (W17); with Browsing off neither reads anything.
    _panel.updateEchoIndicator();
    [self refreshBandForPlayback];
    // Tracking taken back, as another component's set may have ended it; not by a bound panel, nor while a bound panel's
    // view is first responder, which sets its own tracks again then (K10).
    _panel.followSelection(simplaylist::SelectionMoment::NewTrack);
}

- (void)handlePlaybackStopped {
    [_playlistView clearFormattedValuesCache];
    _playlistView.playingIndex = -1;
    // As the playing row: no echo once nothing plays, and Now Playing's band no longer says "Playing from" (W17).
    _playlistView.echoIndex = -1;
    [self refreshBandForPlayback];
}

// Browsing went on or off (K4, on main): the echo is read again, so once it's off no panel draws one, an Active panel
// with the Browser active and a jl_bind=guid panel on it included (BC-F). With it off the read is the cached mode only
// and gives -1, whose setter redraws only a change: a classic panel draws as before.
//
// It may change the kind of the playlist on screen too: the Browser is the search view while Browsing is on and Main while
// it's off (display-profiles design A.2, A.4 case a, I7). The kinds key is read again (A.6, once a turn for every panel),
// and a panel whose pin changes runs -handleSettingsChanged:'s fold, a style switch through -applySettings:classes:. A
// welcome look previewing on the Browser ends there once Browsing on takes it to the search view's style (I2). In mode 0
// nothing reads an owner key, so a classic panel finds the same pin and does nothing more.
- (void)handleBrowsingChangedEcho:(NSNotification *)notification {
    _panel.updateEchoIndicator();
    simplaylist::runGuarded("Browsing change", ^{
        [self linksNoteBrowsing];  // K6: off with it, on again in every panel with a playlist
        simplaylist::refreshPlaylistKinds();
        const simplaylist::KindPin pin = [self kindPinFor:[self kindShown]];
        if (pin.style == _kindPin.style) {
            _kindPin = pin;
            return;
        }
        [self applyStoredSettingsFold];
    });
}

#pragma mark - Queue Event Handlers

- (void)handleQueueChanged {
    [_columnsController invalidateQueueMap];
}

#pragma mark - SimPlaylistViewDelegate

// Sync selection back to the host one hop later, with the view's focus read then (PlaylistCommands). The block
// holds this panel weakly: a closed panel's commands have gone too, and push nothing.
- (void)playlistView:(SimPlaylistView *)view selectionDidChange:(NSIndexSet *)selectedPlaylistIndices {
    __weak SimPlaylistController *weakSelf = self;
    [_commands pushSelection:selectedPlaylistIndices focusAfterHop:^NSInteger {
        SimPlaylistController *strongSelf = weakSelf;
        return strongSelf ? strongSelf.playlistView.focusIndex : -1;
    }];
}

// The track at that index in the playlist on screen, only while it's the active one (PlaylistCommands). At a rebuild
// that's a switch the playlist on screen isn't active any more, so a press held across it goes.
- (id)playlistView:(SimPlaylistView *)view pressedTrackAtIndex:(NSInteger)playlistIndex {
    return [_commands pressedTrackAt:playlistIndex];
}

// Played through the commands, in the playlist on screen while it's the active one, the queue saved and replayed one
// hop later when the setting asks (PlaylistCommands). With Browsing on, in the router's Browser, through its fork into
// Now Playing (D216).
- (void)playlistView:(SimPlaylistView *)view activateIndex:(NSInteger)playlistIndex {
    bool preserveQueue = simplaylist_config::getConfigBool(
        simplaylist_config::kDoubleClickPreservesQueue,
        simplaylist_config::kDefaultDoubleClickPreservesQueue);

    [_commands activateIndex:playlistIndex preserveQueue:preserveQueue];
}

// The links (K6): SimPlaylistController+Links.h's.
- (BOOL)playlistViewLinksLive:(SimPlaylistView *)view {
    __block BOOL live = NO;
    simplaylist::runGuarded("Links", ^{
        live = [self linksLive];
    });
    return live;
}

- (nullable NSString *)playlistView:(SimPlaylistView *)view
                      linkKeyOfKind:(BrowserLinks::LinkKind)kind
                    atPlaylistIndex:(NSInteger)playlistIndex {
    __block NSString *key = nil;
    simplaylist::runGuarded("Link key", ^{
        key = [self linkKeyOfKind:kind atIndex:playlistIndex];
    });
    return key;
}

- (nullable NSArray<NSString *> *)playlistView:(SimPlaylistView *)view
                              linkValuesOfKind:(BrowserLinks::LinkKind)kind
                               atPlaylistIndex:(NSInteger)playlistIndex {
    __block NSArray<NSString *> *values = nil;
    simplaylist::runGuarded("Link values", ^{
        values = [self linkValuesOfKind:kind atIndex:playlistIndex];
    });
    return values;
}

- (BrowserLinks::LinkKind)playlistView:(SimPlaylistView *)view linkKindForGroupRange:(NSRange)range {
    __block BrowserLinks::LinkKind kind = BrowserLinks::LinkKind::None;
    simplaylist::runGuarded("Group link", ^{
        kind = [self linkKindForRange:range];
    });
    return kind;
}

- (void)playlistView:(SimPlaylistView *)view
        navigateLink:(BrowserLinks::LinkKind)kind
               value:(NSString *)value
     atPlaylistIndex:(NSInteger)playlistIndex {
    simplaylist::runGuarded("Go to link", ^{
        [self goToLink:kind value:value atIndex:playlistIndex];
    });
}

// Tag editing (S47): SimPlaylistController+TagEdit.h's.
- (void)playlistView:(SimPlaylistView *)view
    prepareTagEditOfColumnId:(NSString *)columnId
                     pattern:(NSString *)pattern
             atPlaylistIndex:(NSInteger)playlistIndex
                  completion:(void (^)(SimPlaylistTagEdit *_Nullable))completion {
    if (!simplaylist::runGuarded("Tag edit", ^{
            [self prepareTagEditOfColumnId:columnId pattern:pattern atIndex:playlistIndex completion:completion];
        })) {
        completion(nil);
    }
}

- (BOOL)playlistView:(SimPlaylistView *)view tagEdit:(SimPlaylistTagEdit *)edit isAtPlaylistIndex:(NSInteger)playlistIndex {
    __block BOOL there = NO;
    simplaylist::runGuarded("Tag edit", ^{
        there = [self tagEdit:edit isAtIndex:playlistIndex];
    });
    return there;
}

- (BOOL)playlistView:(SimPlaylistView *)view saveTagEdit:(SimPlaylistTagEdit *)edit text:(NSString *)text {
    __block BOOL taken = NO;
    simplaylist::runGuarded("Tag edit", ^{
        taken = [self saveTagEdit:edit text:text];
    });
    return taken;
}

- (void)playlistView:(SimPlaylistView *)view
    contextMenuForIndices:(NSIndexSet *)playlistIndices
             clickedIndex:(NSInteger)clickedIndex
                  atPoint:(NSPoint)point {
    // The tracks only from the playlist on screen while it's the panel's (the active one, or a bound panel's).
    t_size activePlaylist;
    const BOOL active = [self resolvePanelPlaylist:&activePlaylist];
    metadb_handle_list handles;
    metadb_handle_ptr clicked;  // the track under the mouse, which the Go to items are for (K6): none on empty space
    if (active) {
        auto pm = playlist_manager::get();
        if (clickedIndex >= 0) pm->playlist_get_item_handle(clicked, activePlaylist, (t_size)clickedIndex);
        t_size itemCount = pm->playlist_get_item_count(activePlaylist);

        // Collect indices to array first (can't modify C++ objects in blocks)
        NSMutableArray<NSNumber *> *indices = [NSMutableArray array];
        [playlistIndices enumerateIndexesUsingBlock:^(NSUInteger idx, BOOL *stop) {
            if (idx < itemCount) {
                [indices addObject:@(idx)];
            }
        }];

        // Now collect handles
        for (NSNumber *num in indices) {
            metadb_handle_ptr handle;
            if (pm->playlist_get_item_handle(handle, activePlaylist, (t_size)[num integerValue])) {
                handles.add_item(handle);
            }
        }
    }

    // No tracks (empty space with nothing selected, or no active playlist on screen): in Rows and Grid, which have no
    // column header to right-click, the Display Style menu on its own, whatever the panel shows (p6-design D180). List
    // shows nothing here, as before (core/simplaylist/DisplayStyleOptions.h, rightClickMenu).
    switch (simplaylist::rightClickMenu(_settings.displayStyle, active, handles.get_count())) {
        case simplaylist::RightClickMenu::None:
            return;
        case simplaylist::RightClickMenu::DisplayStyle: {
            // Its live preview keeps the viewport's capture in place, as nothing was right-clicked.
            const NSPoint screenPoint = [view.window convertPointToScreen:[view convertPoint:point toView:nil]];
            [self pinStylePreviewToCapture];
            [[_styleMenu standaloneMenu] popUpMenuPositioningItem:nil atLocation:screenPoint inView:nil];
            [self styleMenuTrackingDidReturn];
            return;
        }
        case simplaylist::RightClickMenu::Tracks:
            break;
    }

    // Build context menu. Its Display Style submenu's live preview keeps the right-clicked track in place.
    [self pinStylePreviewAtPoint:point];
    [_contextMenu showForHandles:handles clickedTrack:clicked atPoint:point inView:view];
    [self styleMenuTrackingDidReturn];
}

// A Delete key in a panel showing the router's Browser with Browsing on (S43, K1): taken, and nothing is removed. A fresh
// Backspace goes back to the results the Browser's Show came from, while it holds one; a repeat and forward delete do
// nothing. NO anywhere else, with nothing read past the mode in mode 0, and the view goes on to the removal below.
- (BOOL)playlistView:(SimPlaylistView *)view handlesDeleteKey:(NSEvent *)event {
    __block BOOL browser = NO;
    simplaylist::runGuarded("Delete key", ^{
        browser = [self->_commands showsBrowser];
        if (!browser || !simplaylist::isBackKey(event)) return;
        if (self.backToResults) {
            self.backToResults();
        } else {
            simplaylist::runBackToResults(self.view.window);
        }
    });
    return browser;
}

// Left or Right in List or Rows, in a panel showing the Browser (S46): the search's other source, while the Browser holds
// what a source's Return showed. NO anywhere else, and the key goes on as before.
- (BOOL)playlistView:(SimPlaylistView *)view showsSourceBy:(NSInteger)delta {
    __block BOOL taken = NO;
    simplaylist::runGuarded("Source key", ^{
        if (![self->_commands showsBrowser]) return;
        if (self.switchSource) {
            taken = self.switchSource(delta);
            return;
        }
        id<SimPlaylistSearchFieldOwner> owner = simplaylist::backOwner(self.view.window);
        if (simplaylist::searchFieldOwnerShowsIn([owner searchFieldOwnerView], self.view.window) &&
            [owner respondsToSelector:@selector(showSourceFromBrowser:)]) {
            taken = [owner showSourceFromBrowser:delta];  // the focus stays in this panel
        }
    });
    return taken;
}

// Up on the first track in List or Rows (S49): the field, in a jl_search's own Browser only. NO anywhere else.
- (BOOL)playlistViewMovesUpToField:(SimPlaylistView *)view {
    if (!self.toField) return NO;
    __block BOOL taken = NO;
    simplaylist::runGuarded("Field key", ^{
        taken = [self->_commands showsBrowser];
        if (taken) self.toField();
    });
    return taken;
}

// A Move from another playlist copies into the Browser (S43, K1): what the drag's cursor says, as the commands do it.
- (BOOL)playlistViewTakesMovesAsCopies:(SimPlaylistView *)view {
    return [self showsBrowserPlaylist];
}

- (BOOL)showsBrowserPlaylist {
    __block BOOL browser = NO;
    simplaylist::runGuarded("Browser panel", ^{
        browser = [self->_commands showsBrowser];
    });
    return browser;
}

// The Delete key: the view's selection removed through the commands, as the context menu's Remove does.
- (void)playlistView:(SimPlaylistView *)view removeIndices:(NSIndexSet *)indices {
    [_commands removeIndices:indices];
}

// Cmd+Z and Cmd+Shift+Z: the panel's playlist's undo and redo through the commands (the active playlist's, with no
// target), with no gate, whatever is on screen (PlaylistCommands). The undo of a header sort while its mark is live is the
// panel's own reorder (P9-8, SimPlaylistController+HeaderSort.h); redo never is.
- (void)playlistViewRequestsUndo:(SimPlaylistView *)view {
    simplaylist::runGuarded("Undo/redo", ^{
        [self undoWithHeaderSortMark];
    });
}

- (void)playlistViewRequestsRedo:(SimPlaylistView *)view {
    simplaylist::runGuarded("Undo/redo", ^{
        [self->_commands redoPanelPlaylist];
    });
}

// Space: pause or resume while playing or paused, otherwise play (SdkPlaylistHost::togglePlayPause). With Browsing on, in
// the router's Browser while stopped, the view's focus played through the router's fork as a double click plays it, the
// queue kept as the setting says (PlaylistCommands, D222).
- (void)playlistViewRequestsPlayPause:(SimPlaylistView *)view {
    const NSInteger focus = view.focusIndex;
    NSIndexSet *selection = view.selectedIndices;
    simplaylist::runGuarded("Play/pause", ^{
        const bool browsing = self->_host->browsingOn();
        const bool preserveQueue = browsing && simplaylist_config::getConfigBool(
            simplaylist_config::kDoubleClickPreservesQueue, simplaylist_config::kDefaultDoubleClickPreservesQueue);
        [self->_commands playPauseWithFocus:focus selection:selection preserveQueue:preserveQueue];
    });
}

// Option+Return (W16, K14): Show in Browser, the view's selection into the router's Browser, when it applies in this panel
// (Browsing on, not the Browser: PlaylistCommands). With no Browser panel the user can see (S21) it writes nothing and
// beeps, the key taken. Otherwise NO, with nothing read past the mode in mode 0, and the view plays the focus as Return
// does, as before.
- (BOOL)playlistView:(SimPlaylistView *)view
    handleReturnWithModifiers:(NSEventModifierFlags)modifiers
                   focusIndex:(NSInteger)focusIndex {
    NSIndexSet *selection = [view.selectedIndices copy];
    __block BOOL taken = NO;
    simplaylist::runGuarded("Show in Browser", ^{
        if (![self->_commands mayShowInBrowser]) return;
        taken = YES;
        if (!SimPlaylistVisibleBrowserPanelExists()) {
            NSBeep();
            return;
        }
        [self->_commands showIndices:selection];
    });
    return taken;
}

// Cmd+F: the panel's find bar (H4, design S37; SimPlaylistController+Find.h). Cmd+Shift+F goes to the window's search
// field (Integration/SearchPageShortcut.h).
- (void)playlistViewRequestsFind:(SimPlaylistView *)view {
    [self findOpen];
}

// Cmd+G and Cmd+Shift+G: the next or previous match while the find bar is open; NO otherwise, for the menu bar.
- (BOOL)playlistView:(SimPlaylistView *)view requestsFindNextBackward:(BOOL)backward {
    return [self findStepBackward:backward];
}

// The clip's width changed (the view's watch on its clip, inside its frame_cb): the columns fit to it, unless they
// already have. The view sizes its document after this.
- (void)playlistView:(SimPlaylistView *)view visibleWidthDidChange:(CGFloat)width {
    [_columnsController refitIfClipWidthChanged];
}

// Selection Properties follows the first responder (D209): a bound panel sets its own tracks, a panel on the active
// playlist takes tracking back while a bound panel exists; with none, nothing, but for a panel that let go of tracking
// while one did (BC-F). Inside AppKit's -makeFirstResponder:, so guarded.
- (void)playlistViewDidBecomeFirstResponder:(SimPlaylistView *)view {
    if (simplaylist::hostIsShuttingDown()) return;  // a tag edit closed by the quit gives the focus back a turn later
    simplaylist::runGuarded("Selection holder", ^{
        self->_panel.followSelection(simplaylist::SelectionMoment::BecameFirstResponder);
    });
}

#pragma mark - SimPlaylistContextMenuHost

// The view's selection at the click, removed through the commands, as the Delete key does.
- (void)contextMenuRemoveSelection {
    [_commands removeIndices:_playlistView.selectedIndices];
}

// The menu's Show in Browser (W16): the view's selection at the click, as Option+Return shows it.
- (void)contextMenuShowSelectionInBrowser {
    NSIndexSet *selection = [_playlistView.selectedIndices copy];
    simplaylist::runGuarded("Show in Browser", ^{
        [self->_commands showIndices:selection];
    });
}

// The menu's Go to items (K6): SimPlaylistController+Links.h's.
- (nullable NSString *)contextMenuGoToTitleOfKind:(BrowserLinks::LinkKind)kind forTrack:(const metadb_handle_ptr &)track {
    return [self goToTitleOfKind:kind forTrack:track];
}

- (NSArray<SimPlaylistGoToTag *> *)contextMenuGoToTagsForTrack:(const metadb_handle_ptr &)track {
    return [self goToTagsForTrack:track];
}

- (NSArray<SimPlaylistSourceItem *> *)contextMenuSourceItemsForTrack:(const metadb_handle_ptr &)track {
    return [self sourceItemsForTrack:track];
}

- (void)contextMenuGoToSource:(SimPlaylistSourceItem *)item fromTrack:(const metadb_handle_ptr &)track {
    [self goToSource:item fromTrack:track];
}

- (void)contextMenuGoTo:(BrowserLinks::LinkKind)kind value:(NSString *)value fromTrack:(const metadb_handle_ptr &)track {
    [self goTo:kind value:value fromTrack:track];
}

- (void)contextMenuCenterPlaylistIndex:(NSInteger)index inPlaylist:(t_size)playlist {
    const std::optional<simplaylist::PlaylistRef> target = _host->refAt(playlist);
    if (!target) return;
    // A bound panel centres only its own playlist, on screen, and never makes another one active (p7-design 3.3): the
    // menu offers it nothing else (-contextMenuMayFocusPlayingIn:).
    if (!_session->followsActive()) {
        if (target == _session->current()) _session->requestCenter(*target, (size_t)index);
        return;
    }
    // Centred at once if it's on screen, otherwise once the target playlist has opened, ahead of its saved anchor.
    // The index is the playing item's, which the menu has checked is in the list.
    if (_session->requestCenter(*target, (size_t)index)) playlist_manager::get()->set_active_playlist(playlist);
}

// Focus Playing Now: in a panel that follows the active playlist, whichever playlist plays, as before; in a bound panel only
// while it plays the playlist on screen.
- (BOOL)contextMenuMayFocusPlayingIn:(t_size)playlist {
    if (_session->followsActive()) return YES;
    t_size own = SIZE_MAX;
    return [self resolvePanelPlaylist:&own] && own == playlist;
}

- (DecorationCoordinator *)contextMenuDecorationCoordinator {
    return _rows.decorationCoordinator;
}

- (NSMenuItem *)contextMenuDisplayStyleItem {
    return [_styleMenu displayStyleItem];
}

#pragma mark - SimPlaylistColumnsHost

- (void)columnsControllerDidChangeColumns:(SimPlaylistColumnsController *)controller {
    [_playlistView clearFormattedValuesCache];
    if (!_playlistView.drawsRowsColumns) [_playlistView setNeedsDisplay:YES];
    // The header sort's mark goes with its column (P9-D14).
    [self headerSortNoteColumnsChanged];
}

// The header sort (P9-7): SimPlaylistController+HeaderSort.mm's.
- (std::vector<simplaylist::HeaderSortItem>)columnsController:(SimPlaylistColumnsController *)controller
                                           sortStateForColumn:(ColumnDefinition *)column {
    return [self headerSortItemsForColumn:column];
}

- (void)columnsController:(SimPlaylistColumnsController *)controller
             sortByColumn:(ColumnDefinition *)column
                direction:(NSNumber *)descending {
    [self headerSortColumn:column descending:descending];
}

- (void)columnsControllerUndoSort:(SimPlaylistColumnsController *)controller {
    [self headerUndoSort];
}

- (NSInteger)columnsControllerCurrentPlaylist:(SimPlaylistColumnsController *)controller {
    return _panel.currentPlaylistIndex();
}

- (NSMenuItem *)columnsControllerDisplayStyleItem:(SimPlaylistColumnsController *)controller {
    return [_styleMenu displayStyleItem];
}

// Queued through the commands, in the playlist on screen while it's the active one; indices past the end are left
// out (PlaylistCommands). With Browsing on, in Browser and Now Playing by handle (D223).
- (void)playlistView:(SimPlaylistView *)view queueIndices:(NSIndexSet *)playlistIndices {
    [_commands queueIndices:playlistIndices];
}

- (void)playlistView:(SimPlaylistView *)view didChangeGroupColumnWidth:(CGFloat)newWidth {
    [_columnsController viewDidChangeGroupColumnWidth:newWidth];
}

#pragma mark - Drag & Drop

// A drop, as the view read it (SimPlaylistDropPayload): its console lines first, as the view printed them before it
// called a drop method, then the commands. A capture this process's drag start took: the commands work out from it
// whether to reorder, copy or move, whichever playlist is showing by now. A payload with no capture: its paths, copied,
// as its indices name another process's playlists. TIDAL's URLs in the order it chose, other URLs sorted, and foobar2000
// locations as they are. The commands read the gate and the add lock as each lands (PlaylistCommands).
- (void)playlistView:(SimPlaylistView *)view didReceiveDrop:(SimPlaylistDropPayload *)drop atInsertionIndex:(NSInteger)insertionIndex {
    for (NSString *note in drop.notes) FB2K_console_formatter() << (note.UTF8String ?: "");
    if (_settings.debugRendering) {
        for (NSString *note in drop.debugNotes) FB2K_console_formatter() << (note.UTF8String ?: "");
    }
    switch (drop.kind) {
        case SimPlaylistDropKindCapture: {
            id snapshot = drop.capture;
            if (![snapshot isKindOfClass:[SimPlaylistDragCapture class]]) return;
            const BOOL move = drop.move;
            // Removal is the last step, so an exception anywhere leaves the source intact.
            simplaylist::runGuarded("Playlist drop", ^{
                [self->_commands receiveCapture:snapshot atInsertionIndex:insertionIndex move:move];
            });
            break;
        }
        case SimPlaylistDropKindPaths:
            [_commands insertPaths:drop.paths atInsertionIndex:insertionIndex];
            break;
        case SimPlaylistDropKindOrderedURLs:
        case SimPlaylistDropKindURLs:
            [_commands importURLs:drop.urls atInsertionIndex:insertionIndex keepOrder:drop.kind == SimPlaylistDropKindOrderedURLs];
            break;
        case SimPlaylistDropKindLocations:
            [_commands insertLocations:drop.paths subsongs:drop.subsongs atInsertionIndex:insertionIndex];
            break;
        case SimPlaylistDropKindNothing:
        case SimPlaylistDropKindRefused:
            break;
    }
}

// What a drag of these indices carries (DragSourceBuilder.h): the capture, taken at drag start through the commands, the
// tracks, their indices and the playlist on screen, while it's the panel's (PlaylistCommands), as by the drop the
// indices may name other tracks or another playlist; the paths and stats are those tracks'. The payload names the
// playlist on screen by the host's number for it now and by its ref, and its indices, but as an empty array from a bound
// panel whose playlist isn't active (D220).
- (nullable SimPlaylistDragSource *)playlistView:(SimPlaylistView *)view dragSourceForIndices:(NSIndexSet *)indices {
    __block SimPlaylistDragCapture *capture = nil;
    __block BOOL fromBrowser = NO;
    simplaylist::runGuarded("Drag snapshot", ^{
        fromBrowser = [self->_commands showsBrowser];
        capture = [self->_commands captureIndices:indices];
    });
    view.dragFromProtected = fromBrowser;  // S43, K1: a drop elsewhere copies, and the cursor there says so
    const std::optional<simplaylist::PlaylistRef> &current = _session->current();
    NSString *sourceRef = current ? @(current->toString().c_str()) : nil;
    return simplaylist::buildDragSource(indices, capture, _panel.currentPlaylistIndex(), sourceRef,
                                        [_commands dragIndicesNameActivePlaylist], _settings.debugRendering);
}

@end

@implementation SimPlaylistController (HeaderSortCommands)

- (PlaylistCommands *)headerSortCommands {
    return _commands;
}

@end

#if SIMPLAYLIST_PROBE
@implementation SimPlaylistController (OpenPathProbeCommands)

- (BOOL)probeShowsShowInBrowser {
    return [_commands mayShowInBrowser] && SimPlaylistVisibleBrowserPanelExists();
}

- (nullable NSMenu *)probeTrackMenu {
    return [self probeTrackMenuAt:0];
}

- (nullable NSMenu *)probeTrackMenuAt:(NSInteger)index {
    __block NSMenu *menu = nil;
    simplaylist::runGuarded("Context menu build", ^{
        const NSInteger playlist = self->_panel.currentPlaylistIndex();
        metadb_handle_ptr track;
        if (playlist < 0 || index < 0 ||
            !playlist_manager::get()->playlist_get_item_handle(track, (t_size)playlist, (t_size)index)) return;
        metadb_handle_list handles;
        handles.add_item(track);
        menu = [self->_contextMenu menuForHandles:handles clickedTrack:track];
    });
    return menu;
}

@end
#endif
