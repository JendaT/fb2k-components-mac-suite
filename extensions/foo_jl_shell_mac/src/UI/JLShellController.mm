//
//  JLShellController.mm
//  foo_jl_shell
//

#import "JLShellController.h"
#import "../Integration/ActivePlaylistWatch.h"
#import "JLShellColumn.h"
#import "JLShellFrameMeter.h"
#import "JLShellGapSplitView.h"
#import "JLShellHost.h"
#import "JLShellMenu.h"
#import "JLShellOutputButton.h"
#import "JLShellPages.h"
#import "JLShellPanel.h"
#import "JLShellSide.h"
#import "JLShellSlot.h"
#import "JLShellTheme.h"
#import "JLShellTransport.h"
#import "JLShellWindowChrome.h"

#include "shell/ShellGeometry.h"
#include "shell/ShellLayoutParams.h"
#include "shell/ShellLook.h"
#include "shell/ShellPages.h"
#include "shell/ShellPlan.h"
#include "shell/ShellSettings.h"
#include "../Integration/ComponentInfo.h"
#include "../Integration/ShellConfig.h"
#include "../Integration/ShellGuids.h"
#include "../../../../shared/jl_search_page.h"

// Sizes live in core/shell/ShellGeometry.h.
static const NSTimeInterval kSideAnimation = 0.2;
static const NSTimeInterval kWidthSaveDelay = 0.3;  // after the last divider drag step

// Observe track boundaries only. Read the actual player state once the
// callback has returned, so a track change never collapses the waveform.
static NSString* const JLShellPlaybackChanged = @"JLShellPlaybackChanged";

namespace {
class ShellPlaybackCallback : public play_callback_static {
    static void changed() {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (!JLShellIsQuitting()) {
                [NSNotificationCenter.defaultCenter postNotificationName:JLShellPlaybackChanged object:nil];
            }
        });
    }
public:
    unsigned get_flags() override { return flag_on_playback_new_track | flag_on_playback_stop; }
    void on_playback_new_track(metadb_handle_ptr) override { changed(); }
    void on_playback_stop(play_control::t_stop_reason reason) override {
        if (reason != play_control::stop_reason_starting_another && reason != play_control::stop_reason_shutting_down) changed();
    }
    void on_playback_starting(play_control::t_track_command, bool) override {}
    void on_playback_seek(double) override {}
    void on_playback_pause(bool) override {}
    void on_playback_edited(metadb_handle_ptr) override {}
    void on_playback_dynamic_info(const file_info&) override {}
    void on_playback_dynamic_info_track(const file_info&) override {}
    void on_playback_time(double) override {}
    void on_volume_change(float) override {}
};
FB2K_SERVICE_FACTORY(ShellPlaybackCallback);

bool playerStopped() {
    try {
        return !playback_control::get()->is_playing();
    } catch (...) {
        return false;  // leave the seekbar visible if playback is unavailable
    }
}
}  // namespace

#pragma mark - Helpers

static NSString* JLShellString(const std::string& text) {
    return [NSString stringWithUTF8String:text.c_str()] ?: @"";
}

/// The layout parameters as plain strings; anything that is not a string
/// key with a string value is skipped.
static std::map<std::string, std::string> JLShellParameterMap(NSDictionary* params) {
    std::map<std::string, std::string> map;
    if (![params isKindOfClass:[NSDictionary class]]) return map;
    for (id key in params) {
        id value = params[key];
        if (![key isKindOfClass:[NSString class]] || ![value isKindOfClass:[NSString class]]) continue;
        const char* k = [(NSString*)key UTF8String];
        const char* v = [(NSString*)value UTF8String];
        if (k && v) map[k] = v;
    }
    return map;
}

static std::function<bool(const std::string&)> JLShellResolver(void) {
    return [](const std::string& name) {
        NSString* text = [NSString stringWithUTF8String:name.c_str()];
        return text != nil && JLShellElementResolves(text);
    };
}

/// The element a name instantiates (its GUID), so the plan's one-of-each
/// rule sees a component's aliases as one element.
static jl::shell::ElementIdentity JLShellIdentity(void) {
    return [](const std::string& name) -> std::string {
        NSString* text = [NSString stringWithUTF8String:name.c_str()];
        NSString* identity = text ? JLShellElementIdentity(text) : nil;
        return identity.UTF8String ?: "";
    };
}

/// The element names of `names`, for Core.
static std::vector<std::string> JLShellStrings(NSArray<NSString*>* names) {
    std::vector<std::string> out;
    for (NSString* name in names) out.emplace_back(name.UTF8String ?: "");
    return out;
}

static NSArray<NSString*>* JLShellNames(const std::vector<std::string>& names) {
    NSMutableArray<NSString*>* out = [NSMutableArray array];
    for (const std::string& name : names) [out addObject:JLShellString(name)];
    return out;
}

/// The plan's left-out names, "none" for an empty list.
static void JLShellLogLeftOut(const std::vector<std::string>& names) {
    JLShellLog([NSString stringWithFormat:@"left out (not installed, or shown elsewhere): %@",
                names.empty() ? @"none" : [JLShellNames(names) componentsJoinedByString:@", "]]);
}

/// "a,b" or "none".
static NSString* JLShellListText(const std::vector<std::string>& names) {
    return names.empty() ? @"none" : [JLShellNames(names) componentsJoinedByString:@","];
}

static NSString* JLShellRegionText(const std::optional<jl::shell::Region>& region) {
    return region ? JLShellString(region->element) : @"none";
}

/// A side's elements in page order: the sidebar's one, or the inspector's
/// list (B2).
static NSArray<NSString*>* JLShellRegionNames(const std::vector<jl::shell::Region>& regions) {
    NSMutableArray<NSString*>* out = [NSMutableArray array];
    for (const jl::shell::Region& region : regions) [out addObject:JLShellString(region.element)];
    return out;
}

/// "biography,jl_fileinfo", or "none" for no inspector.
static NSString* JLShellRegionsText(const std::vector<jl::shell::Region>& regions) {
    return regions.empty() ? @"none" : [JLShellRegionNames(regions) componentsJoinedByString:@","];
}

/// The side's regions as a list: the sidebar's one region, or none.
static std::vector<jl::shell::Region> JLShellRegionList(const std::optional<jl::shell::Region>& region) {
    return region ? std::vector<jl::shell::Region>{*region} : std::vector<jl::shell::Region>();
}

static NSString* JLShellBandRegionText(const std::optional<jl::shell::Region>& region, jl::shell::Edge edge) {
    if (!region) return @"none";
    return edge == jl::shell::Edge::Top ? [JLShellString(region->element) stringByAppendingString:@" (top)"]
                                      : JLShellString(region->element);
}

/// Where the controls are, for log lines (P13b): "playback_controls (bar)",
/// "(sidebar footer)", "(middle footer)", "(inspector footer)", or under
/// Waveform on top with a side chosen that has no column, "(bar; sidebar
/// hidden)" or "(bar; no sidebar)"; "none" without controls.
static NSString* JLShellControlsText(const jl::shell::ShellPlan& plan, jl::shell::Preset preset, jl::shell::ControlsPlace place) {
    if (!plan.controls) return @"none";
    NSString* name = JLShellString(plan.controls->element);
    if (plan.controlsColumn != jl::shell::Column::None) {
        return [NSString stringWithFormat:@"%@ (%s footer)", name, jl::shell::columnName(plan.controlsColumn)];
    }
    if (plan.controlsEdge == jl::shell::Edge::Top) return [name stringByAppendingString:@" (top)"];
    const BOOL side = place == jl::shell::ControlsPlace::Sidebar || place == jl::shell::ControlsPlace::Inspector;
    if (!plan.tabs && preset == jl::shell::Preset::WaveTop && side) {
        const BOOL inspector = place == jl::shell::ControlsPlace::Inspector;
        const BOOL present = inspector ? !plan.inspector.empty() : plan.sidebar.has_value();
        NSString* sideName = inspector ? @"inspector" : @"sidebar";
        return [NSString stringWithFormat:present ? @"%@ (bar; %@ hidden)" : @"%@ (bar; no %@)", name, sideName];
    }
    return [name stringByAppendingString:@" (bar)"];
}

/// The layout names `plan` puts in the band on `edge`; nil for none.
static NSString* JLShellControlsOnEdge(const jl::shell::ShellPlan& plan, jl::shell::Edge edge) {
    return (plan.controls && plan.controlsEdge == edge) ? JLShellString(plan.controls->element) : nil;
}

static NSString* JLShellSeekbarOnEdge(const jl::shell::ShellPlan& plan, jl::shell::Edge edge) {
    return (plan.seekbar && plan.seekbarEdge == edge) ? JLShellString(plan.seekbar->element) : nil;
}

/// `plan` puts a region in the top band.
static BOOL JLShellHasTopBand(const jl::shell::ShellPlan& plan) {
    return (plan.seekbar && plan.seekbarEdge == jl::shell::Edge::Top) ||
           (plan.controls && plan.controlsEdge == jl::shell::Edge::Top);
}

/// "glass", "glass (no Liquid Glass)", "solid", "solid (reduce transparency)";
/// then the variants when set: ", clear", ", frosted (increase contrast)",
/// ", large corners".
static NSString* JLShellLookText(const jl::shell::ShellPlan& plan, const jl::shell::EffectiveLook& look) {
    NSMutableString* text = [NSMutableString string];
    if (look.look == jl::shell::Look::Solid) {
        [text appendString:plan.look == jl::shell::Look::Glass ? @"solid (reduce transparency)" : @"solid"];
    } else {
        [text appendString:look.liquidGlass ? @"glass" : @"glass (no Liquid Glass)"];
        if (look.clear) {
            [text appendString:@", clear"];
        } else if (plan.glass == jl::shell::GlassStyle::Clear) {
            [text appendString:@", frosted (increase contrast)"];
        }
    }
    if (plan.corners == jl::shell::Corners::Large) [text appendString:@", large corners"];
    return text;
}

static void JLShellShowPreferences(void) {
    try {
        auto ui = ui_control::get();
        if (ui.is_valid()) ui->show_preferences(g_guid_jl_shell_prefs_page);
    } catch (...) {
        JLShellLog(@"could not open Preferences");
        return;
    }
    // Already open behind other windows: show_preferences switches the page
    // but leaves the window there (found in Waveform Seekbar), so bring it forward.
    dispatch_async(dispatch_get_main_queue(), ^{
        for (NSWindow* window in NSApp.windows) {
            if (window.isVisible &&
                [window.title rangeOfString:@"Preferences" options:NSCaseInsensitiveSearch].location != NSNotFound) {
                [window makeKeyAndOrderFront:nil];
                break;
            }
        }
    });
}

#pragma mark - Root view

@protocol JLShellRootViewDelegate <NSObject>
- (void)shellRootViewDidMoveToWindow:(NSWindow*)window;
/// Into a window, out of one, or to another.
- (void)shellRootViewDidChangeWindow;
@end

/// Root view: reports window resizes to the frame meter, offers the shell
/// menu on a right-click nothing else handles and asks the host window for
/// the shell's titlebar (UI/JLShellWindowChrome.h): a request while in a
/// window with Full-bleed or Compact, released when the shell leaves the
/// window, is deallocated or asks for Standard.
@interface JLShellRootView : NSView
@property (nonatomic, weak, nullable) id<JLShellRootViewDelegate> delegate;
@property (nonatomic, strong, nullable) JLShellFrameMeter* meter;
/// What this shell asks its window for (window mode); Standard asks nothing.
@property (nonatomic) jl::shell::Titlebar titlebar;
/// The Compact top row (P13c): the top-row guide's "below the safe area"
/// rule is off, so the top row starts at kGap (JLShellTopRowGuide).
@property (nonatomic) BOOL compactRows;
/// Requests `titlebar` (Standard: releases the request).
- (void)applyChrome;
- (void)restoreChrome;
@end

@implementation JLShellRootView {
    __weak NSWindow* _chromeWindow;  // the window holding this shell's request
    uint64_t _chromeOwner;
    NSLayoutConstraint* _belowSafeArea;  // the top-row guide's safe-area rule
}

- (instancetype)initWithFrame:(NSRect)frameRect {
    if ((self = [super initWithFrame:frameRect])) {
        JLShellMakeFlexible(self);
        _titlebar = jl::shell::Titlebar::Standard;
        _chromeOwner = JLShellNextChromeOwner();
        [self addTopRowGuide];
    }
    return self;
}

/// The top-row guide (UI/JLShellTransport.h): every split row and top band
/// is placed on it, so they follow the titlebar without knowing about it.
- (void)addTopRowGuide {
    NSLayoutGuide* guide = [[NSLayoutGuide alloc] init];
    guide.identifier = JLShellTopRowGuideIdentifier;
    [self addLayoutGuide:guide];
    NSLayoutConstraint* belowTop = [guide.topAnchor constraintGreaterThanOrEqualToAnchor:self.topAnchor constant:jl::shell::kGap];
    _belowSafeArea = [guide.topAnchor constraintGreaterThanOrEqualToAnchor:self.safeAreaLayoutGuide.topAnchor];
    NSLayoutConstraint* atGap = [guide.topAnchor constraintEqualToAnchor:self.topAnchor constant:jl::shell::kGap];
    belowTop.priority = 999;
    _belowSafeArea.priority = 999;
    atGap.priority = 500;
    [NSLayoutConstraint activateConstraints:@[
        belowTop, _belowSafeArea, atGap,
        [guide.leadingAnchor constraintEqualToAnchor:self.leadingAnchor],
        [guide.trailingAnchor constraintEqualToAnchor:self.trailingAnchor],
        [guide.heightAnchor constraintEqualToConstant:0],
    ]];
}

- (void)setCompactRows:(BOOL)compactRows {
    _compactRows = compactRows;
    _belowSafeArea.active = !compactRows;
}

- (void)dealloc {
    [_meter stop];
    [self restoreChrome];
}

- (NSSize)intrinsicContentSize {
    return NSMakeSize(NSViewNoIntrinsicMetric, NSViewNoIntrinsicMetric);
}

- (void)setFrameSize:(NSSize)newSize {
    const BOOL changed = !NSEqualSizes(newSize, self.frame.size);
    [super setFrameSize:newSize];
    if (changed && self.inLiveResize) [self.meter noteActivity:@"window resize"];
}

- (void)viewWillMoveToWindow:(NSWindow*)newWindow {
    if (newWindow != self.window) {
        [self.meter stop];
        [self restoreChrome];
    }
    [super viewWillMoveToWindow:newWindow];
}

- (void)viewDidMoveToWindow {
    [super viewDidMoveToWindow];
    [self.delegate shellRootViewDidChangeWindow];
    NSWindow* window = self.window;
    if (!window) return;
    if (self.titlebar != jl::shell::Titlebar::Standard) [self applyChrome];
    [self.delegate shellRootViewDidMoveToWindow:window];
}

- (void)applyChrome {
    NSWindow* window = self.window;
    if (!window) return;
    if (_titlebar == jl::shell::Titlebar::Standard) {
        [self restoreChrome];
        return;
    }
    if (_chromeWindow && _chromeWindow != window) [self restoreChrome];
    _chromeWindow = window;
    [JLShellWindowChrome requestOnWindow:window owner:_chromeOwner titlebar:_titlebar];
}

- (void)restoreChrome {
    NSWindow* window = _chromeWindow;
    _chromeWindow = nil;
    if (!window) return;
    [[JLShellWindowChrome chromeOfWindow:window] releaseOwner:_chromeOwner];
}

- (NSMenu*)menuForEvent:(NSEvent*)event {
    // The controller is next up the responder chain; nil in tabs mode.
    return JLShellMenuFor(self) ?: [super menuForEvent:event];
}

@end

#pragma mark - Content

/// Tabs mode's content: the pages with no panel around them, as in 0.2.0.
/// (A split item's controller can't be replaced while the item is in the
/// split, NSSplitViewItem.h, so the pages live one level down in either mode.)
@interface JLShellBareContentViewController : JLShellPanelViewController
@end

@implementation JLShellBareContentViewController

- (void)loadView {
    self.view = [[JLShellSlotView alloc] initWithFrame:NSMakeRect(0, 0, 480, 400)];
}

- (void)setLook:(jl::shell::EffectiveLook)look {
    // No panel, no look.
}

@end

#pragma mark - Controller

@interface JLShellController () <JLShellRootViewDelegate, JLShellMenuProvider, JLShellActivePlaylistFollower>
@end

@implementation JLShellController {
    NSDictionary<NSString*, NSString*>* _params;
    jl::shell::LayoutParams _layout;
    jl::shell::ShellPlan _plan;     // what is built
    jl::shell::Preset _preset;      // for log lines; the plan holds the result
    jl::shell::PaneMode _paneMode;  // the stored pane mode, for log lines; the plan holds the effective one
    jl::shell::EffectiveLook _look; // what is drawn for _plan's look and variants (window mode)
    JLShellCanvasView* _canvas;   // window mode: the root's first subview
    NSSplitViewController* _split;
    NSSplitViewItem* _sidebarItem;
    NSSplitViewItem* _inspectorItem;
    JLShellColumnViewController* _column;  // window mode: the pages panel over the visualisation pane
    JLShellPanelViewController* _content;  // tabs mode: the bare pages
    JLShellPagesViewController* _tabsPages; // tabs mode: the pages _content shows
    NSMutableArray<JLShellBandViewController*>* _bands;
    NSArray<NSLayoutConstraint*>* _rowConstraints;  // the split's top and bottom, rebuilt with the bands
    // Playback Controls in a column footer (P13b, Waveform on top).
    JLShellBandViewController* _footerBand;       // nil while the controls are in the bar
    __weak JLShellFoldViewController* _footerFold; // the column holding it
    jl::shell::ControlsPlace _controlsPlace;  // the stored place, for log lines; the plan holds the result
    // The column holding the controls: the built plan's, and during an apply
    // the target's from before the side steps, so a side shown or rebuilt
    // for them gets their width.
    jl::shell::Column _holdingColumn;
    CGFloat _controlsWidthBefore[2];  // sidebar, inspector: its width before it held the controls; 0 for none
    JLShellFrameMeter* _meter;
    BOOL _windowTurnPassed;   // one turn after the shell reached a window
    BOOL _widthsSettled;      // initial widths applied, or the user dragged a divider first
    BOOL _widthRetryPending;
    BOOL _applyPending;
    BOOL _controlsSideRefreshPending;  // a resize: the side holding the controls follows next turn
    BOOL _openPaneAfterApply; // a pane mode chosen from a menu opens the pane once applied
    BOOL _chromeLogPending;   // meter=1: a measurement line is scheduled
    // The Compact titlebar's top row (P13c), as updateTopRowChromeFor: last set it.
    JLShellOutputButton* _outputButton;  // the corner button, Compact only
    BOOL _playerStopped;
    BOOL _compactRows;
    CGFloat _compactStrip;       // the top band's strip, 0 without one
    CGFloat _lightsRoom;         // the first column's room for the window buttons
    CGFloat _windowedSafeTop;    // the titlebar's height outside full screen, last measured; 0 for none yet
    CGFloat _windowedLightsMid;  // the window buttons' mid line from the root's top, outside full screen
    NSString* _topRowText;       // the last logged state
}

- (instancetype)initWithParameters:(NSDictionary<NSString*, NSString*>*)parameters {
    if ((self = [super initWithNibName:nil bundle:nil])) {
        _params = [parameters isKindOfClass:[NSDictionary class]] ? [parameters copy] : @{};
        _layout = jl::shell::parseLayoutParams(JLShellParameterMap(_params));
        _bands = [NSMutableArray array];
    }
    return self;
}

- (void)dealloc {
    JLShellFollowActivePlaylist(self, NO);
    [NSNotificationCenter.defaultCenter removeObserver:self];
    [NSWorkspace.sharedWorkspace.notificationCenter removeObserver:self];
    [_outputButton tearDown];
}

- (void)willQuit:(NSNotification*)notification {
    [_outputButton tearDown];
}

- (void)loadView {
    JLShellRootView* root = [[JLShellRootView alloc] initWithFrame:NSMakeRect(0, 0, 1100, 720)];
    root.delegate = self;
    self.view = root;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    JLShellRootView* root = (JLShellRootView*)self.view;

    const jl::shell::ShellSettings settings = [self settingsForPlan];
    _preset = settings.preset;
    _paneMode = settings.paneMode;
    _controlsPlace = settings.controlsPlace;
    _plan = jl::shell::makePlan(settings, _layout, JLShellResolver(), JLShellIdentity());
    _holdingColumn = _plan.controlsColumn;
    _look = [self currentLookFor:_plan];
    root.titlebar = _plan.titlebar;

    if (_plan.meter) {
        JLShellEnableFileLog();
        static dispatch_once_t censusOnce;
        dispatch_once(&censusOnce, ^{
            JLShellLogElementCensus();
        });
    }
    [self logStart];

    // Window mode: the canvas behind everything (tabs mode has none).
    if (!_plan.tabs) {
        _canvas = [[JLShellCanvasView alloc] initWithFrame:root.bounds look:_look.look];
        _canvas.dragsWindow = _compactRows;
        [root addSubview:_canvas positioned:NSWindowBelow relativeTo:nil];
    }
    if (!_plan.tabs) {
        _playerStopped = playerStopped();
        [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(playbackChanged:)
                                                  name:JLShellPlaybackChanged object:nil];
    }
    [self buildSplit];
    [self buildBandsForPlan:_plan];
    [self attachControlsFooterForPlan:_plan];
    // A side holding the controls from launch gives back its remembered width when they leave.
    if (_holdingColumn == jl::shell::Column::Sidebar) _controlsWidthBefore[0] = [self rememberedWidthForInspector:NO holding:NO];
    if (_holdingColumn == jl::shell::Column::Inspector) _controlsWidthBefore[1] = [self rememberedWidthForInspector:YES holding:NO];

    // --- Frame meter (meter=1) ----------------------------------------------
    if (_plan.meter) {
        _meter = [[JLShellFrameMeter alloc] initWithView:root];
        root.meter = _meter;
    }
    // Divider drags (remembered widths, the meter) and the initial-width retry.
    [NSNotificationCenter.defaultCenter addObserver:self
                                           selector:@selector(splitDidResize:)
                                               name:NSSplitViewDidResizeSubviewsNotification
                                             object:_split.splitView];

    // Tabs mode too: its Playlist page's element is a setting (P12-9).
    [NSNotificationCenter.defaultCenter addObserver:self
                                           selector:@selector(settingsChanged:)
                                               name:JLShellSettingsChangedNotification
                                             object:nil];
    // Tabs mode too: SimPlaylist's Cmd+Shift+F asks for the Browser page (S4).
    [NSNotificationCenter.defaultCenter addObserver:self
                                           selector:@selector(browserPageRequested:)
                                               name:@(kJLSearchPageRequest)
                                             object:nil];
    if (!_plan.tabs) {
        // The window's titlebar (Compact's toolbar, a yield) and its buttons.
        [NSNotificationCenter.defaultCenter addObserver:self
                                               selector:@selector(windowChromeChanged:)
                                                   name:JLShellWindowChromeDidChangeNotification
                                                 object:nil];
        // Compact chosen again in Preferences: a yielded Compact comes back.
        [NSNotificationCenter.defaultCenter addObserver:self
                                               selector:@selector(compactChosenAgain:)
                                                   name:JLShellCompactChosenAgainNotification
                                                 object:nil];
        // Quitting: the corner button drops its SDK callback (it also listens itself).
        [NSNotificationCenter.defaultCenter addObserver:self
                                               selector:@selector(willQuit:)
                                                   name:JLShellWillQuitNotification
                                                 object:nil];
        // Reduce Transparency switches the look; Increase Contrast the hairline.
        [NSWorkspace.sharedWorkspace.notificationCenter addObserver:self
                                                           selector:@selector(accessibilityDisplayOptionsChanged:)
                                                               name:NSWorkspaceAccessibilityDisplayOptionsDidChangeNotification
                                                             object:nil];
    }
}

/// The settings the plan is made from. Tabs mode reads no Preferences (D347)
/// but the Playlist page's element (P12-9, D388): the rest stay at their
/// defaults, so the log lines show no stored pane mode there.
- (jl::shell::ShellSettings)settingsForPlan {
    const jl::shell::ShellSettings stored = jlshell_config::loadSettings();
    if (!_layout.tabs) return stored;
    jl::shell::ShellSettings settings;
    settings.playlistElement = stored.playlistElement;
    return settings;
}

- (void)logStart {
    NSMutableArray<NSString*>* pages = [NSMutableArray array];
    for (const jl::shell::Region& page : _plan.pages) [pages addObject:JLShellString(page.element)];
    NSString* mode = _plan.tabs ? @"tabs mode"
                                : [NSString stringWithFormat:@"window mode, preset=%s, look=%@",
                                   jl::shell::presetToStored(_preset), JLShellLookText(_plan, _look)];
    JLShellLog([NSString stringWithFormat:@"%s starting (%@): sidebar=%@%@ pages=%@ inspector=%@%@ controls=%@ seekbar=%@ pane=%@ pane mode=%@ drawers sidebar=%@ inspector=%@ titlebar=%s meter=%@",
                SHELL_VERSION, mode,
                JLShellRegionText(_plan.sidebar), (_plan.sidebar && !_plan.sidebarShown) ? @" (hidden)" : @"",
                pages.count ? [pages componentsJoinedByString:@","] : @"none",
                JLShellRegionsText(_plan.inspector), (!_plan.inspector.empty() && !_plan.inspectorShown) ? @" (hidden)" : @"",
                JLShellControlsText(_plan, _preset, _controlsPlace),
                JLShellBandRegionText(_plan.seekbar, _plan.seekbarEdge), JLShellListText(_plan.pane),
                [self paneModeText],
                JLShellListText(_plan.sidebarDrawer), JLShellListText(_plan.inspectorDrawer),
                jl::shell::titlebarToStored(_plan.titlebar), _plan.meter ? @"on" : @"off"]);

    if (_plan.meter) {
        // What the core actually passes (user keys only, or more?).
        NSMutableArray<NSString*>* keys = [NSMutableArray array];
        for (id key in _params) {
            if ([key isKindOfClass:[NSString class]]) [keys addObject:key];
        }
        NSMutableArray<NSString*>* pairs = [NSMutableArray array];
        for (NSString* key in [keys sortedArrayUsingSelector:@selector(compare:)]) {
            [pairs addObject:[NSString stringWithFormat:@"%@=%@", key, _params[key]]];
        }
        JLShellLog([NSString stringWithFormat:@"layout parameters received: %@",
                    pairs.count ? [pairs componentsJoinedByString:@" "] : @"none"]);
    }

    if (!_plan.tabs) {
        if (_layout.chromeGiven) JLShellLog(@"chrome= is ignored; the titlebar is in Preferences");
        if (_preset != jl::shell::Preset::LayoutLine && jl::shell::hasRegionKeys(_layout)) {
            JLShellLog(@"layout line region settings ignored: preset is not From the layout line");
        }
    }

    if (!_plan.leftOut.empty()) JLShellLogLeftOut(_plan.leftOut);
}

#pragma mark - Building

- (void)buildSplit {
    NSView* root = self.view;

    // Window mode: panels with kGap gaps for dividers. Tabs mode keeps 0.2.0's
    // thin divider: the shell is one element among others there.
    if (_plan.tabs) {
        _split = [[NSSplitViewController alloc] init];
        _split.splitView.vertical = YES;  // side by side
    } else {
        _split = [[JLShellGapSplitViewController alloc] initWithVertical:YES];
    }
    (void)_split.view;

    if (_plan.sidebar) {
        _sidebarItem = [self sideItemFor:JLShellRegionList(_plan.sidebar)
                               inspector:NO
                                   shown:_plan.sidebarShown
                                  drawer:_plan.sidebarDrawer];
        [_split addSplitViewItem:_sidebarItem];
    }

    // Window mode: the pages in a panel, the visualisation pane below them.
    // Tabs mode: the pages bare, as in 0.2.0.
    NSViewController* content = nil;
    if (_plan.tabs) {
        _content = [[JLShellBareContentViewController alloc] initWithLook:jl::shell::EffectiveLook()];
        _tabsPages = [self pagesForPlan:_plan];
        [_content showChild:_tabsPages];
        content = _content;
    } else {
        _column = [[JLShellColumnViewController alloc] initWithLook:_look
                                                       paneElements:JLShellNames(_plan.pane)
                                                               keep:JLShellNames(_plan.paneKeep)
                                                            overlay:JLShellString(_plan.overlay)];
        [_column showPages:[self pagesForPlan:_plan]];
        content = _column;
    }
    NSSplitViewItem* contentItem = [NSSplitViewItem splitViewItemWithViewController:content];
    contentItem.minimumThickness = jl::shell::kContentMin;
    contentItem.holdingPriority = jl::shell::kContentHolding;
#if __MAC_OS_X_VERSION_MAX_ALLOWED >= 260000
    if (@available(macOS 26.0, *)) {
        // Tabs mode, as in 0.2.0: the content extends beneath the floating
        // glass sidebar (KB 13). The pages stay inside the safe area, so
        // nothing hides under the glass.
        if (_plan.tabs) contentItem.automaticallyAdjustsSafeAreaInsets = YES;
    }
#endif
    [_split addSplitViewItem:contentItem];

    if (!_plan.inspector.empty()) {
        _inspectorItem = [self sideItemFor:_plan.inspector
                                 inspector:YES
                                     shown:_plan.inspectorShown
                                    drawer:_plan.inspectorDrawer];
        [_split addSplitViewItem:_inspectorItem];
    }

    [self addChildViewController:_split];
    NSView* splitView = _split.view;
    splitView.translatesAutoresizingMaskIntoConstraints = NO;
    [root addSubview:splitView];
    // Top and bottom follow the bands (buildBandsForPlan:).
    const CGFloat inset = _plan.tabs ? 0 : jl::shell::kGap;
    NSArray<NSLayoutConstraint*>* edges = @[
        [splitView.leadingAnchor constraintEqualToAnchor:root.leadingAnchor constant:inset],
        [splitView.trailingAnchor constraintEqualToAnchor:root.trailingAnchor constant:-inset],
    ];
    for (NSLayoutConstraint* constraint in edges) constraint.priority = 999;
    [NSLayoutConstraint activateConstraints:edges];
}

/// `regions`: the side's elements, one or more (the inspector's list, B2).
/// `tabs`: the drawer list of the plan the item is built for (window mode).
- (NSSplitViewItem*)sideItemFor:(const std::vector<jl::shell::Region>&)regions
                      inspector:(BOOL)inspector
                          shown:(BOOL)shown
                         drawer:(const std::vector<std::string>&)tabs {
    NSArray<NSString*>* elements = JLShellRegionNames(regions);
    NSString* slotName = inspector ? @"inspector" : @"sidebar";
    // Window mode: the elements in a panel over its drawer. Tabs mode: the
    // slot alone, as in 0.2.0; an inspector= list of two or more is pages
    // with a switcher there, kept in the safe area as tabs mode's pages are.
    NSViewController* controller = nil;
    if (_plan.tabs) {
        if (elements.count == 1) {
            controller = [[JLShellSlotViewController alloc] initWithElementName:elements.firstObject slot:slotName];
        } else {
            controller = [[JLShellPagesViewController alloc] initWithPageElements:elements
                                                                           titles:@[]
                                                                             slot:slotName
                                                                             lazy:NO
                                                                      diagnostics:NO];
        }
    } else {
        JLShellSideViewController* side = [[JLShellSideViewController alloc] initWithElementNames:elements
                                                                                             slot:slotName
                                                                                   drawerElements:JLShellNames(tabs)
                                                                                        inspector:inspector
                                                                                             look:_look];
        side.sideShown = shown;  // its drawer creates a tab only while shown
        controller = side;
    }
    NSSplitViewItem* item = nil;
    if (_plan.tabs) {
        // 0.2.0's items (D347): the system sidebar and inspector, which a
        // divider drag can collapse. Setting canCollapse on a sidebar also
        // sets canCollapseFromWindowResize (NSSplitViewItem.h), as in 0.2.0.
        item = inspector ? [NSSplitViewItem inspectorWithViewController:controller]
                         : [NSSplitViewItem sidebarWithViewController:controller];
        item.canCollapse = YES;
    } else {
        // A plain item: the sidebar and inspector behaviours add a material
        // of their own, which would sit under the shell's panel.
        item = [NSSplitViewItem splitViewItemWithViewController:controller];
        // Only Preferences hide a side; a divider drag never collapses one.
        // (A plain item isn't spring-loaded; +sidebarWithViewController:
        // would turn that on, and it has no use without canCollapse.)
        item.canCollapse = NO;
        // The window keeps its size while the side fits within its
        // siblings' minimums; otherwise AppKit breaks the preference
        // (NSSplitViewItem.h).
        item.collapseBehavior = NSSplitViewItemCollapseBehaviorPreferResizingSiblingsWithFixedSplitView;
    }
    const jl::shell::SideMetrics& metrics = inspector ? jl::shell::kInspectorMetrics : jl::shell::kSidebarMetrics;
    item.minimumThickness = metrics.minimum;
    item.maximumThickness = metrics.maximum;
    item.holdingPriority = metrics.holding;  // sides keep their width; window resizing goes to the content
    // Collapsed before it is added: its view, and so the element, loads only
    // when the side is first shown (NSSplitViewItem.h). Tabs mode shows
    // every side it has.
    item.collapsed = !shown;
    return item;
}

- (JLShellPagesViewController*)pagesForPlan:(const jl::shell::ShellPlan&)plan {
    NSMutableArray<NSString*>* elements = [NSMutableArray array];
    for (const jl::shell::Region& page : plan.pages) [elements addObject:JLShellString(page.element)];
    NSMutableArray<NSString*>* titles = [NSMutableArray array];
    for (const std::string& title : plan.titles) [titles addObject:JLShellString(title)];
    JLShellPagesViewController* pages = [[JLShellPagesViewController alloc] initWithPageElements:elements
                                                                                          titles:titles
                                                                                     diagnostics:plan.meter];
    pages.pinsToBounds = !plan.tabs;  // window mode: the top-row guide keeps it clear of the titlebar (P13c)
    return pages;
}

/// Builds one band per edge in use for `plan`, in the same turn: the bottom
/// bar, and the top band when a region is on Top. A band already holding
/// what `plan` puts on its edge stays (the top band survives a controls
/// move, P13b); every other band is torn down before any new one is
/// created, so Playback Controls never has two instances at once. The split
/// sits between them, kGap from each; without a top band its top is on the
/// root's top-row guide (below a Full-bleed titlebar, at kGap under
/// Compact), without a bar its bottom sits kGap above the root's. Tabs mode: the split at the root's
/// edges, as in 0.2.0.
- (void)buildBandsForPlan:(const jl::shell::ShellPlan&)plan {
    NSView* root = self.view;
    NSView* splitView = _split.view;

    if (_rowConstraints) [NSLayoutConstraint deactivateConstraints:_rowConstraints];
    _rowConstraints = nil;
    JLShellBandViewController* top = nil;
    JLShellBandViewController* bottom = nil;
    for (JLShellBandViewController* band in [_bands copy]) {
        if ([band holdsControls:JLShellControlsOnEdge(plan, band.edge) seekbar:JLShellSeekbarOnEdge(plan, band.edge)]) {
            if (band.edge == jl::shell::Edge::Top) {
                top = band;
            } else {
                bottom = band;
            }
            continue;
        }
        [band removeFromView];  // disappear callbacks while still a child
        [band removeFromParentViewController];
        [_bands removeObject:band];
    }

    if (!top) top = [self addBandOnEdge:jl::shell::Edge::Top plan:plan];
    if (!bottom) bottom = [self addBandOnEdge:jl::shell::Edge::Bottom plan:plan];

    NSMutableArray<NSLayoutConstraint*>* rows = [NSMutableArray array];
    if (top) {
        [rows addObject:[splitView.topAnchor constraintEqualToAnchor:top.view.bottomAnchor constant:jl::shell::kGap]];
    } else if (plan.tabs) {
        [rows addObject:[splitView.topAnchor constraintEqualToAnchor:root.topAnchor]];
    }
    if (bottom) {
        [rows addObject:[splitView.bottomAnchor constraintEqualToAnchor:bottom.view.topAnchor constant:-jl::shell::kGap]];
    } else {
        [rows addObject:[splitView.bottomAnchor constraintEqualToAnchor:root.bottomAnchor
                                                               constant:plan.tabs ? 0 : -jl::shell::kGap]];
    }
    for (NSLayoutConstraint* constraint in rows) constraint.priority = 999;
    if (!top && !plan.tabs) [rows addObjectsFromArray:JLShellTopOffsetConstraints(splitView, root)];
    [NSLayoutConstraint activateConstraints:rows];
    _rowConstraints = rows;
    // A rebuilt top band, or none any more: the Compact top row follows.
    [self updateTopRowChromeFor:plan];
}

/// The band for the regions `plan` puts on `edge`, placed in the root; nil
/// when none is there.
- (nullable JLShellBandViewController*)addBandOnEdge:(jl::shell::Edge)edge plan:(const jl::shell::ShellPlan&)plan {
    NSString* controls = JLShellControlsOnEdge(plan, edge);
    NSString* seekbar = JLShellSeekbarOnEdge(plan, edge);
    if (!controls && !seekbar) return nil;
    JLShellBandViewController* band = [[JLShellBandViewController alloc] initWithControls:controls
                                                                                  seekbar:seekbar
                                                                                     edge:edge
                                                                                    style:[self bandStyleFor:plan]];
    // Created with Compact's current strip and dragging (P13c).
    band.idleWaveform = _playerStopped && edge == jl::shell::Edge::Top;
    band.compactStrip = edge == jl::shell::Edge::Top ? _compactStrip : 0;
    band.dragsWindow = _compactRows && edge == jl::shell::Edge::Top;
    [self addChildViewController:band];
    [band placeInView:self.view];
    [_bands addObject:band];
    return band;
}

#pragma mark - Controls footer (P13b)

/// The fold for `column`: the sidebar's or inspector's container, or the
/// content column; nil for None or a column that isn't there.
- (nullable JLShellFoldViewController*)foldForColumn:(jl::shell::Column)column {
    switch (column) {
        case jl::shell::Column::Sidebar: return [self sideOfItem:_sidebarItem];
        case jl::shell::Column::Middle: return _column;
        case jl::shell::Column::Inspector: return [self sideOfItem:_inspectorItem];
        case jl::shell::Column::None: break;
    }
    return nil;
}

/// Puts Playback Controls' footer on the column `plan` holds them in; does
/// nothing when it is already there or `plan` keeps them in the bar. A side
/// narrower than its new minimum is widened one turn later, once the split
/// has laid out.
- (void)attachControlsFooterForPlan:(const jl::shell::ShellPlan&)plan {
    JLShellFoldViewController* fold = (plan.tabs || !plan.controls) ? nil : [self foldForColumn:plan.controlsColumn];
    if (!fold || (_footerBand && _footerFold == fold)) return;
    if (_footerBand) [self detachControlsFooter];
    JLShellBandViewController* band =
        [[JLShellBandViewController alloc] initFooterWithControls:JLShellString(plan.controls->element)
                                                           column:plan.controlsColumn
                                                            style:[self bandStyleFor:plan]];
    // Hosts the controls now; an open bottom is fitted to the column this
    // plan gives first (before the window point nothing is prepared to fit).
    [fold setFooterBand:band column:[self columnHeightFor:plan]];
    _footerBand = band;
    _footerFold = fold;
    if (plan.controlsColumn != jl::shell::Column::Middle && _windowTurnPassed) {
        const BOOL inspector = plan.controlsColumn == jl::shell::Column::Inspector;
        __weak JLShellController* weakSelf = self;
        dispatch_async(dispatch_get_main_queue(), ^{
            [weakSelf widenControlsSide:inspector];
        });
    }
}

/// Takes the footer out of its column, its view leaving the window first.
- (void)detachControlsFooter {
    [_footerFold setFooterBand:nil column:0];
    _footerBand = nil;
    _footerFold = nil;
}

/// The side holding the controls, widened to its minimum if it is narrower
/// (a safety net: raising the minimum normally widens it).
- (void)widenControlsSide:(BOOL)inspector {
    NSSplitViewItem* item = inspector ? _inspectorItem : _sidebarItem;
    if (_holdingColumn != (inspector ? jl::shell::Column::Inspector : jl::shell::Column::Sidebar) || !item || item.collapsed) return;
    NSView* arranged = [self arrangedViewOfItem:item];
    if (!arranged || NSWidth(arranged.frame) >= item.minimumThickness - 0.5) return;
    JLShellLog([NSString stringWithFormat:@"controls: %@ widened %.0f -> %.0f", inspector ? @"inspector" : @"sidebar",
                NSWidth(arranged.frame), item.minimumThickness]);
    [self setWidth:item.minimumThickness ofSideItem:item];
}

/// The minimum of a side holding the controls in the split now:
/// controlsSideMinimum (320 where the window has room, never growing it)
/// beside the other side if `plan` shows it. Before the split has a width
/// (launch) its usual minimum; the window point applies the raised one.
- (CGFloat)controlsMinimumForInspector:(BOOL)inspector plan:(const jl::shell::ShellPlan&)plan {
    const jl::shell::SideMetrics& metrics = inspector ? jl::shell::kInspectorMetrics : jl::shell::kSidebarMetrics;
    const CGFloat splitWidth = NSWidth(_split.splitView.bounds);
    if (splitWidth <= 0) return metrics.minimum;
    NSSplitViewItem* other = inspector ? _sidebarItem : _inspectorItem;
    const bool otherShown = other && (inspector ? plan.sidebarShown : plan.inspectorShown);
    CGFloat otherWidth = 0;
    if (otherShown) {
        // The wider of what it has and what it gets, while it may be animating.
        otherWidth = [self wantedWidthForInspector:!inspector];
        NSView* arranged = other.collapsed ? nil : [self arrangedViewOfItem:other];
        if (arranged) otherWidth = MAX(otherWidth, NSWidth(arranged.frame));
    }
    return jl::shell::controlsSideMinimum(splitWidth, otherWidth, otherShown, metrics);
}

/// Each side's minimum for `plan`: a side holding the controls gets
/// controlsMinimumForInspector:plan:, the other its usual one.
- (void)applyControlsSideMetrics:(const jl::shell::ShellPlan&)plan {
    if (plan.tabs) return;
    for (int i = 0; i < 2; ++i) {
        const BOOL inspector = i == 1;
        NSSplitViewItem* item = inspector ? _inspectorItem : _sidebarItem;
        if (!item) continue;
        const jl::shell::SideMetrics& metrics = inspector ? jl::shell::kInspectorMetrics : jl::shell::kSidebarMetrics;
        const BOOL holds = plan.controlsColumn == (inspector ? jl::shell::Column::Inspector : jl::shell::Column::Sidebar);
        const CGFloat minimum = holds ? [self controlsMinimumForInspector:inspector plan:plan] : metrics.minimum;
        if (item.minimumThickness != minimum) item.minimumThickness = minimum;
    }
}

/// The window or the split resized: the side holding the controls gets the
/// minimum the split has room for now. A window grown since the minimum was
/// last set widens the side up to 320, the room still leaving the content
/// its minimum, so the window keeps its size; a narrower one lowers it.
/// One turn after the resize, never during a divider drag.
- (void)scheduleControlsSideRefresh {
    if (_controlsSideRefreshPending) return;
    if (_plan.controlsColumn != jl::shell::Column::Sidebar && _plan.controlsColumn != jl::shell::Column::Inspector) return;
    _controlsSideRefreshPending = YES;
    __weak JLShellController* weakSelf = self;
    dispatch_async(dispatch_get_main_queue(), ^{
        JLShellController* strongSelf = weakSelf;
        if (!strongSelf) return;
        strongSelf->_controlsSideRefreshPending = NO;
        [strongSelf refreshControlsSide];
    });
}

- (void)refreshControlsSide {
    if (_plan.tabs || !_windowTurnPassed || !_split) return;
    const BOOL inspector = _plan.controlsColumn == jl::shell::Column::Inspector;
    if (!inspector && _plan.controlsColumn != jl::shell::Column::Sidebar) return;
    NSSplitViewItem* item = inspector ? _inspectorItem : _sidebarItem;
    if (!item || item.collapsed) return;
    const CGFloat before = item.minimumThickness;
    [self applyControlsSideMetrics:_plan];
    const CGFloat minimum = item.minimumThickness;
    if (minimum == before) return;
    // Outside a live resize, one line per change (a live resize would log each step).
    if (!self.view.window.inLiveResize) {
        JLShellLog([NSString stringWithFormat:@"controls: %@ minimum %.0f -> %.0f (split width %.0f)",
                    inspector ? @"inspector" : @"sidebar", before, minimum, NSWidth(_split.splitView.bounds)]);
    }
    if (minimum > before) {
        [_split.view layoutSubtreeIfNeeded];  // a raised minimum normally widens the side here
        [self widenControlsSide:inspector];
    }
}

/// A side that stops holding the controls: its usual minimum, and the width
/// it had before they came, unless the user dragged it wider meanwhile.
/// Synchronous, before any side step: a side about to fold away or be
/// rebuilt then comes back at that width.
- (void)releaseControlsSide:(BOOL)inspector {
    NSSplitViewItem* item = inspector ? _inspectorItem : _sidebarItem;
    const CGFloat before = _controlsWidthBefore[inspector ? 1 : 0];
    _controlsWidthBefore[inspector ? 1 : 0] = 0;
    if (!item) return;
    const jl::shell::SideMetrics& metrics = inspector ? jl::shell::kInspectorMetrics : jl::shell::kSidebarMetrics;
    // What the controls give it in the split now (the built plan still holds
    // them), so a width a resize gave it since its minimum was set isn't
    // taken for a drag.
    const CGFloat heldMinimum = MAX(item.minimumThickness, [self controlsMinimumForInspector:inspector plan:_plan]);
    item.minimumThickness = metrics.minimum;
    NSView* arranged = item.collapsed ? nil : [self arrangedViewOfItem:item];
    if (!arranged || before <= 0) return;
    const CGFloat width = NSWidth(arranged.frame);
    if (width > heldMinimum + 0.5 || fabs(width - before) < 0.5) return;  // dragged wider: the user's width stays
    [self setWidth:before ofSideItem:item];
    JLShellLog([NSString stringWithFormat:@"controls: %@ back to %.0f", inspector ? @"inspector" : @"sidebar", before]);
}

/// Before the side steps (review 4): the footer leaves now, before any side
/// collapses or is rebuilt, unless `target` keeps it in the same column with
/// the same elements; a side that stops holding it gets its metrics and
/// width back; a side about to hold it gets its raised minimum, so showing
/// it lands at 320 (or the room the window has).
- (void)detachControlsFor:(const jl::shell::ShellPlan&)target changes:(unsigned)changes {
    const jl::shell::Column built = _plan.controlsColumn;
    const jl::shell::Column next = target.controlsColumn;
    if (_footerBand && !jl::shell::footerKept(_plan, target, changes)) [self detachControlsFooter];
    for (int i = 0; i < 2; ++i) {
        const BOOL inspector = i == 1;
        const jl::shell::Column column = inspector ? jl::shell::Column::Inspector : jl::shell::Column::Sidebar;
        if (built == column && next != column) [self releaseControlsSide:inspector];
        if (next == column && built != column) {
            NSSplitViewItem* item = inspector ? _inspectorItem : _sidebarItem;
            NSView* arranged = (item && !item.collapsed) ? [self arrangedViewOfItem:item] : nil;
            _controlsWidthBefore[i] = arranged ? NSWidth(arranged.frame) : [self rememberedWidthForInspector:inspector holding:NO];
        }
    }
    _holdingColumn = next;
    [self applyControlsSideMetrics:target];
}

/// After the side steps: every fold fitted to the column it is about to have
/// (the D381 class: the bar coming back costs every column 84 pt), the bands
/// whose regions change rebuilt, then the footer attached to its column.
- (void)applyBandsAndControls:(const jl::shell::ShellPlan&)target changes:(unsigned)changes {
    const CGFloat column = [self columnHeightFor:target];
    // The fold about to get the footer is fitted when it does (setFooterBand:column:).
    JLShellFoldViewController* receiving = [self foldForColumn:target.controlsColumn];
    if (receiving == _footerFold) receiving = nil;
    const struct {
        JLShellFoldViewController* fold;
        jl::shell::Column column;
    } folds[] = {
        {[self sideOfItem:_sidebarItem], jl::shell::Column::Sidebar},
        {_column, jl::shell::Column::Middle},
        {[self sideOfItem:_inspectorItem], jl::shell::Column::Inspector},
    };
    for (const auto& entry : folds) {
        if (entry.fold && entry.fold != receiving) {
            [entry.fold fitOpenFoldToColumn:column footer:target.controlsColumn == entry.column];
        }
    }
    if (changes & jl::shell::Band) [self buildBandsForPlan:target];
    [self attachControlsFooterForPlan:target];
}

#pragma mark - Live apply

- (void)settingsChanged:(NSNotification*)notification {
    if (_applyPending) return;
    _applyPending = YES;
    // Once per run loop turn, and outside the Preferences page's action.
    __weak JLShellController* weakSelf = self;
    dispatch_async(dispatch_get_main_queue(), ^{
        [weakSelf applySettings];
    });
}

- (void)applySettings {
    _applyPending = NO;
    if (!_split) return;

    const jl::shell::ShellSettings settings = [self settingsForPlan];
    const jl::shell::ShellPlan target = jl::shell::makePlan(settings, _layout, JLShellResolver(), JLShellIdentity());
    const unsigned changes = jl::shell::diff(_plan, target);
    if (_plan.tabs) {
        [self applyTabsPlan:target changes:changes];
        return;
    }
    const BOOL leftOutChanged = target.leftOut != _plan.leftOut;  // diagnostics only, not in diff

    // Apply order: Chrome, Restyle, controls detach, Sidebar, Inspector,
    // drawers, Pages, bands and controls, Pane.
    if (changes & jl::shell::Chrome) [self applyTitlebar:target.titlebar];
    if (changes & jl::shell::Restyle) [self applyLook:target];
    const unsigned controlsDetach = jl::shell::Controls | jl::shell::Band | jl::shell::SidebarShown | jl::shell::SidebarElement |
                                    jl::shell::InspectorShown | jl::shell::InspectorElement;
    if (changes & controlsDetach) [self detachControlsFor:target changes:changes];
    if (changes & (jl::shell::SidebarShown | jl::shell::SidebarElement)) {
        [self applySide:NO target:target elementChanged:(changes & jl::shell::SidebarElement) != 0];
    }
    if (changes & (jl::shell::InspectorShown | jl::shell::InspectorElement)) {
        [self applySide:YES target:target elementChanged:(changes & jl::shell::InspectorElement) != 0];
    }
    // A side rebuilt above already has the target's list, so this is a no-op there.
    if (changes & jl::shell::SidebarDrawer) [[self sideOfItem:_sidebarItem] setDrawerElements:JLShellNames(target.sidebarDrawer)];
    if (changes & jl::shell::InspectorDrawer) {
        [[self sideOfItem:_inspectorItem] setDrawerElements:JLShellNames(target.inspectorDrawer)];
    }
    if (changes & jl::shell::Pages) [_column showPages:[self pagesForPlan:target]];
    // A side rebuilt above gets its controls minimum here.
    if (changes & controlsDetach) [self applyControlsSideMetrics:target];
    // Elements or edges: Playback Controls and the seekbar come back in their
    // new slots (a band whose regions stay is kept); the controls' footer
    // goes on its column. The pages and sides are untouched.
    if (changes & (jl::shell::Band | jl::shell::Controls)) {
        [self applyBandsAndControls:target changes:changes];
    } else if (!jl::shell::footerKept(_plan, target, changes)) {
        // The side holding the footer was rebuilt above for another element
        // (the sidebar chosen in Preferences): the footer goes on the new one.
        [self attachControlsFooterForPlan:target];
    }
    // The pane's panels: kept where the element stays, parked when a mode
    // switch takes a kept one out, the pane item gone with an empty list,
    // created folded from none; the overlay created, shown or hidden.
    if (changes & jl::shell::Pane) {
        [_column setPaneElements:JLShellNames(target.pane)
                            keep:JLShellNames(target.paneKeep)
                         overlay:JLShellString(target.overlay)];
    }

    _plan = target;
    _preset = settings.preset;
    _paneMode = settings.paneMode;
    _controlsPlace = settings.controlsPlace;
    // New pages, sides or bands get Compact's top row; a titlebar change sets it.
    [self updateTopRowChromeFor:_plan];
    // A mode chosen from a menu: the pane opens in it (choosing the current
    // mode just opens it).
    if (_openPaneAfterApply) {
        _openPaneAfterApply = NO;
        if (_column.hasPane && !_column.paneOpen) [_column togglePane:nil];
    }
    JLShellLog([NSString stringWithFormat:@"apply: %s (preset=%s look=%@ titlebar=%s controls=%@ pane mode=%@ pane=%@)",
                jl::shell::describeChanges(changes).c_str(), jl::shell::presetToStored(settings.preset),
                JLShellLookText(target, _look), jl::shell::titlebarToStored(target.titlebar),
                JLShellControlsText(target, _preset, _controlsPlace), [self paneModeText], [self paneStateText]]);
    // As on the start line, whenever the list changes ("none" once it empties).
    if (leftOutChanged) JLShellLogLeftOut(target.leftOut);
    [self syncActivePlaylistFollowing];
}

/// Tabs mode's live apply: only the pages can change (the Playlist page's
/// element, P12-9). The old pages' elements leave the window first, as in
/// window mode's showPages:. A change to a setting tabs mode doesn't read
/// rebuilds nothing and logs nothing.
- (void)applyTabsPlan:(const jl::shell::ShellPlan&)target changes:(unsigned)changes {
    if (changes & jl::shell::Pages) {
        JLShellPagesViewController* old = _tabsPages;
        _tabsPages = [self pagesForPlan:target];
        [old tearDown];
        [_content showChild:_tabsPages];
    }
    _plan = target;
    [self syncActivePlaylistFollowing];
    if (changes) {
        NSMutableArray<NSString*>* pages = [NSMutableArray array];
        for (const jl::shell::Region& page : target.pages) [pages addObject:JLShellString(page.element)];
        JLShellLog([NSString stringWithFormat:@"apply: %s (tabs mode, pages=%@)", jl::shell::describeChanges(changes).c_str(),
                    pages.count ? [pages componentsJoinedByString:@","] : @"none"]);
    }
}

/// For log lines: the stored pane mode, and what is shown when Spectrogram
/// is missing ("spectrogram (not installed: vis)").
- (NSString*)paneModeText {
    NSString* stored = @(jl::shell::paneModeToStored(_paneMode));
    if (_paneMode == _plan.paneMode) return stored;
    return [NSString stringWithFormat:@"%@ (not installed: %s)", stored, jl::shell::paneModeToStored(_plan.paneMode)];
}

/// For log lines: "open", "closed" or "none".
- (NSString*)paneStateText {
    if (!_column.hasPane) return @"none";
    return _column.paneOpen ? @"open" : @"closed";
}

/// What `plan`'s look and variants draw on this system right now. Tabs mode
/// has no panels and keeps today's variants (the plan's defaults there).
- (jl::shell::EffectiveLook)currentLookFor:(const jl::shell::ShellPlan&)plan {
    return JLShellCurrentLook(plan.look, plan.corners, plan.glass);
}

/// A band's style for `plan`: tabs mode keeps 0.2.0's bar, at 12 and never
/// Clear; window mode follows the drawn look.
- (jl::shell::BandStyle)bandStyleFor:(const jl::shell::ShellPlan&)plan {
    return plan.tabs ? jl::shell::tabsBandStyle(JLShellHasLiquidGlass()) : jl::shell::bandStyle(_look);
}

/// Draws `plan`'s look and variants as this system allows (core/shell/ShellLook.h).
/// When the drawn Glass or Solid changes: a new canvas in place of the old
/// one (Large corners and Clear glass keep the canvas). Each band's style
/// follows, which swaps its surface when the style differs. Always: every
/// panel restyled and redrawn, including the sides that haven't loaded yet.
/// Hosted views never leave the window. `plan` is the target during an
/// apply (the built plan is replaced after it). Returns whether anything
/// drawn changed.
- (BOOL)applyLook:(const jl::shell::ShellPlan&)plan {
    const jl::shell::EffectiveLook look = [self currentLookFor:plan];
    const BOOL changed = !(look == _look);
    const BOOL canvasChanged = look.look != _look.look;
    _look = look;
    if (canvasChanged) {
        JLShellCanvasView* canvas = [[JLShellCanvasView alloc] initWithFrame:self.view.bounds look:look.look];
        canvas.dragsWindow = _compactRows;  // a new canvas keeps Compact's gap dragging
        if (_canvas) {
            [self.view replaceSubview:_canvas with:canvas];
        } else {
            [self.view addSubview:canvas positioned:NSWindowBelow relativeTo:nil];
        }
        _canvas = canvas;
    }
    for (JLShellBandViewController* band in _bands) band.style = [self bandStyleFor:plan];
    _footerBand.style = [self bandStyleFor:plan];
    for (NSSplitViewItem* item in _split.splitViewItems) {
        if ([item.viewController isKindOfClass:[JLShellPanelViewController class]]) {
            ((JLShellPanelViewController*)item.viewController).look = look;
        }
        [self sideOfItem:item].look = look;  // both panels, loaded or not
    }
    _column.look = look;  // the pages panel and the pane's panels, folded or not
    if (_split.isViewLoaded) JLShellRestylePanels(_split.view, look);
    return changed;
}

- (void)accessibilityDisplayOptionsChanged:(NSNotification*)notification {
    if (_plan.tabs || !_split) return;
    [_canvas refreshTint];
    if ([self applyLook:_plan]) {
        JLShellLog([NSString stringWithFormat:@"accessibility: look=%@", JLShellLookText(_plan, _look)]);
    }
}

/// The shell's titlebar request: a new one (it becomes the window's latest,
/// and a Compact one re-arms after a yield), or none for Standard.
- (void)applyTitlebar:(jl::shell::Titlebar)titlebar {
    JLShellRootView* root = (JLShellRootView*)self.view;
    root.titlebar = titlebar;
    [root applyChrome];
}

/// The window's titlebar or its measurements changed (UI/JLShellWindowChrome.h).
- (void)windowChromeChanged:(NSNotification*)notification {
    if (notification.object != self.view.window || _plan.tabs) return;
    [self updateTopRowChrome];
    if (_plan.meter) [self scheduleChromeMeasurementLog];
}

/// Compact chosen again in Preferences while it is the stored choice: if it
/// yielded in this shell's window, a new request takes it back (the toolbar
/// hidden again). Otherwise nothing changes.
- (void)compactChosenAgain:(NSNotification*)notification {
    if (_plan.tabs || _plan.titlebar != jl::shell::Titlebar::Compact) return;
    NSWindow* window = self.view.window;
    if (!window || ![JLShellWindowChrome chromeOfWindow:window].yielded) return;
    JLShellLog(@"chrome: compact chosen again in Preferences; the yield ends");
    [self applyTitlebar:jl::shell::Titlebar::Compact];
}

#pragma mark - Compact top row (P13c)

/// A notch as a view takes it: width and depth, NSZeroSize for none.
static NSSize JLShellNotchSize(const jl::shell::Notch& notch) {
    return notch.empty() ? NSZeroSize : NSMakeSize(notch.width, notch.depth);
}

/// For log lines: "69x23", or "none".
static NSString* JLShellNotchText(const jl::shell::Notch& notch) {
    return notch.empty() ? @"none" : [NSString stringWithFormat:@"%.0fx%.0f", notch.width, notch.depth];
}

/// The titlebar's height above the root's top: what the root's safe-area
/// top is, measured from the window so it is current before layout.
- (CGFloat)measuredSafeTop {
    NSView* root = self.view;
    NSWindow* window = root.window;
    if (!window) return 0;
    const NSRect inWindow = [root convertRect:root.bounds toView:nil];
    return MAX(0, NSMaxY(inWindow) - NSMaxY(window.contentLayoutRect));
}

/// `windowRect` (window coordinates) in the root, as a top-left rect.
- (NSRect)rootTopLeftRect:(NSRect)windowRect {
    NSView* root = self.view;
    NSRect r = [root convertRect:windowRect fromView:nil];
    if (!root.isFlipped) r.origin.y = NSHeight(root.bounds) - NSMaxY(r);
    return r;
}

/// The strip `plan`'s top band gets under Compact: compactStrip of the
/// windowed titlebar height last measured; 0 without Compact or a top band.
- (CGFloat)compactStripFor:(const jl::shell::ShellPlan&)plan compact:(BOOL)compact {
    if (!compact || !JLShellHasTopBand(plan)) return 0;
    const CGFloat titlebar = _windowedSafeTop > 0 ? _windowedSafeTop : 32;  // 32: measured on macOS 27, before any measurement
    return jl::shell::compactStrip(titlebar);
}

/// The height of the outer split (every column) for `plan` in the root
/// now, with the top row updateTopRowChromeFor: gives it: under Compact at
/// kGap with the top band's strip (in full screen too), otherwise below the
/// titlebar.
- (CGFloat)columnHeightFor:(const jl::shell::ShellPlan&)plan {
    NSView* root = self.view;
    NSWindow* window = root.window;
    const BOOL compact = window && [JLShellWindowChrome chromeOfWindow:window].compact;
    return jl::shell::splitHeightFor(plan, NSHeight(root.bounds), compact ? 0 : [self measuredSafeTop],
                                   [self compactStripFor:plan compact:compact], _playerStopped);
}

- (void)playbackChanged:(NSNotification*)notification {
    const BOOL stopped = playerStopped();
    if (_playerStopped == stopped) return;
    _playerStopped = stopped;
    if (!JLShellHasTopBand(_plan)) return;
    [self fitFoldsForPlan:_plan];
    for (JLShellBandViewController* band in _bands) band.idleWaveform = stopped;
}

- (void)fitFoldsForPlan:(const jl::shell::ShellPlan&)plan {
    const CGFloat column = [self columnHeightFor:plan];
    JLShellFoldViewController* const folds[] = {[self sideOfItem:_sidebarItem], _column, [self sideOfItem:_inspectorItem]};
    for (JLShellFoldViewController* fold : folds) [fold fitOpenFoldToColumn:column];
}

- (void)updateTopRowChrome {
    [self updateTopRowChromeFor:_plan];
}

/// Puts Compact's top row in place for `plan` (idempotent; logs only on a
/// change), from the window's effective titlebar and measured buttons:
/// - the top-row guide at kGap (Compact) or below the safe area;
/// - with a top band: its strip (compactStrip of the windowed titlebar
///   height), dragging, and the corner button in the strip, level with the
///   window buttons;
/// - otherwise the columns: forced headers that drag, the first visible
///   column's header keeping room for the window buttons, the last one's
///   holding the corner button;
/// - the notches (P15): the top band's outline curves around the window
///   buttons and the corner button; without a band, the first visible
///   column's top panel around the buttons and the last one's around the
///   corner button (one column: both, as deep as the deeper one), each
///   page area rounded where a notch's curve reaches it;
/// - the gaps drag.
/// Not Compact (or yielded): all of it off, the button dropped.
- (void)updateTopRowChromeFor:(const jl::shell::ShellPlan&)plan {
    if (plan.tabs || !_split || !self.isViewLoaded) return;
    JLShellRootView* root = (JLShellRootView*)self.view;
    NSWindow* window = root.window;
    JLShellWindowChrome* chrome = window ? [JLShellWindowChrome chromeOfWindow:window] : nil;
    const BOOL compact = chrome.compact;
    const BOOL fullScreen = chrome.fullScreen;
    const BOOL topBand = JLShellHasTopBand(plan);

    // Measured outside full screen only: in full screen the strip keeps its
    // windowed height and the button its place.
    NSRect zoom = NSZeroRect;
    if (compact && !fullScreen) {
        const CGFloat safeTop = [self measuredSafeTop];
        if (safeTop > 0) _windowedSafeTop = safeTop;
        if (!NSIsEmptyRect(chrome.zoomButtonFrame) && !chrome.buttonsHidden) {
            zoom = [self rootTopLeftRect:chrome.zoomButtonFrame];
            _windowedLightsMid = NSMidY(zoom);
        }
    }
    const CGFloat strip = [self compactStripFor:plan compact:compact];
    const CGFloat lightsRoom = compact ? jl::shell::compactLightsRoom(NSMaxX(zoom), jl::shell::kGap, fullScreen,
                                                                    chrome.buttonsHidden || NSIsEmptyRect(zoom))
                                       : 0;
    // The notches (P15): from the measured zoom button and constants only,
    // never from a panel's or the button's frame, so they are right before
    // any layout and never go stale on a resize (R2).
    const jl::shell::Notch lightsNotch =
        compact ? jl::shell::compactLeadingNotch(NSMaxX(zoom), NSMaxY(zoom), fullScreen,
                                               chrome.buttonsHidden || NSIsEmptyRect(zoom))
                : jl::shell::Notch{};
    // The corner button in a header: 24 tall, centred in it.
    const jl::shell::Notch headerButtonNotch =
        jl::shell::compactTrailingNotch(jl::shell::kHeaderHeight / 2, jl::shell::kCompactButtonHeight);

    // The split changes height with the top row: an open fold fits first
    // (D381's class: never grow the window).
    if (compact != _compactRows || strip != _compactStrip) {
        [self fitFoldsForPlan:plan];
    }
    _compactRows = compact;
    _compactStrip = strip;
    _lightsRoom = lightsRoom;
    root.compactRows = compact;
    _canvas.dragsWindow = compact;

    // The corner button lives only under Compact.
    if (compact && !_outputButton) _outputButton = [[JLShellOutputButton alloc] init];
    JLShellOutputButton* button = compact ? _outputButton : nil;

    JLShellBandViewController* topBandController = nil;
    for (JLShellBandViewController* band in _bands) {
        if (band.edge == jl::shell::Edge::Top) topBandController = band;
    }
    // The columns: the sides' and the middle column's pages headers.
    JLShellPagesViewController* sidebarPages = [self sideOfItem:_sidebarItem].topPages;
    JLShellPagesViewController* middlePages = _column.pages;
    JLShellPagesViewController* inspectorPages = [self sideOfItem:_inspectorItem].topPages;
    NSMutableArray<JLShellPagesViewController*>* visible = [NSMutableArray array];
    if (sidebarPages && plan.sidebarShown) [visible addObject:sidebarPages];
    if (middlePages) [visible addObject:middlePages];
    if (inspectorPages && plan.inspectorShown) [visible addObject:inspectorPages];
    const BOOL columnsTop = compact && !topBand;
    JLShellPagesViewController* first = columnsTop ? visible.firstObject : nil;
    JLShellPagesViewController* last = columnsTop ? visible.lastObject : nil;

    // Take the button out of every place it shouldn't be, then put it in
    // its place (a view moving between containers never loses it).
    NSMutableArray<JLShellPagesViewController*>* allPages = [NSMutableArray array];
    for (JLShellPagesViewController* pages : {sidebarPages, middlePages, inspectorPages}) {
        if (pages) [allPages addObject:pages];
    }
    for (JLShellPagesViewController* pages in allPages) {
        if (pages != last && pages.cornerAccessory) pages.cornerAccessory = nil;
    }
    for (JLShellBandViewController* band in _bands) {
        if ((band != topBandController || !compact) && band.stripAccessory) [band setStripAccessory:nil centerFromTop:0];
    }
    JLShellPanelViewController* sidebarPanel = [self sideOfItem:_sidebarItem].topPanel;
    JLShellPanelViewController* middlePanel = _column.contentPanel;
    JLShellPanelViewController* inspectorPanel = [self sideOfItem:_inspectorItem].topPanel;
    jl::shell::Notches firstNotches, lastNotches;  // for the log line
    for (JLShellPagesViewController* pages in allPages) {
        const jl::shell::Notches notches =
            jl::shell::fitNotches(pages == first ? lightsNotch : jl::shell::Notch{},
                                pages == last && button ? headerButtonNotch : jl::shell::Notch{}, jl::shell::kHeaderHeight);
        if (pages == first) firstNotches = notches;
        if (pages == last) lastNotches = notches;
        JLShellPanelViewController* panel =
            pages == sidebarPages ? sidebarPanel : pages == inspectorPages ? inspectorPanel : middlePanel;
        [panel setLeadingNotch:JLShellNotchSize(notches.leading) trailingNotch:JLShellNotchSize(notches.trailing)];
        const jl::shell::CornerRadii corners =
            jl::shell::notchedContentCorners(_look.radius, notches.leading, notches.trailing, jl::shell::kHeaderHeight);
        [pages setPageCornerRadiusLeading:corners.leading trailing:corners.trailing];
        pages.forcesHeader = columnsTop;
        pages.dragsWindow = columnsTop;
        // The switcher and the accessory keep kCompactLightsGap clear of a notch (R5).
        pages.leadingReserve = !notches.leading.empty() ? notches.leading.width + jl::shell::kCompactLightsGap
                                                        : (pages == first ? lightsRoom : 0);
        pages.trailingReserve = notches.trailing.empty() ? 0 : notches.trailing.width + jl::shell::kCompactLightsGap;
        pages.cornerAccessory = pages == last ? button : nil;
    }
    // Level with the window buttons; the strip's middle without a measurement.
    const CGFloat lightsMid = _windowedLightsMid > 0 ? _windowedLightsMid : jl::shell::kGap + strip / 2;
    const jl::shell::Notches bandNotches =
        (compact && topBand && topBandController)
            ? jl::shell::fitNotches(lightsNotch,
                                  jl::shell::compactTrailingNotch(lightsMid - jl::shell::kGap, jl::shell::kCompactStripButtonHeight),
                                  strip)
            : jl::shell::Notches{};
    for (JLShellBandViewController* band in _bands) {
        const BOOL top = band == topBandController;
        band.compactStrip = top ? strip : 0;
        band.dragsWindow = compact && top;
        [band setLeadingNotch:top ? JLShellNotchSize(bandNotches.leading) : NSZeroSize
                trailingNotch:top ? JLShellNotchSize(bandNotches.trailing) : NSZeroSize];
    }
    if (compact && topBand && topBandController) {
        button.buttonHeight = jl::shell::kCompactStripButtonHeight;
        [topBandController setStripAccessory:button centerFromTop:lightsMid - jl::shell::kGap];
    } else if (button) {
        button.buttonHeight = jl::shell::kCompactButtonHeight;
    }
    if (!compact && _outputButton) {
        [_outputButton removeFromSuperview];
        [_outputButton tearDown];
        _outputButton = nil;
    }

    // One console line per change.
    NSString* text = nil;
    if (!compact) {
        text = chrome.yielded ? @"top row: below the titlebar (compact yielded)" : @"top row: below the titlebar";
    } else if (topBand) {
        text = [NSString stringWithFormat:@"compact top row: top band with a %.0f pt strip, shell button in the strip, notches %@ and %@%@",
                strip, JLShellNotchText(bandNotches.leading), JLShellNotchText(bandNotches.trailing),
                fullScreen ? @" (full screen)" : @""];
    } else {
        NSString* (^name)(JLShellPagesViewController*) = ^NSString*(JLShellPagesViewController* pages) {
            return pages == sidebarPages ? @"sidebar" : pages == inspectorPages ? @"inspector" : @"middle column";
        };
        text = [NSString stringWithFormat:@"compact top row: columns at %.0f pt, window buttons' room %.0f pt in the %@ header, shell button in the %@ header, notches %@ and %@%@",
                jl::shell::kGap, lightsRoom, first ? name(first) : @"no", last ? name(last) : @"no",
                JLShellNotchText(firstNotches.leading), JLShellNotchText(lastNotches.trailing),
                fullScreen ? @" (full screen)" : @""];
    }
    if (![text isEqualToString:_topRowText] && (compact || _topRowText)) {
        _topRowText = text;
        JLShellLog(text);
        if (_plan.meter) [self scheduleChromeMeasurementLog];
    }
}

/// meter=1: one line per change, a turn later so the layout has settled:
/// the record's measurements, the root's safe-area top and the window
/// buttons in root coordinates (y from the root's top).
- (void)scheduleChromeMeasurementLog {
    if (_chromeLogPending) return;
    _chromeLogPending = YES;
    __weak JLShellController* weakSelf = self;
    dispatch_async(dispatch_get_main_queue(), ^{
        JLShellController* strongSelf = weakSelf;
        if (!strongSelf) return;
        strongSelf->_chromeLogPending = NO;
        [strongSelf logChromeMeasurements];
    });
}

- (NSString*)rootRectText:(NSRect)windowRect {
    if (NSIsEmptyRect(windowRect)) return @"none";
    NSView* root = self.view;
    const NSRect r = [root convertRect:windowRect fromView:nil];
    const CGFloat top = root.isFlipped ? NSMinY(r) : NSHeight(root.bounds) - NSMaxY(r);
    return [NSString stringWithFormat:@"x %.0f-%.0f y %.0f-%.0f", NSMinX(r), NSMaxX(r), top, top + NSHeight(r)];
}

- (void)logChromeMeasurements {
    NSView* root = self.view;
    JLShellWindowChrome* chrome = root.window ? [JLShellWindowChrome chromeOfWindow:root.window] : nil;
    if (!chrome) return;
    [root.window layoutIfNeeded];
    NSString* button = @"none";
    if (_outputButton.window) {
        const NSRect r = [self rootTopLeftRect:[_outputButton convertRect:_outputButton.bounds toView:nil]];
        button = [NSString stringWithFormat:@"x %.0f-%.0f y %.0f-%.0f", NSMinX(r), NSMaxX(r), NSMinY(r), NSMaxY(r)];
    }
    JLShellLog([NSString stringWithFormat:@"chrome measured: %@; root safe area top %.0f; buttons in root: close %@, miniaturize %@, zoom %@; strip %.0f, lights room %.0f, shell button %@",
                [chrome measurementText], root.safeAreaInsets.top, [self rootRectText:chrome.closeButtonFrame],
                [self rootRectText:chrome.miniaturizeButtonFrame], [self rootRectText:chrome.zoomButtonFrame],
                _compactStrip, _lightsRoom, button]);
}

- (void)applySide:(BOOL)inspector target:(const jl::shell::ShellPlan&)target elementChanged:(BOOL)elementChanged {
    const std::vector<jl::shell::Region> regions = inspector ? target.inspector : JLShellRegionList(target.sidebar);
    const BOOL shown = inspector ? target.inspectorShown : target.sidebarShown;
    NSSplitViewItem* item = inspector ? _inspectorItem : _sidebarItem;

    if (!elementChanged) {
        [self setSideItem:item shown:shown inspector:inspector];
        return;
    }

    // Another element (between a preset and the layout line, or the sidebar's
    // element chosen in Preferences), or another inspector list: a new item
    // in the same place, collapsed per `shown`, at the old width.
    CGFloat width = [self wantedWidthForInspector:inspector];
    if (item) {
        if (!item.collapsed && item.viewController.viewLoaded) width = NSWidth(item.viewController.view.frame);
        JLShellSideViewController* side = [self sideOfItem:item];
        if (!item.viewController.viewLoaded) {
            // Never shown, so nothing was created. removeSplitViewItem: would
            // load the view, creating the old element only to drop it (and
            // after its teardown); a bare view stands in, and no viewDidLoad runs.
            item.viewController.view = [[NSView alloc] initWithFrame:NSZeroRect];
        } else if (side) {
            [side tearDown];  // the element, every created drawer tab and a footer it still holds
            if (_footerFold == side) {
                _footerBand = nil;
                _footerFold = nil;
            }
        } else {
            [[self slotControllerOfItem:item] tearDown];
        }
        [_split removeSplitViewItem:item];
        item = nil;
    }
    if (!regions.empty()) {
        // The target's drawer list: the drawer step after this one finds it
        // already there (the drawer's own state survives in its keys).
        item = [self sideItemFor:regions
                       inspector:inspector
                           shown:shown
                          drawer:inspector ? target.inspectorDrawer : target.sidebarDrawer];
        [_split insertSplitViewItem:item atIndex:inspector ? (NSInteger)_split.splitViewItems.count : 0];
        if (_windowTurnPassed) [[self sideOfItem:item] prepareFold];
        if (shown) {
            // One turn later, once the split has laid the new item out.
            __weak JLShellController* weakSelf = self;
            __weak NSSplitViewItem* weakItem = item;
            dispatch_async(dispatch_get_main_queue(), ^{
                JLShellController* strongSelf = weakSelf;
                [strongSelf setWidth:width ofSideItem:weakItem];
                [strongSelf updateTopRowChrome];
            });
        }
    }
    if (inspector) {
        _inspectorItem = item;
    } else {
        _sidebarItem = item;
    }
}

/// Collapses or uncollapses a side, animated unless Reduce Motion is on.
/// A side that was off at launch has never loaded: its first enable is not
/// animated and sets its remembered width in the same turn, before anything
/// draws. Later, AppKit restores the last width on uncollapse. The side's
/// drawer learns whether it is shown (it creates a tab only then), and one
/// left open is fitted to the column before the side comes back, so the
/// window keeps its height.
- (void)setSideItem:(NSSplitViewItem*)item shown:(BOOL)shown inspector:(BOOL)inspector {
    if (!item || item.collapsed == !shown) return;
    JLShellSideViewController* side = [self sideOfItem:item];
    if (shown && !item.viewController.viewLoaded) {
        side.sideShown = YES;  // before the load: its drawer prepares on first show
        item.collapsed = NO;
        [_split.view layoutSubtreeIfNeeded];
        [self setWidth:[self wantedWidthForInspector:inspector] ofSideItem:item];
        return;
    }
    if (shown) {
        [side fitOpenFoldToColumn:NSHeight(_split.splitView.bounds)];  // every column is the split's height
    } else {
        side.sideShown = NO;
    }
    if (NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion) {
        item.collapsed = !shown;
    } else {
        __weak JLShellController* weakSelf = self;
        [NSAnimationContext runAnimationGroup:^(NSAnimationContext* context) {
            context.duration = kSideAnimation;
            item.animator.collapsed = !shown;
        } completionHandler:^{
            [weakSelf updateTopRowChrome];  // the first and last visible columns, settled
        }];
    }
    if (shown) side.sideShown = YES;  // an open drawer creates its selected tab now
}

/// The slot a side item hosts: the item's controller in tabs mode, the
/// side container's element slot in window mode.
- (nullable JLShellSlotViewController*)slotControllerOfItem:(NSSplitViewItem*)item {
    NSViewController* controller = item.viewController;
    if ([controller isKindOfClass:[JLShellSlotViewController class]]) return (JLShellSlotViewController*)controller;
    if (JLShellSideViewController* side = [self sideOfItem:item]) return side.sideSlot;
    if ([controller isKindOfClass:[JLShellPanelViewController class]]) {
        return ((JLShellPanelViewController*)controller).slotController;
    }
    return nil;
}

/// A window-mode side item's container (element over drawer); nil otherwise.
- (nullable JLShellSideViewController*)sideOfItem:(nullable NSSplitViewItem*)item {
    NSViewController* controller = item.viewController;
    return [controller isKindOfClass:[JLShellSideViewController class]] ? (JLShellSideViewController*)controller : nil;
}

#pragma mark - Side widths

/// The remembered width of a side, or its initial width; at least 320 (or
/// its maximum) while it holds the controls (sideMetricsHoldingControls).
/// Tabs mode keeps 0.2.0's behaviour: initial widths, nothing remembered.
- (CGFloat)wantedWidthForInspector:(BOOL)inspector {
    return [self rememberedWidthForInspector:inspector
                                     holding:_holdingColumn == (inspector ? jl::shell::Column::Inspector : jl::shell::Column::Sidebar)];
}

- (CGFloat)rememberedWidthForInspector:(BOOL)inspector holding:(BOOL)holding {
    const jl::shell::SideMetrics& base = inspector ? jl::shell::kInspectorMetrics : jl::shell::kSidebarMetrics;
    if (_plan.tabs) return base.initial;
    const jl::shell::SideMetrics metrics = holding ? jl::shell::sideMetricsHoldingControls(base) : base;
    const char* key = inspector ? jl::shell::keys::kInspectorWidth : jl::shell::keys::kSidebarWidth;
    return jl::shell::sideWidth(jlshell_config::loadInt(key, 0), metrics);
}

/// The split view's arranged subview that holds `item`'s view.
- (nullable NSView*)arrangedViewOfItem:(NSSplitViewItem*)item {
    if (!item.viewController.viewLoaded) return nil;
    NSView* view = item.viewController.view;
    for (NSView* arranged in _split.splitView.arrangedSubviews) {
        if (view == arranged || [view isDescendantOf:arranged]) return arranged;
    }
    return nil;
}

/// Sets a shown side's width through its divider: the first view's right
/// divider, or the last view's left one.
- (void)setWidth:(CGFloat)width ofSideItem:(nullable NSSplitViewItem*)item {
    if (!item || item.collapsed) return;
    NSView* arranged = [self arrangedViewOfItem:item];
    if (!arranged) return;
    NSSplitView* splitView = _split.splitView;
    NSArray<NSView*>* views = splitView.arrangedSubviews;
    const NSUInteger index = [views indexOfObject:arranged];
    if (index == NSNotFound || views.count < 2) return;
    if (index == 0) {
        [splitView setPosition:width ofDividerAtIndex:0];
    } else if (index == views.count - 1) {
        [splitView setPosition:NSWidth(splitView.bounds) - width - splitView.dividerThickness
              ofDividerAtIndex:(NSInteger)index - 1];
    }
}

/// Writes the widths of the sides that are shown (after a divider drag).
- (void)saveWidths {
    if (_plan.tabs) return;
    NSView* sidebar = (_sidebarItem && !_sidebarItem.collapsed) ? [self arrangedViewOfItem:_sidebarItem] : nil;
    NSView* inspector = (_inspectorItem && !_inspectorItem.collapsed) ? [self arrangedViewOfItem:_inspectorItem] : nil;
    // A side at the minimum the controls gave it keeps its own remembered
    // width (dragging the other divider saves both).
    if (sidebar && _holdingColumn == jl::shell::Column::Sidebar &&
        NSWidth(sidebar.frame) <= _sidebarItem.minimumThickness + 0.5) {
        sidebar = nil;
    }
    if (inspector && _holdingColumn == jl::shell::Column::Inspector &&
        NSWidth(inspector.frame) <= _inspectorItem.minimumThickness + 0.5) {
        inspector = nil;
    }
    if (sidebar) jlshell_config::saveInt(jl::shell::keys::kSidebarWidth, llround(NSWidth(sidebar.frame)));
    if (inspector) jlshell_config::saveInt(jl::shell::keys::kInspectorWidth, llround(NSWidth(inspector.frame)));
    if (sidebar || inspector) {
        JLShellLog([NSString stringWithFormat:@"widths remembered:%@%@",
                    sidebar ? [NSString stringWithFormat:@" sidebar %.0f", NSWidth(sidebar.frame)] : @"",
                    inspector ? [NSString stringWithFormat:@" inspector %.0f", NSWidth(inspector.frame)] : @""]);
    }
}

- (void)splitDidResize:(NSNotification*)notification {
    NSWindow* window = self.view.window;
    if (!window) return;
    // Only a drag counts: initial sizing, setPosition and collapse
    // animations resize the subviews too, with no mouse button down. The
    // button state is the hardware's, so a click in another app would count
    // too (seen in an offscreen render); a divider drag needs this app active.
    const BOOL liveResize = window.inLiveResize;
    const BOOL drag = !liveResize && NSApp.isActive && (NSEvent.pressedMouseButtons & 1) != 0;
    if (liveResize) {
        [_meter noteActivity:@"window resize"];
    } else if (drag) {
        [_meter noteActivity:@"divider drag"];
    }

    if (drag) {
        _widthsSettled = YES;  // the user sizes the sides from here on
        if (!_plan.tabs) {
            // Default run loop mode: fires once the drag has ended.
            [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(saveWidths) object:nil];
            [self performSelector:@selector(saveWidths) withObject:nil afterDelay:kWidthSaveDelay];
        }
    } else if (_windowTurnPassed && !_widthsSettled && !_widthRetryPending) {
        // Too narrow at the window point: retry once the split has grown,
        // one turn later so the split isn't resized from inside its layout.
        _widthRetryPending = YES;
        __weak JLShellController* weakSelf = self;
        dispatch_async(dispatch_get_main_queue(), ^{
            JLShellController* strongSelf = weakSelf;
            if (!strongSelf) return;
            strongSelf->_widthRetryPending = NO;
            [strongSelf applyInitialWidths];
        });
    }
    // The side holding the controls follows the room the window gives it.
    if (!drag && _windowTurnPassed && !_plan.tabs) [self scheduleControlsSideRefresh];
}

#pragma mark - The Browser page (S4, S5)

/// The content pages: the column's in window mode, the bare ones in tabs mode.
- (nullable JLShellPagesViewController*)contentPages {
    return _plan.tabs ? _tabsPages : _column.pages;
}

/// Follows the active playlist while this shell is in a window and its
/// plan has a Browser page (Integration/ActivePlaylistWatch.h).
- (void)syncActivePlaylistFollowing {
    std::vector<std::string> pages;
    for (const jl::shell::Region& page : _plan.pages) pages.push_back(page.element);
    const BOOL follow = self.isViewLoaded && self.view.window != nil && jl::shell::browserPageIndex(pages) >= 0 &&
                        !JLShellIsQuitting();
    JLShellFollowActivePlaylist(self, follow);
}

/// SimPlaylist's Cmd+Shift+F (shared/jl_search_page.h): in this shell's
/// window, the Browser page at once, as a click on its segment shows it
/// (an overlay over the pages folds away). Nothing without one.
- (void)browserPageRequested:(NSNotification*)notification {
    if (!NSThread.isMainThread) {
        // The contract posts on the main thread; anything else comes over.
        __weak JLShellController* weakSelf = self;
        dispatch_async(dispatch_get_main_queue(), ^{
            [weakSelf browserPageRequested:notification];
        });
        return;
    }
    if (!self.isViewLoaded || !self.view.window || notification.object != self.view.window) return;
    JLShellPagesViewController* pages = [self contentPages];
    const int index = jl::shell::browserPageIndex(JLShellStrings(pages.elements));
    if (index < 0 || (pages.selectedIndex == index && !pages.overlayCovers)) return;
    if ([pages showPageAtIndex:index]) {
        JLShellLog(@"Cmd+Shift+F: Browser page");
    } else {
        JLShellLog(@"Cmd+Shift+F: Browser page not shown; the pages haven't loaded yet");
    }
}

/// S5 (core/shell/ShellPages.h, pageForActivePlaylist): the Browser playlist made
/// active shows the Browser page; another one while the Browser page shows
/// shows the Playlist page.
- (void)activePlaylistChangedToBrowser:(BOOL)toBrowser browsingOn:(BOOL)browsingOn {
    if (!self.isViewLoaded || !self.view.window) return;
    JLShellPagesViewController* pages = [self contentPages];
    const std::vector<std::string> elements = JLShellStrings(pages.elements);
    const int browser = jl::shell::browserPageIndex(elements);
    const int playlist = jl::shell::playlistPageIndex(elements);
    jl::shell::ActivationFacts facts;
    facts.browsingOn = browsingOn;
    facts.toBrowserPlaylist = toBrowser;
    facts.hasBrowserPage = browser >= 0;
    facts.hasPlaylistPage = playlist >= 0;
    facts.browserPageShown = browser >= 0 && pages.selectedIndex == browser && !pages.overlayCovers;
    switch (jl::shell::pageForActivePlaylist(facts)) {
        case jl::shell::PageSwitch::Browser:
            if ([pages showPageAtIndex:browser]) {
                JLShellLog(@"active playlist: the Browser playlist; Browser page");
            } else {
                JLShellLog(@"active playlist: the Browser playlist; Browser page not shown, the pages haven't loaded yet");
            }
            break;
        case jl::shell::PageSwitch::Playlist:
            if ([pages showPageAtIndex:playlist]) {
                JLShellLog(@"active playlist: another playlist; Playlist page");
            } else {
                JLShellLog(@"active playlist: another playlist; Playlist page not shown, the pages haven't loaded yet");
            }
            break;
        case jl::shell::PageSwitch::None:
            break;
    }
}

#pragma mark - JLShellRootViewDelegate

- (void)shellRootViewDidChangeWindow {
    [self syncActivePlaylistFollowing];
}

- (void)shellRootViewDidMoveToWindow:(NSWindow*)window {
    if (_windowTurnPassed) return;
    // Wait one turn of the run loop so the split view has its real width.
    __weak JLShellController* weakSelf = self;
    dispatch_async(dispatch_get_main_queue(), ^{
        JLShellController* strongSelf = weakSelf;
        if (!strongSelf || strongSelf->_windowTurnPassed) return;
        strongSelf->_windowTurnPassed = YES;
        [strongSelf applyInitialWidths];
        // A side holding the controls from launch: its minimum, now the split has a width.
        [strongSelf applyControlsSideMetrics:strongSelf->_plan];
        // Independently of whether the widths fit yet. A hidden side isn't
        // loaded by this; it finishes on its first show.
        [strongSelf->_column preparePane];
        [strongSelf updateTopRowChrome];
        [[strongSelf sideOfItem:strongSelf->_sidebarItem] prepareFold];
        [[strongSelf sideOfItem:strongSelf->_inspectorItem] prepareFold];
    });
}

/// Applies the remembered (or initial) widths to the shown sides, once, when
/// the split holds every shown side and the content at their minimums. Until
/// then it is retried at each split resize, or given up when the user drags
/// a divider first.
- (void)applyInitialWidths {
    if (_widthsSettled || !_split) return;
    NSWindow* window = self.view.window;
    if (!window) return;
    // Measure the split at its real width: the turn after reaching the window
    // can come before the window's first layout pass (found in an offscreen
    // render: a stale width fitted the sides to it).
    [window layoutIfNeeded];
    NSSplitView* splitView = _split.splitView;
    const CGFloat width = NSWidth(splitView.bounds);
    const BOOL sidebar = _sidebarItem && !_sidebarItem.collapsed;
    const BOOL inspector = _inspectorItem && !_inspectorItem.collapsed;
    if (width < jl::shell::initialWidthsMinimum(sidebar, inspector)) return;
    _widthsSettled = YES;
    if (!sidebar && !inspector) return;

    jl::shell::SideWidths wanted;
    if (sidebar) wanted.sidebar = [self wantedWidthForInspector:NO];
    if (inspector) wanted.inspector = [self wantedWidthForInspector:YES];
    const jl::shell::SideWidths fitted = jl::shell::fitSideWidths(width, wanted);
    if (sidebar) [self setWidth:fitted.sidebar ofSideItem:_sidebarItem];
    if (inspector) [self setWidth:fitted.inspector ofSideItem:_inspectorItem];
    JLShellLog([NSString stringWithFormat:@"initial widths applied: sidebar %.0f, inspector %.0f (split width %.0f)",
                fitted.sidebar, fitted.inspector, width]);
}

#pragma mark - JLShellMenuProvider

/// "Show Visualisations" / "Hide Visualisations", while the pane toggle is there.
- (nullable NSMenuItem*)paneToggleItem {
    if (!_column.hasPane) return nil;
    NSMenuItem* item = [[NSMenuItem alloc] initWithTitle:_column.paneOpen ? @"Hide Visualisations" : @"Show Visualisations"
                                                  action:@selector(togglePane:)
                                           keyEquivalent:@""];
    item.target = _column;
    return item;
}

/// The three pane modes, the current one checked; none when neither
/// Spectrum/Vectorscope nor Spectrogram is there. A mode that can't show is
/// disabled with the reason.
- (NSArray<NSMenuItem*>*)paneModeItemsIndented:(BOOL)indented {
    if (_plan.paneVis.empty() && !_plan.spectrogramAvailable) return @[];
    std::vector<std::string> visTitles;
    for (const std::string& name : _plan.paneVis) {
        for (const jl::shell::VisCandidate& candidate : jl::shell::visCandidates()) {
            if (name == candidate.element) visTitles.emplace_back(candidate.title);
        }
    }
    NSString* const notInstalled = @" (not installed)";
    const struct {
        jl::shell::PaneMode mode;
        NSString* title;
        BOOL enabled;
    } modes[] = {
        {jl::shell::PaneMode::Vis,
         visTitles.empty() ? @"Spectrum and Vectorscope (none available)" : JLShellString(jl::shell::joinedTitles(visTitles)),
         !visTitles.empty()},
        {jl::shell::PaneMode::Spectrogram,
         _plan.spectrogramAvailable ? @"Spectrogram" : [@"Spectrogram" stringByAppendingString:notInstalled],
         _plan.spectrogramAvailable},
        {jl::shell::PaneMode::SpectrogramOverPages,
         _plan.spectrogramAvailable ? @"Spectrogram over the Playlist"
                                    : [@"Spectrogram over the Playlist" stringByAppendingString:notInstalled],
         _plan.spectrogramAvailable},
    };
    NSMutableArray<NSMenuItem*>* items = [NSMutableArray array];
    for (const auto& entry : modes) {
        NSMenuItem* item = [[NSMenuItem alloc] initWithTitle:entry.title action:@selector(choosePaneMode:) keyEquivalent:@""];
        item.target = self;
        item.tag = (NSInteger)entry.mode;
        item.state = entry.mode == _plan.paneMode ? NSControlStateValueOn : NSControlStateValueOff;
        item.enabled = entry.enabled;
        item.indentationLevel = indented ? 1 : 0;
        [items addObject:item];
    }
    return items;
}

/// The pane toggle's right-click: show or hide, then the modes.
- (NSMenu*)paneMenu {
    if (_layout.tabs) return nil;
    NSMenu* menu = [[NSMenu alloc] initWithTitle:@"Visualisations"];
    menu.autoenablesItems = NO;  // the modes that can't show stay disabled
    if (NSMenuItem* toggle = [self paneToggleItem]) [menu addItem:toggle];
    NSArray<NSMenuItem*>* modes = [self paneModeItemsIndented:NO];
    if (modes.count && menu.numberOfItems) [menu addItem:[NSMenuItem separatorItem]];
    for (NSMenuItem* item in modes) [menu addItem:item];
    return menu.numberOfItems ? menu : nil;
}

/// A pane mode from either menu: stored like a setting (D372: the menus are
/// its only writer), applied by every open shell, and this one opens its pane.
- (void)choosePaneMode:(NSMenuItem*)sender {
    const NSInteger tag = sender.tag;
    if (tag < (NSInteger)jl::shell::PaneMode::Vis || tag > (NSInteger)jl::shell::PaneMode::SpectrogramOverPages) return;
    const jl::shell::PaneMode mode = (jl::shell::PaneMode)tag;
    JLShellLog([NSString stringWithFormat:@"pane mode chosen: %s", jl::shell::paneModeToStored(mode)]);
    jlshell_config::saveString(jl::shell::keys::kPaneMode, jl::shell::paneModeToStored(mode));
    _openPaneAfterApply = YES;
    jlshell_config::postSettingsChanged();
}

- (NSMenu*)shellMenu {
    // In tabs mode the shell is one element among others, and of the
    // Preferences only the Playlist page's element applies to it.
    if (_layout.tabs) return nil;
    NSMenu* menu = [[NSMenu alloc] initWithTitle:@"JL Shell"];
    menu.autoenablesItems = NO;  // the pane modes that can't show stay disabled
    // Groups, with a separator only between groups that have items.
    NSMutableArray<NSMutableArray<NSMenuItem*>*>* groups = [NSMutableArray array];

    // Visualisations: show or hide, then the modes, indented under it.
    NSMutableArray<NSMenuItem*>* vis = [NSMutableArray array];
    if (NSMenuItem* toggle = [self paneToggleItem]) [vis addObject:toggle];
    [vis addObjectsFromArray:[self paneModeItemsIndented:YES]];
    [groups addObject:vis];

    // Drawers, sidebar first: each side shown whose drawer has tabs.
    NSMutableArray<NSMenuItem*>* drawers = [NSMutableArray array];
    const struct {
        NSSplitViewItem* item;
        bool shown;
    } sides[] = {{_sidebarItem, _plan.sidebarShown}, {_inspectorItem, _plan.inspectorShown}};
    for (const auto& entry : sides) {
        JLShellSideViewController* side = entry.shown ? [self sideOfItem:entry.item] : nil;
        if (!side.hasDrawer) continue;
        NSString* title = [(side.open ? @"Hide " : @"Show ") stringByAppendingString:side.drawerTitles];
        NSMenuItem* drawer = [[NSMenuItem alloc] initWithTitle:title action:@selector(toggleFold:) keyEquivalent:@""];
        drawer.target = side;
        [drawers addObject:drawer];
    }
    [groups addObject:drawers];

    NSMenuItem* prefs = [[NSMenuItem alloc] initWithTitle:@"JL Shell Preferences…"
                                                   action:@selector(showShellPreferences:)
                                            keyEquivalent:@""];
    prefs.target = self;
    [groups addObject:[NSMutableArray arrayWithObject:prefs]];

    for (NSArray<NSMenuItem*>* group in groups) {
        if (!group.count) continue;
        if (menu.numberOfItems) [menu addItem:[NSMenuItem separatorItem]];
        for (NSMenuItem* item in group) [menu addItem:item];
    }
    return menu;
}

- (void)showShellPreferences:(id)sender {
    JLShellShowPreferences();
}

@end
