#import "ShellVancedController.h"
#import <objc/message.h>
#import "ShellSidebarController.h"
#import "../Integration/ElementHost.h"
#import "../Integration/ShellPlaylistCallbacks.h"
#include "../Integration/ShellPlaylists.h"
#include "../Integration/ShellConfig.h"
#include "../Integration/SVRemoteAlbums.h"
#include "../Core/ShellCore.h"
#include "../fb2k_sdk.h"
#include "../../../../shared/UpNext.h"   // after the SDK include
#import "../Artists/SVArtistLibrary.h"
#import "../Artists/SVArtistHeaderView.h"
#import "SVAlbumPageViewController.h"
#import "SVPlaylistPageViewController.h"
#import "SVNowPlayingViewController.h"
#import "SVPlaylistPageMenu.h"

using shellcore::DestKind;
using shellcore::Destination;

static const CGFloat kNavBarHeight = 38.0;
// Cross-component: PlayVanced's Now Playing button posts the toggle and tints itself from the change.
static NSString *const kToggleNowPlayingNotification = @"fb2k.toggleNowPlayingView";
static NSString *const kToggleNowPlayingFullScreenNotification = @"fb2k.toggleNowPlayingFullScreen";
static NSString *const kNowPlayingDidChangeNotification = @"fb2k.nowPlayingViewDidChange";   // {visible, available, fullScreen}
static NSString *const kToggleVisualizerNotification = @"fb2k.toggleVisualizerView";
static NSString *const kVisualizerDidChangeNotification = @"fb2k.visualizerViewDidChange";   // {visible, available}
static NSString *const kVisualizerQueryNotification = @"fb2k.visualizerViewQuery";          // answered with a didChange
static NSString *const kNowPlayingQueryNotification = @"fb2k.nowPlayingViewQuery";          // answered with a didChange
static const unsigned short kKeyCodeEscape = 53;

static const NSTimeInterval kRemoteRestoreWait = 10.0;   // saved pages that exist only on Bandcamp wait this long for the service

static const CGFloat kArtistHeaderHeight = 176.0;   // 128 pt photo + 2 x 24 pt padding (SVArtistHeaderView)

#pragma mark - Root view

// Gets key equivalents before the hosted elements and foobar's main menu.
@interface SVShellRootView : NSView
@property (nonatomic, copy, nullable) BOOL (^keyEquivalentHandler)(NSEvent *event);
@property (nonatomic, copy, nullable) void (^willLeaveWindow)(void);
@end

@implementation SVShellRootView
- (BOOL)performKeyEquivalent:(NSEvent *)event {
    if (self.keyEquivalentHandler && self.keyEquivalentHandler(event)) return YES;
    return [super performKeyEquivalent:event];
}
- (void)viewWillMoveToWindow:(NSWindow *)newWindow {
    if (!newWindow && self.window && self.willLeaveWindow) self.willLeaveWindow();
    [super viewWillMoveToWindow:newWindow];
}
@end

// 1 px separator that follows appearance changes.
@interface SVHairlineView : NSView
@end

@implementation SVHairlineView
- (void)drawRect:(NSRect)dirtyRect {
    [[NSColor separatorColor] setFill];
    NSRectFill(self.bounds);
}
@end

static NSSearchField *SVFirstVisibleSearchField(NSView *view) {
    if (view.isHidden) return nil;
    if ([view isKindOfClass:[NSSearchField class]] && ((NSSearchField *)view).isEnabled) return (NSSearchField *)view;
    for (NSView *sub in view.subviews) {
        if (NSSearchField *found = SVFirstVisibleSearchField(sub)) return found;
    }
    return nil;
}

// AlbumViewVanced lives in another dylib: no header, so call by selector.
// `name`'s songs go along, so a label's page also lists the albums it released by other artists.
static void SVSetArtistFilter(id vc, NSString *name) {
    SEL withPaths = NSSelectorFromString(@"setArtistFilter:albumPaths:");
    if ([vc respondsToSelector:withPaths]) {
        NSMutableSet<NSString *> *paths = [NSMutableSet set];
        if (name.length) {
            metadb_handle_list handles = [[SVArtistLibrary shared] handlesForArtist:name];
            for (t_size i = 0; i < handles.get_count(); i++) {
                NSString *p = [NSString stringWithUTF8String:handles[i]->get_path()];
                if (p) [paths addObject:p];
            }
        }
        ((void (*)(id, SEL, NSString *, NSSet *))objc_msgSend)(vc, withPaths, name, paths);
        return;
    }
    SEL sel = NSSelectorFromString(@"setArtistFilter:");
    if (![vc respondsToSelector:sel]) return;
    ((void (*)(id, SEL, NSString *))objc_msgSend)(vc, sel, name);
}

// Hands AlbumViewVanced the open-album callback (clicking a card opens the
// album page instead of expanding it inline). Older builds lack the setter: the
// inline expansion then stays, which is fine.
static void SVSetOpenAlbumHandler(id vc, void (^handler)(NSDictionary<NSString *, id> *)) {
    SEL sel = NSSelectorFromString(@"setOpenAlbumHandler:");
    if (![vc respondsToSelector:sel]) return;
    ((void (*)(id, SEL, id))objc_msgSend)(vc, sel, handler);
}

// First visible view that can take keyboard focus (the hosted grid / list).
static NSView *SVFirstFocusableView(NSView *view) {
    if (view.isHidden) return nil;
    if (view.acceptsFirstResponder) return view;
    for (NSView *sub in view.subviews) {
        if (NSView *found = SVFirstFocusableView(sub)) return found;
    }
    return nil;
}

static NSView *SVMakePlaceholder(NSString *text) {
    NSView *v = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 400, 300)];
    NSImageView *icon = [NSImageView imageViewWithImage:
        [NSImage imageWithSystemSymbolName:@"puzzlepiece.extension" accessibilityDescription:nil]];
    icon.symbolConfiguration = [NSImageSymbolConfiguration configurationWithPointSize:28 weight:NSFontWeightLight];
    icon.contentTintColor = [NSColor tertiaryLabelColor];
    icon.translatesAutoresizingMaskIntoConstraints = NO;
    NSTextField *label = [NSTextField labelWithString:text];
    label.textColor = [NSColor secondaryLabelColor];
    label.alignment = NSTextAlignmentCenter;
    label.translatesAutoresizingMaskIntoConstraints = NO;
    [v addSubview:icon];
    [v addSubview:label];
    [NSLayoutConstraint activateConstraints:@[
        [icon.centerXAnchor constraintEqualToAnchor:v.centerXAnchor],
        [icon.bottomAnchor constraintEqualToAnchor:v.centerYAnchor constant:-6],
        [label.centerXAnchor constraintEqualToAnchor:v.centerXAnchor],
        [label.topAnchor constraintEqualToAnchor:v.centerYAnchor constant:6],
        [label.leadingAnchor constraintGreaterThanOrEqualToAnchor:v.leadingAnchor constant:12],
        [label.trailingAnchor constraintLessThanOrEqualToAnchor:v.trailingAnchor constant:-12],
    ]];
    return v;
}

#pragma mark - Split view

// Tells when the user has finished dragging the divider (NSSplitView tracks the drag inside -mouseDown:).
@interface SVShellSplitView : NSSplitView
@property (nonatomic, copy) void (^dividerDragged)(void);
@end

@implementation SVShellSplitView
- (void)mouseDown:(NSEvent *)event {
    [super mouseDown:event];
    if (_dividerDragged) _dividerDragged();
}
@end

#pragma mark - Controller

@interface ShellVancedController () <ShellSidebarDelegate>
@end

@implementation ShellVancedController {
    NSSplitViewController *_split;
    NSSplitViewItem *_sidebarItem;
    ShellSidebarController *_sidebar;
    NSViewController *_contentVC;

    // Navigation bar
    NSButton *_sidebarToggle;
    NSSegmentedControl *_navButtons;
    NSTextField *_titleLabel;
    NSTextField *_subtitleLabel;
    NSView *_navBar;
    NSView *_navHairline;
    NSLayoutConstraint *_navBarHeight;
    NSLayoutConstraint *_navHairlineHeight;

    // Now Playing focus mode (full screen button): sidebar and top strip hidden, window full screen.
    BOOL _focusMode;
    BOOL _focusTransition;           // full screen animation in flight: toggles are ignored
    BOOL _focusSettling;             // sidebar just restored: its resize must not be persisted
    BOOL _focusExitPending;          // page left mid-animation: exit as soon as it ends
    BOOL _focusWasCollapsed;
    BOOL _focusEnteredFullScreen;    // we toggled full screen, so we toggle it back
    BOOL _focusSawWillNotification;  // the window answered our last toggle (will-enter / will-exit)
    NSUInteger _focusToggleSeq;
    __weak NSWindow *_focusWindow;

    // Hosted elements (instantiated on first visit, then kept alive)
    NSView *_hostContainer;
    NSViewController *_albumsVC;
    NSView *_albumsView;
    NSViewController *_bandcampVC;    // its own AlbumViewVanced, showing the Bandcamp purchases
    NSView *_bandcampView;
    NSViewController *_wishlistVC;    // a third AlbumViewVanced, showing the Bandcamp wishlist
    NSView *_wishlistView;
    NSViewController *_playlistVC;
    NSView *_playlistView;
    NSViewController *_visualizerVC;   // MilkVanced panel
    NSView *_visualizerView;

    // Artist page: header above the shared AlbumViewVanced, which gets the artist filter.
    SVArtistHeaderView *_artistHeader;
    NSString *_filteredArtist;        // artist currently applied to AlbumViewVanced (nil = none)
    NSString *_pendingArtistRestore;  // saved artist waiting for the library index to finish
    NSString *_pendingAlbumRestore;   // saved album key waiting for the library index to finish
    NSString *_pendingRemoteAlbum;    // saved album the library lacks: waits for the Bandcamp albums
    NSString *_remoteRestoreKey;      // album key restored at launch (may exist only on Bandcamp)
    NSDate *_remoteRestoreDeadline;   // end of the wait for the service, nil when not restoring
    NSUInteger _remoteRestoreToken;
    BOOL _userNavigated;
    BOOL _suppressPersist;            // restoring while the artist index is still building

    // Album page (own hosted view) and the AlbumViewVanced dictionaries for albums opened this session.
    SVAlbumPageViewController *_albumPage;
    NSView *_albumPageView;
    NSMutableDictionary<NSString *, NSDictionary *> *_albumInfo;

    // Playlist page (own hosted view); replaces the hosted SimPlaylist.
    SVPlaylistPageViewController *_playlistPage;
    NSView *_playlistPageView;
    BOOL _keepFocusOnPlaylistShow;   // activePlaylistDidChange: while the user types elsewhere
    BOOL _trackNavigationPending;    // PlayVanced bar click: ignore its playlist activation
    NSUInteger _trackNavigationToken;

    // Now Playing page. Created with the shell so it tracks the last played track from the
    // start; its view is embedded on first visit.
    SVNowPlayingViewController *_nowPlayingPage;
    NSView *_nowPlayingView;
    BOOL _nowPlayingVisible;
    BOOL _visualizerVisible;
    int _visualizerAvailable;   // -1 unknown, 0 no, 1 yes (MilkVanced registered)
    id _escapeMonitor;               // local key monitor, installed only while Now Playing is up

    shellcore::NavHistory _history;

    BOOL _layoutRestored;
    CGFloat _restoredForWidth;       // the panel width the sidebar width was last applied for
    int64_t _savedWidth;
    BOOL _savedCollapsed;
    BOOL _callbacksRetained;
}

- (instancetype)init {
    return [super initWithNibName:nil bundle:nil];
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    // Not abandonFocusMode: it forms weak references to self, which is fatal in dealloc. The view is
    // going away anyway; only the window needs putting back.
    NSWindow *fsWindow = _focusWindow;
    if (_focusMode && _focusEnteredFullScreen && (fsWindow.styleMask & NSWindowStyleMaskFullScreen))
        [fsWindow toggleFullScreen:nil];
    if (_escapeMonitor) [NSEvent removeMonitor:_escapeMonitor];
    // The shell is leaving the layout: PlayVanced hides its button.
    [[NSNotificationCenter defaultCenter] postNotificationName:kNowPlayingDidChangeNotification
                                                        object:nil userInfo:@{@"visible": @NO, @"available": @NO, @"fullScreen": @NO}];
    [[NSNotificationCenter defaultCenter] postNotificationName:kVisualizerDidChangeNotification
                                                        object:nil userInfo:@{@"visible": @NO, @"available": @NO}];
    if (_callbacksRetained) SVPlaylistCallbacksRelease();
}

#pragma mark View

- (void)loadView {
    SVShellRootView *root = [[SVShellRootView alloc] initWithFrame:NSMakeRect(0, 0, 900, 600)];
    root.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    __weak ShellVancedController *weakSelf = self;
    root.keyEquivalentHandler = ^BOOL(NSEvent *event) {
        return [weakSelf handleKeyEquivalent:event];
    };
    root.willLeaveWindow = ^{ [weakSelf abandonFocusMode]; };
    self.view = root;

    _savedWidth = shell_config::getInt(shell_config::kSidebarWidth, shell_config::kDefaultSidebarWidth);
    _savedWidth = std::clamp(_savedWidth, shell_config::kMinSidebarWidth, shell_config::kMaxSidebarWidth);
    _savedCollapsed = shell_config::getBool(shell_config::kSidebarCollapsed, false);

    _sidebar = [[ShellSidebarController alloc] init];
    _sidebar.delegate = self;
    _contentVC = [[NSViewController alloc] initWithNibName:nil bundle:nil];
    _contentVC.view = [self buildContentView];

    SVShellSplitView *splitView = [[SVShellSplitView alloc] initWithFrame:root.bounds];
    splitView.dividerDragged = ^{ [weakSelf saveSidebarWidth]; };
    splitView.vertical = YES;
    splitView.dividerStyle = NSSplitViewDividerStyleThin;

    _split = [[NSSplitViewController alloc] init];
    _split.splitView = splitView;

    _sidebarItem = [NSSplitViewItem splitViewItemWithViewController:_sidebar];
    _sidebarItem.canCollapse = YES;
    _sidebarItem.minimumThickness = shell_config::kMinSidebarWidth;
    _sidebarItem.maximumThickness = shell_config::kMaxSidebarWidth;
    _sidebarItem.holdingPriority = NSLayoutPriorityDefaultLow + 10;   // keeps its width when the window resizes
    NSSplitViewItem *contentItem = [NSSplitViewItem splitViewItemWithViewController:_contentVC];
    contentItem.minimumThickness = 320;

    [_split addSplitViewItem:_sidebarItem];
    [_split addSplitViewItem:contentItem];
    [self addChildViewController:_split];
    _split.view.frame = root.bounds;
    _split.view.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    [root addSubview:_split.view];

    NSNotificationCenter *nc = [NSNotificationCenter defaultCenter];
    [nc addObserver:self selector:@selector(splitViewDidResize:)
               name:NSSplitViewDidResizeSubviewsNotification object:splitView];
    [nc addObserver:self selector:@selector(playlistsDidChange:)
               name:SVPlaylistsDidChangeNotification object:nil];
    [nc addObserver:self selector:@selector(playlistRenamed:)
               name:SVPlaylistRenamedNotification object:nil];
    [nc addObserver:self selector:@selector(activePlaylistDidChange:)
               name:SVActivePlaylistDidChangeNotification object:nil];
    [nc addObserver:self selector:@selector(artistLibraryDidChange:)
               name:SVArtistLibraryDidChangeNotification object:nil];
    [nc addObserver:self selector:@selector(remoteAlbumsDidChange:)
               name:SVRemoteAlbumsDidChangeNotification object:nil];
    [nc addObserver:self selector:@selector(remoteAlbumsDidChange:)
               name:SVWishlistDidChangeNotification object:nil];
    [nc addObserver:self selector:@selector(toggleNowPlayingRequested:)
               name:kToggleNowPlayingNotification object:nil];
    [nc addObserver:self selector:@selector(toggleNowPlayingFullScreenRequested:)
               name:kToggleNowPlayingFullScreenNotification object:nil];
    [nc addObserver:self selector:@selector(navigateToTrackRequested:)
               name:@"fb2k.navigateToTrack" object:nil];
    [nc addObserver:self selector:@selector(nowPlayingQueried:)
               name:kNowPlayingQueryNotification object:nil];
    [nc addObserver:self selector:@selector(toggleVisualizerRequested:)
               name:kToggleVisualizerNotification object:nil];
    [nc addObserver:self selector:@selector(visualizerQueried:)
               name:kVisualizerQueryNotification object:nil];
    _visualizerAvailable = -1;
    _nowPlayingPage = [[SVNowPlayingViewController alloc] init];
    SVPlaylistCallbacksRetain();
    _callbacksRetained = YES;

    [self restoreLastDestination];
    // Announce the page to a PlayVanced that loaded first (later ones ask with the query).
    if (!_nowPlayingVisible) [self postNowPlayingState];
    [self postVisualizerState];
}

- (NSView *)buildContentView {
    NSView *content = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 680, 600)];

    // Navigation bar: [sidebar] [‹|›]  Title  subtitle
    NSVisualEffectView *bar = [[NSVisualEffectView alloc] initWithFrame:NSZeroRect];
    bar.material = NSVisualEffectMaterialSidebar;           // matches AlbumViewVanced's background
    bar.blendingMode = NSVisualEffectBlendingModeBehindWindow;
    bar.state = NSVisualEffectStateActive;
    bar.translatesAutoresizingMaskIntoConstraints = NO;

    _sidebarToggle = [NSButton buttonWithImage:[NSImage imageWithSystemSymbolName:@"sidebar.left"
                                                          accessibilityDescription:@"Toggle Sidebar"]
                                        target:self action:@selector(toggleSidebar:)];
    _sidebarToggle.bordered = NO;
    _sidebarToggle.symbolConfiguration = [NSImageSymbolConfiguration configurationWithPointSize:14 weight:NSFontWeightRegular];
    _sidebarToggle.contentTintColor = [NSColor secondaryLabelColor];
    _sidebarToggle.toolTip = @"Show or Hide Sidebar (⌃⌘S)";
    _sidebarToggle.translatesAutoresizingMaskIntoConstraints = NO;

    NSImage *backImg = [NSImage imageWithSystemSymbolName:@"chevron.left" accessibilityDescription:@"Back"];
    NSImage *fwdImg = [NSImage imageWithSystemSymbolName:@"chevron.right" accessibilityDescription:@"Forward"];
    _navButtons = [NSSegmentedControl segmentedControlWithImages:@[backImg, fwdImg]
                                                    trackingMode:NSSegmentSwitchTrackingMomentary
                                                          target:self action:@selector(navSegmentClicked:)];
    _navButtons.segmentStyle = NSSegmentStyleSeparated;
    [_navButtons setToolTip:@"Back (⌘[)" forSegment:0];
    [_navButtons setToolTip:@"Forward (⌘])" forSegment:1];
    [_navButtons setWidth:28 forSegment:0];
    [_navButtons setWidth:28 forSegment:1];
    _navButtons.translatesAutoresizingMaskIntoConstraints = NO;

    _titleLabel = [NSTextField labelWithString:@""];
    _titleLabel.font = [NSFont systemFontOfSize:15 weight:NSFontWeightSemibold];
    _titleLabel.textColor = [NSColor labelColor];
    _titleLabel.lineBreakMode = NSLineBreakByTruncatingTail;
    _titleLabel.translatesAutoresizingMaskIntoConstraints = NO;
    [_titleLabel setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow
                                          forOrientation:NSLayoutConstraintOrientationHorizontal];

    _subtitleLabel = [NSTextField labelWithString:@""];
    _subtitleLabel.font = [NSFont monospacedDigitSystemFontOfSize:12 weight:NSFontWeightRegular];
    _subtitleLabel.textColor = [NSColor secondaryLabelColor];
    _subtitleLabel.translatesAutoresizingMaskIntoConstraints = NO;
    [_subtitleLabel setContentCompressionResistancePriority:NSLayoutPriorityRequired
                                             forOrientation:NSLayoutConstraintOrientationHorizontal];

    SVHairlineView *hairline = [[SVHairlineView alloc] initWithFrame:NSZeroRect];
    hairline.translatesAutoresizingMaskIntoConstraints = NO;

    _hostContainer = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 680, 560)];
    _hostContainer.translatesAutoresizingMaskIntoConstraints = NO;

    _navBar = bar;
    _navHairline = hairline;
    _navBarHeight = [bar.heightAnchor constraintEqualToConstant:kNavBarHeight];
    _navHairlineHeight = [hairline.heightAnchor constraintEqualToConstant:1];

    [bar addSubview:_sidebarToggle];
    [bar addSubview:_navButtons];
    [bar addSubview:_titleLabel];
    [bar addSubview:_subtitleLabel];
    [content addSubview:_hostContainer];
    [content addSubview:bar];
    [content addSubview:hairline];

    [NSLayoutConstraint activateConstraints:@[
        [bar.topAnchor constraintEqualToAnchor:content.topAnchor],
        [bar.leadingAnchor constraintEqualToAnchor:content.leadingAnchor],
        [bar.trailingAnchor constraintEqualToAnchor:content.trailingAnchor],
        _navBarHeight,

        [_sidebarToggle.leadingAnchor constraintEqualToAnchor:bar.leadingAnchor constant:10],
        [_sidebarToggle.centerYAnchor constraintEqualToAnchor:bar.centerYAnchor],
        [_sidebarToggle.widthAnchor constraintEqualToConstant:24],
        [_sidebarToggle.heightAnchor constraintEqualToConstant:22],

        [_navButtons.leadingAnchor constraintEqualToAnchor:_sidebarToggle.trailingAnchor constant:8],
        [_navButtons.centerYAnchor constraintEqualToAnchor:bar.centerYAnchor],

        [_titleLabel.leadingAnchor constraintEqualToAnchor:_navButtons.trailingAnchor constant:14],
        [_titleLabel.centerYAnchor constraintEqualToAnchor:bar.centerYAnchor],
        [_subtitleLabel.leadingAnchor constraintEqualToAnchor:_titleLabel.trailingAnchor constant:8],
        [_subtitleLabel.firstBaselineAnchor constraintEqualToAnchor:_titleLabel.firstBaselineAnchor],
        [_subtitleLabel.trailingAnchor constraintLessThanOrEqualToAnchor:bar.trailingAnchor constant:-12],

        [hairline.topAnchor constraintEqualToAnchor:bar.bottomAnchor],
        [hairline.leadingAnchor constraintEqualToAnchor:content.leadingAnchor],
        [hairline.trailingAnchor constraintEqualToAnchor:content.trailingAnchor],
        _navHairlineHeight,

        [_hostContainer.topAnchor constraintEqualToAnchor:hairline.bottomAnchor],
        [_hostContainer.leadingAnchor constraintEqualToAnchor:content.leadingAnchor],
        [_hostContainer.trailingAnchor constraintEqualToAnchor:content.trailingAnchor],
        [_hostContainer.bottomAnchor constraintEqualToAnchor:content.bottomAnchor],
    ]];
    return content;
}

- (void)viewDidLayout {
    [super viewDidLayout];
    const CGFloat panelWidth = NSWidth(self.view.bounds);
    if (panelWidth <= 0 || panelWidth == _restoredForWidth) return;
    if (_focusMode || _focusTransition || _focusSettling) return;
    _restoredForWidth = panelWidth;
    // Applied again when the panel's width changes: the first layout can be too narrow for the saved width.
    if (!_sidebarItem.isCollapsed && fabs(NSWidth(_sidebar.view.frame) - (CGFloat)_savedWidth) > 0.5)
        [_split.splitView setPosition:(CGFloat)_savedWidth ofDividerAtIndex:0];
    if (_layoutRestored) return;
    if (_savedCollapsed) {
        [_split.view layoutSubtreeIfNeeded];   // hidden before its first layout, the sidebar would come back at its maximum width
        _sidebarItem.collapsed = YES;
    }
    _layoutRestored = YES;
}

#pragma mark Sidebar width / collapse persistence

- (void)splitViewDidResize:(NSNotification *)note {
    if (!_layoutRestored) return;
    if (_focusMode || _focusTransition || _focusSettling) return;   // focus mode must never reach the saved layout
    BOOL collapsed = _sidebarItem.isCollapsed;
    if (collapsed != _savedCollapsed) {
        _savedCollapsed = collapsed;
        shell_config::setBool(shell_config::kSidebarCollapsed, collapsed);
    }
}

// Only after a drag: while the window opens, AppKit resizes the sidebar too (briefly to its maximum width).
- (void)saveSidebarWidth {
    if (!_layoutRestored || _focusMode || _focusTransition || _focusSettling || _sidebarItem.isCollapsed) return;
    int64_t width = (int64_t)llround(NSWidth(_sidebar.view.frame));
    if (width < shell_config::kMinSidebarWidth || width > shell_config::kMaxSidebarWidth) return;
    if (width != _savedWidth) {
        _savedWidth = width;
        shell_config::setInt(shell_config::kSidebarWidth, width);
    }
}

- (void)toggleSidebar:(id)sender {
    if (_focusMode) { [self exitFocusModeForced:YES]; return; }
    _sidebarItem.animator.collapsed = !_sidebarItem.isCollapsed;
}

#pragma mark Hosting

- (NSView *)embedHosted:(NSViewController *)vc placeholder:(NSString *)text {
    NSView *view;
    if (vc) {
        [_contentVC addChildViewController:vc];
        view = vc.view;
    } else {
        view = SVMakePlaceholder(text);
    }
    view.frame = _hostContainer.bounds;
    view.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    view.hidden = YES;
    [_hostContainer addSubview:view];
    return view;
}

- (NSView *)albumsHostView {
    if (!_albumsView) {
        _albumsVC = SVInstantiateElement(kSVGuidAlbumViewVanced, @{});
        if (!_albumsVC) console::info("[ShellVanced] AlbumViewVanced not available");
        _albumsView = [self embedHosted:_albumsVC placeholder:@"Install AlbumViewVanced to use this section"];
        if (_albumsVC) {
            __weak ShellVancedController *weakSelf = self;
            SVSetOpenAlbumHandler(_albumsVC, ^(NSDictionary<NSString *, id> *album) {
                [weakSelf openAlbumFromGrid:album];
            });
        }
    }
    return _albumsView;
}

// The Bandcamp page: a second AlbumViewVanced that lists the purchases. Without the remote-source
// setter (an older AlbumViewVanced) it would show the library, so the placeholder stands in.
- (NSView *)bandcampHostView {
    if (!_bandcampView) {
        NSViewController *vc = SVInstantiateElement(kSVGuidAlbumViewVanced, @{});
        const BOOL capable = vc && [vc respondsToSelector:NSSelectorFromString(@"setRemoteSource:")];
        if (!capable) console::info("[ShellVanced] AlbumViewVanced with Bandcamp support not available");
        _bandcampVC = capable ? vc : nil;
        _bandcampView = [self embedHosted:_bandcampVC placeholder:@"Install AlbumViewVanced to use this section"];
        if (_bandcampVC) {
            ((void (*)(id, SEL, BOOL))objc_msgSend)(_bandcampVC, NSSelectorFromString(@"setRemoteSource:"), YES);
            __weak ShellVancedController *weakSelf = self;
            SVSetOpenAlbumHandler(_bandcampVC, ^(NSDictionary<NSString *, id> *album) {
                [weakSelf openAlbumFromBandcamp:album];
            });
        }
    }
    return _bandcampView;
}

// The Wishlist page: an AlbumViewVanced that lists the wishlist. Without -setWishlistSource: (an older
// AlbumViewVanced) it would show the library, so the placeholder stands in (the sidebar row is hidden then anyway).
- (NSView *)wishlistHostView {
    if (!_wishlistView) {
        NSViewController *vc = SVInstantiateElement(kSVGuidAlbumViewVanced, @{});
        const BOOL capable = vc && [vc respondsToSelector:NSSelectorFromString(@"setWishlistSource:")];
        if (!capable) console::info("[ShellVanced] AlbumViewVanced with wishlist support not available");
        _wishlistVC = capable ? vc : nil;
        _wishlistView = [self embedHosted:_wishlistVC placeholder:@"Install AlbumViewVanced to use this section"];
        if (_wishlistVC) {
            ((void (*)(id, SEL, BOOL))objc_msgSend)(_wishlistVC, NSSelectorFromString(@"setWishlistSource:"), YES);
            __weak ShellVancedController *weakSelf = self;
            SVSetOpenAlbumHandler(_wishlistVC, ^(NSDictionary<NSString *, id> *album) {
                [weakSelf openAlbumFromBandcamp:album];   // same cards, same paths rule
            });
        }
    }
    return _wishlistView;
}

- (SVAlbumPageViewController *)albumPage {
    if (!_albumPage) {
        _albumPage = [[SVAlbumPageViewController alloc] init];
        __weak ShellVancedController *weakSelf = self;
        _albumPage.onOpenArtist = ^(NSString *name) {
            [weakSelf navigateTo:Destination{DestKind::Artist, SVToStd(name)}];
        };
        _albumPage.onUnresolved = ^(NSString *key) {
            [weakSelf albumUnresolved:key];
        };
        _albumPageView = [self embedHosted:_albumPage placeholder:@""];
    }
    return _albumPage;
}

- (SVPlaylistPageViewController *)playlistPage {
    if (!_playlistPage) {
        _playlistPage = [[SVPlaylistPageViewController alloc] init];
        __weak ShellVancedController *weakSelf = self;
        _playlistPage.onOpenAlbum = ^(NSDictionary<NSString *, id> *info) {
            [weakSelf openAlbumFromGrid:info];
        };
        _playlistPage.onOpenArtist = ^(NSString *name) {
            if (name.length) [weakSelf navigateTo:Destination{DestKind::Artist, SVToStd(name)}];
        };
        _playlistPage.onRenameRequested = ^(NSString *name) {
            ShellVancedController *strongSelf = weakSelf;
            [strongSelf revealSidebarForPlaylistAction];
            [strongSelf->_sidebar beginRenamePlaylistNamed:name];
        };
        _playlistPage.onDeleteRequested = ^(NSString *name) {
            ShellVancedController *strongSelf = weakSelf;
            [strongSelf revealSidebarForPlaylistAction];
            [strongSelf->_sidebar confirmDeletePlaylistNamed:name];
        };
        _playlistPageView = [self embedHosted:_playlistPage placeholder:@""];
    }
    return _playlistPage;
}

- (NSView *)nowPlayingHostView {
    if (!_nowPlayingView) _nowPlayingView = [self embedHosted:_nowPlayingPage placeholder:@""];
    return _nowPlayingView;
}

- (NSView *)visualizerHostView {
    if (!_visualizerView) {
        _visualizerVC = SVInstantiateElement(kSVGuidMilkVanced, @{});
        if (!_visualizerVC) console::info("[ShellVanced] MilkVanced not available");
        _visualizerView = [self embedHosted:_visualizerVC placeholder:@"Install MilkVanced to use this section"];
    }
    return _visualizerView;
}

- (void)revealSidebarForPlaylistAction {
    [self exitFocusModeForced:YES];
    if (_sidebarItem.isCollapsed) _sidebarItem.collapsed = NO;
}

// Unused: the shell no longer hosts SimPlaylist (the native playlist page replaced it).
- (NSView *)playlistHostView {
    if (!_playlistView) {
        // Shell mode: SimPlaylist plays into Now Playing; always shows the active playlist.
        _playlistVC = SVInstantiateElement(kSVGuidSimPlaylist, @{@"vanced": @"1"});
        if (!_playlistVC) console::info("[ShellVanced] SimPlaylist not available");
        _playlistView = [self embedHosted:_playlistVC placeholder:@"Install SimPlaylist to use this section"];
    }
    return _playlistView;
}

- (void)showHostView:(NSView *)target {
    NSWindow *window = self.view.window;
    BOOL focusLost = NO;
    for (NSView *v in _hostContainer.subviews) {
        if (v == _artistHeader) continue;   // shown/hidden by -applyArtistPage:
        BOOL hide = (v != target);
        if (hide && !v.hidden) {
            // Don't leave keyboard focus inside a view that is about to hide.
            id fr = window.firstResponder;
            if ([fr isKindOfClass:[NSView class]] && [(NSView *)fr isDescendantOf:v]) focusLost = YES;
        }
        v.hidden = hide;
    }
    if (!focusLost) return;
    // Prefer the sidebar list, but not while the sidebar is collapsed (hidden).
    BOOL sidebarUsable = !_sidebarItem.isCollapsed && !_sidebar.tableView.isHiddenOrHasHiddenAncestor;
    if (sidebarUsable && [window makeFirstResponder:_sidebar.tableView]) return;
    NSView *focusTarget = SVFirstFocusableView(target);
    if (focusTarget && [window makeFirstResponder:focusTarget]) return;
    [window makeFirstResponder:nil];   // window itself, so keys never go to a hidden view
}

#pragma mark Artist page

- (void)playArtist:(NSString *)name shuffled:(BOOL)shuffled {
    if (name.length == 0) return;
    try {
        metadb_handle_list handles = [[SVArtistLibrary shared] handlesForArtist:name];
        if (handles.get_count() == 0) return;
        if (shuffled) {
            std::vector<t_size> order(handles.get_count());
            for (t_size i = 0; i < order.size(); i++) order[i] = i;
            for (t_size i = order.size(); i > 1; i--) std::swap(order[i - 1], order[arc4random_uniform((uint32_t)i)]);
            metadb_handle_list copy;
            for (t_size idx : order) copy.add_item(handles[idx]);
            handles = copy;
        }
        // Bare artist name: the Up Next popover adds "Next from: ".
        upnext::fb::playNow(handles, 0, name.UTF8String);   // only Now Playing changes
    } catch (...) {
        console::info("[ShellVanced] play artist failed");
    }
}

- (SVArtistHeaderView *)artistHeader {
    if (!_artistHeader) {
        _artistHeader = [[SVArtistHeaderView alloc] initWithFrame:NSMakeRect(0, 0, NSWidth(_hostContainer.bounds), kArtistHeaderHeight)];
        _artistHeader.autoresizingMask = NSViewWidthSizable | NSViewMinYMargin;   // pinned to the top
        _artistHeader.hidden = YES;
        __weak ShellVancedController *weakSelf = self;
        _artistHeader.onPlay = ^{
            ShellVancedController *s = weakSelf;
            if (s) [s playArtist:s->_artistHeader.artistName shuffled:NO];
        };
        _artistHeader.onShuffle = ^{
            ShellVancedController *s = weakSelf;
            if (s) [s playArtist:s->_artistHeader.artistName shuffled:YES];
        };
        [_hostContainer addSubview:_artistHeader];
    }
    return _artistHeader;
}

// Shows the artist header and filter for `name`, or clears both when nil. The
// AlbumViewVanced instance is shared with the Albums page, so every page switch
// goes through here and the filter is only touched when it actually changes.
- (void)applyArtistPage:(nullable NSString *)name {
    NSView *albums = _albumsView;
    id albumsVC = _albumsVC;
    BOOL filterable = albumsVC && [albumsVC respondsToSelector:@selector(setArtistFilter:)];

    if (name.length > 0) {
        SVArtistHeaderView *header = [self artistHeader];
        if (![header.artistName isEqualToString:name]) header.artistName = name;
        header.frame = NSMakeRect(0, NSHeight(_hostContainer.bounds) - kArtistHeaderHeight,
                                  NSWidth(_hostContainer.bounds), kArtistHeaderHeight);
        header.hidden = NO;
        albums.frame = NSMakeRect(0, 0, NSWidth(_hostContainer.bounds),
                                  MAX(0, NSHeight(_hostContainer.bounds) - kArtistHeaderHeight));
        if (filterable && ![_filteredArtist isEqualToString:name]) SVSetArtistFilter(albumsVC, name);
        _filteredArtist = [name copy];
        return;
    }

    if (!_filteredArtist && (!_artistHeader || _artistHeader.isHidden)) return;
    if (filterable) SVSetArtistFilter(albumsVC, nil);   // restores the search text
    _filteredArtist = nil;
    _artistHeader.hidden = YES;
    albums.frame = _hostContainer.bounds;
}

#pragma mark Album page

// A card of the Bandcamp or Wishlist page: the paths it carries are only the songs Bandcamp lists. When some are local files,
// the album page gets the key alone, finds the whole local album itself and adds the missing streamed songs.
- (void)openAlbumFromBandcamp:(NSDictionary<NSString *, id> *)album {
    NSArray *paths = [album[@"paths"] isKindOfClass:[NSArray class]] ? album[@"paths"] : nil;
    std::vector<std::string> list;
    for (id p in paths) if ([p isKindOfClass:[NSString class]]) list.push_back(SVToStd(p));
    if (shellcore::anyLocalPath(list)) {
        NSMutableDictionary *trimmed = [album mutableCopy];
        [trimmed removeObjectForKey:@"paths"];
        album = trimmed;
    }
    [self openAlbumFromGrid:album];
}

// A card was clicked in the hosted AlbumViewVanced.
- (void)openAlbumFromGrid:(NSDictionary<NSString *, id> *)album {
    [self openAlbumFromGrid:album trackPath:nil subsong:0];
}

/// trackPath: select that song (the playing one) instead of the first.
- (void)openAlbumFromGrid:(NSDictionary<NSString *, id> *)album trackPath:(NSString *)trackPath subsong:(t_uint32)subsong {
    NSString *avvKey = [album[@"key"] isKindOfClass:[NSString class]] ? album[@"key"] : nil;
    if (avvKey.length == 0) return;
    // Editions share AlbumViewVanced's key (artist + title); the card's year tells them apart.
    NSString *year = [album[@"year"] isKindOfClass:[NSString class]] ? album[@"year"] : @"";
    NSString *key = [NSString stringWithFormat:@"%@%s%@", avvKey, shellcore::kAlbumKeySeparator, year];
    if (!_albumInfo) _albumInfo = [NSMutableDictionary dictionary];
    if (_albumInfo.count >= 64) [_albumInfo removeAllObjects];   // small session cache
    _albumInfo[key] = [album copy];
    NSString *shownBefore = _albumPage.albumKey;
    [self navigateTo:Destination{DestKind::Album, SVToStd(key)}];
    // Keep the keyboard with the page (Return / Q work on the track list).
    if (trackPath.length) [_albumPage selectTrackWithPath:trackPath subsong:subsong];
    else if (![shownBefore isEqualToString:_albumPage.albumKey]) [_albumPage selectFirstTrack];
    [self.view.window makeFirstResponder:_albumPage.tableView];
}

// PlayVanced's bar: title -> the playing track's album page, artist -> its artist page.
// Anything unresolvable falls back to the Albums grid.
- (void)navigateToTrackRequested:(NSNotification *)note {
    if (!self.isViewLoaded || !self.view.window || self.view.isHiddenOrHasHiddenAncestor) return;
    NSString *path = [note.userInfo[@"path"] isKindOfClass:[NSString class]] ? note.userInfo[@"path"] : nil;
    if (path.length == 0) return;
    NSString *target = [note.userInfo[@"target"] isKindOfClass:[NSString class]] ? note.userInfo[@"target"] : @"album";
    t_uint32 subsong = [note.userInfo[@"subsong"] isKindOfClass:[NSNumber class]]
        ? (t_uint32)[note.userInfo[@"subsong"] unsignedIntValue] : 0;
    // PlayVanced activated the track's playlist just before posting; that activation's
    // (queued) activePlaylistDidChange: must not show the playlist over the album/artist page.
    _trackNavigationPending = YES;
    const NSUInteger token = ++_trackNavigationToken;
    __weak ShellVancedController *weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 3 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        [weakSelf endTrackNavigation:token];   // safety net if the album lookup never answers
    });

    metadb_handle_ptr h;
    try { h = metadb::get()->handle_create(path.UTF8String, subsong); } catch (...) {}
    if (h.is_empty()) {
        [self navigateTo:Destination{DestKind::Albums, ""}];
        [self endTrackNavigationSoon:token];
        return;
    }

    if ([target isEqualToString:@"artist"]) {
        NSString *artist = SVArtistTargetForTrack(h);
        if (artist.length) [self navigateTo:Destination{DestKind::Artist, SVToStd(artist)}];
        else [self navigateTo:Destination{DestKind::Albums, ""}];
        [self endTrackNavigationSoon:token];
        return;
    }
    SVResolveAlbumForTrack(h, metadb_handle_list(), ^(NSDictionary<NSString *, id> *info) {
        ShellVancedController *strongSelf = weakSelf;
        if (!strongSelf) return;
        NSString *title = [info[@"title"] isKindOfClass:[NSString class]] ? info[@"title"] : @"";
        if (title.length == 0) [strongSelf navigateTo:Destination{DestKind::Albums, ""}];
        else [strongSelf openAlbumFromGrid:info trackPath:path subsong:subsong];
        [strongSelf endTrackNavigationSoon:token];
    });
}

// After the page is shown: let the already-queued activation notification drain first.
- (void)endTrackNavigationSoon:(NSUInteger)token {
    __weak ShellVancedController *weakSelf = self;
    dispatch_async(dispatch_get_main_queue(), ^{ [weakSelf endTrackNavigation:token]; });
}

- (void)endTrackNavigation:(NSUInteger)token {
    if (token == _trackNavigationToken) _trackNavigationPending = NO;
}

// The album is gone from the library (retagged / removed) or never existed.
- (void)albumUnresolved:(NSString *)key {
    // Restored at launch, before the Bandcamp albums arrived: keep the saved page and look again when they do.
    if ([key isEqualToString:_remoteRestoreKey] && [self remoteRestoreWaiting]) {
        _pendingRemoteAlbum = key;
    }
    Destination d{DestKind::Album, SVToStd(key)};
    auto cur = _history.current();
    BOOL wasCurrent = cur && *cur == d;
    _history.remove(d);
    [_albumInfo removeObjectForKey:key];
    if (wasCurrent) {
        _history.push({DestKind::Albums, ""});
        [self showCurrent];
    } else {
        [self updateChrome];
    }
}

- (void)artistLibraryDidChange:(NSNotification *)note {
    NSArray<NSString *> *names = [SVArtistLibrary shared].artistNames;
    if (_pendingAlbumRestore && names.count > 0) {
        NSString *pending = _pendingAlbumRestore;
        _pendingAlbumRestore = nil;
        if (!_userNavigated) [self restoreNavigateTo:Destination{DestKind::Album, SVToStd(pending)}];
        return;
    }
    if (_filteredArtist && !_pendingArtistRestore) {
        auto cur = _history.current();
        if (names.count > 0 && ![[SVArtistLibrary shared] listedNameForArtist:_filteredArtist] &&
            !SVWishlistNameForArtist(_filteredArtist) && cur && cur->kind == DestKind::Artist) {
            // The artist vanished from a built index (and the wishlist does not know the name either).
            _history.remove(*cur);
            [self navigateTo:Destination{DestKind::Albums, ""}];
        } else {
            [_artistHeader refreshCounts];
            SVSetArtistFilter(_albumsVC, _filteredArtist);   // its songs may have changed
        }
        return;
    }
    if (!_pendingArtistRestore) return;
    if (names.count == 0) return;   // still empty (empty library or not built yet)
    NSString *pending = _pendingArtistRestore;
    NSString *listedPending = [[SVArtistLibrary shared] listedNameForArtist:pending];
    if (!_userNavigated && listedPending) {
        _pendingArtistRestore = nil;
        [self restoreNavigateTo:Destination{DestKind::Artist, SVToStd(listedPending)}];
        return;
    }
    // Not indexed (yet): a Bandcamp-only artist shows up once the service's albums have arrived.
    if ([self remoteRestoreWaiting]) return;
    _pendingArtistRestore = nil;
}

#pragma mark Restore waits for Bandcamp

- (BOOL)remoteRestoreWaiting {
    return _remoteRestoreDeadline &&
           shellcore::restoreWaitsForRemote(_userNavigated, SVRemoteAlbumsAvailable() || SVWishlistAvailable(),
                                            [_remoteRestoreDeadline timeIntervalSinceNow]);
}

// Starts the wait for the remote albums for a page restored at launch (only when the service exists).
- (void)beginRemoteRestoreWait {
    _remoteRestoreDeadline = [NSDate dateWithTimeIntervalSinceNow:kRemoteRestoreWait];
    const NSUInteger token = ++_remoteRestoreToken;
    __weak ShellVancedController *weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)((kRemoteRestoreWait + 0.1) * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [weakSelf endRemoteRestoreWait:token];
    });
}

- (void)endRemoteRestoreWait:(NSUInteger)token {
    if (token != _remoteRestoreToken) return;
    _remoteRestoreDeadline = nil;
    _remoteRestoreKey = nil;
    _pendingRemoteAlbum = nil;
    if (_pendingArtistRestore && [SVArtistLibrary shared].artistNames.count > 0) _pendingArtistRestore = nil;   // never showed up
}

// The service's albums or status changed. Only looks; it must never ask the service to refresh.
- (void)remoteAlbumsDidChange:(NSNotification *)note {
    // A saved artist or label page the library does not know: the wishlist may name it now.
    if (_pendingArtistRestore && !_userNavigated) {
        NSString *known = SVWishlistNameForArtist(_pendingArtistRestore);
        if (known) {
            _pendingArtistRestore = nil;
            [self restoreNavigateTo:Destination{DestKind::Artist, SVToStd(known)}];
            return;
        }
    }
    if (!_pendingRemoteAlbum) return;
    if (_userNavigated || !SVRemoteAlbumForKey(_pendingRemoteAlbum)) return;
    NSString *key = _pendingRemoteAlbum;
    _pendingRemoteAlbum = nil;
    [self restoreNavigateTo:Destination{DestKind::Album, SVToStd(key)}];
}

#pragma mark Navigation

- (void)restoreLastDestination {
    auto kind = shell_config::getInt(shell_config::kLastDestKind, (int64_t)DestKind::Albums);
    std::string name = shell_config::getString(shell_config::kLastDestName, "");
    Destination d{DestKind::Albums, ""};
    NSString *deferred = nil;
    NSString *deferredAlbum = nil;
    if (kind == (int64_t)DestKind::Bandcamp && SVRemoteAlbumsAvailable()) d = {DestKind::Bandcamp, ""};   // else Albums
    if (kind == (int64_t)DestKind::Wishlist && SVWishlistPageAvailable()) d = {DestKind::Wishlist, ""};
    const BOOL remoteService = SVRemoteAlbumsAvailable() || SVWishlistAvailable();
    _remoteRestoreKey = nil;
    _remoteRestoreDeadline = nil;
    if (kind == (int64_t)DestKind::Album && name.find(shellcore::kAlbumKeySeparator) != std::string::npos) {
        // Resolved by a library scan when the page opens; wait for the index like the artist restore does.
        if (remoteService) { _remoteRestoreKey = SVToNS(name); [self beginRemoteRestoreWait]; }   // may exist only on Bandcamp
        if ([SVArtistLibrary shared].artistNames.count > 0) d = {DestKind::Album, name};
        else deferredAlbum = SVToNS(name);
    }
    if (kind == (int64_t)DestKind::Playlist && SVFindPlaylistExact(name) != pfc_infinite) {
        d = {DestKind::Playlist, name};
    }
    if (kind == (int64_t)DestKind::Artist && !name.empty()) {
        NSString *artist = SVToNS(name);
        NSArray<NSString *> *names = [SVArtistLibrary shared].artistNames;
        NSString *listedArtist = [[SVArtistLibrary shared] listedNameForArtist:artist];
        NSString *wishlistArtist = listedArtist ? nil : SVWishlistNameForArtist(artist);   // known only from the wishlist
        if (listedArtist) {
            d = {DestKind::Artist, SVToStd(listedArtist)};
        } else if (wishlistArtist) {
            d = {DestKind::Artist, SVToStd(wishlistArtist)};
        } else if (names.count == 0) {
            // The artist index builds in the background: open Albums now and
            // jump to the artist when it arrives (unless the user navigates first).
            deferred = artist;
            if (remoteService) [self beginRemoteRestoreWait];
        } else if (remoteService) {
            // Maybe a Bandcamp-only artist: the index gets it once the service's albums have arrived.
            deferred = artist;
            [self beginRemoteRestoreWait];
        }
    }
    _suppressPersist = deferred != nil || deferredAlbum != nil;   // keep the saved destination until the index arrives
    NSString *waitKey = _remoteRestoreKey;   // navigateTo: below must not end the wait
    NSDate *waitUntil = _remoteRestoreDeadline;
    [self navigateTo:d];
    _suppressPersist = NO;
    _userNavigated = NO;   // restoring is not the user navigating
    _remoteRestoreKey = waitKey;
    _remoteRestoreDeadline = waitUntil;
    _pendingArtistRestore = deferred;      // after navigateTo:, which clears it
    _pendingAlbumRestore = deferredAlbum;
}

// Showing a saved destination is not the user navigating: the flag stays as it was.
- (void)restoreNavigateTo:(const Destination &)d {
    const BOOL wasUserNavigated = _userNavigated;
    [self navigateTo:d];
    _userNavigated = wasUserNavigated;
}

- (void)navigateTo:(const Destination &)d {
    _userNavigated = YES;
    _pendingArtistRestore = nil;
    _pendingAlbumRestore = nil;
    _pendingRemoteAlbum = nil;
    _history.push(d);
    [self showCurrent];
}

- (void)goBack {
    if (_history.back()) [self showCurrent];
}

- (void)goForward {
    if (_history.forward()) [self showCurrent];
}

- (void)showCurrent {
    if (!_history.current()) _history.push({DestKind::Albums, ""});
    const Destination d = *_history.current();
    if (d.kind != DestKind::Album) [_albumPage stopLoading];   // stale scans bail early

    switch (d.kind) {
        case DestKind::Playlist: {
            t_size idx = SVFindPlaylistExact(d.name);
            if (idx == pfc_infinite) {
                _history.remove(d);
                _history.push({DestKind::Albums, ""});
                [self showCurrent];
                return;
            }
            // The one place the shell changes foobar's active playlist: the
            // hosted SimPlaylist always shows the active one.
            try {
                auto pm = playlist_manager::get();
                if (pm->get_active_playlist() != idx) pm->set_active_playlist(idx);
            } catch (...) {}
            [self applyArtistPage:nil];
            SVPlaylistPageViewController *page = [self playlistPage];
            [page showPlaylistNamed:SVToNS(d.name)];
            // Sampled before showHostView:, whose focus rescue may move focus into the sidebar.
            NSResponder *fr = self.view.window.firstResponder;
            BOOL inSidebar = [fr isKindOfClass:[NSView class]] &&
                [(NSView *)fr isDescendantOf:_sidebar.view];
            [self showHostView:_playlistPageView];
            // Keep the keyboard with the page after user navigation, unless the user is
            // typing elsewhere or driving the sidebar list with the keyboard.
            if (_userNavigated && !_keepFocusOnPlaylistShow && self.view.window) {
                if (!inSidebar) [self.view.window makeFirstResponder:page.tableView];
            }
            break;
        }
        case DestKind::Artist: {
            NSArray<NSString *> *names = [SVArtistLibrary shared].artistNames;
            NSString *artist = SVToNS(d.name);
            NSString *listed = [[SVArtistLibrary shared] listedNameForArtist:artist];   // any spelling
            // A name with no music in the library (an artist or a label) still has a page when the wishlist names it.
            NSString *wishlistName = listed ? nil : SVWishlistNameForArtist(artist);
            if (listed) artist = listed;
            else if (wishlistName) artist = wishlistName;
            if (names.count > 0 && !listed && !wishlistName) {
                // The artist is no longer in the library (index is built: it isn't just loading).
                _history.remove(d);
                _history.push({DestKind::Albums, ""});
                [self showCurrent];
                return;
            }
            [self showHostView:[self albumsHostView]];
            [self applyArtistPage:artist];
            break;
        }
        case DestKind::Album: {
            SVAlbumPageViewController *page = [self albumPage];
            [self showHostView:_albumPageView];
            // Leave the artist filter alone: Back returns to the artist page as it was.
            _artistHeader.hidden = YES;
            NSString *key = SVToNS(d.name);
            [page showAlbumKey:key info:_albumInfo[key]];
            break;
        }
        case DestKind::Albums:
            [self showHostView:[self albumsHostView]];
            [self applyArtistPage:nil];
            break;
        case DestKind::Bandcamp: {
            if (!SVRemoteAlbumsAvailable()) {   // the component went away (history entry from this session, or a saved page)
                _history.remove(d);
                _history.push({DestKind::Albums, ""});
                [self showCurrent];
                return;
            }
            [self showHostView:[self bandcampHostView]];
            [self applyArtistPage:nil];
            _artistHeader.hidden = YES;
            SVRemoteRefreshIfStale();   // every time the page opens (never from the change notification)
            break;
        }
        case DestKind::Wishlist: {
            if (!SVWishlistPageAvailable()) {   // service or grid support gone (history entry from this session, or a saved page)
                _history.remove(d);
                _history.push({DestKind::Albums, ""});
                [self showCurrent];
                return;
            }
            [self showHostView:[self wishlistHostView]];
            [self applyArtistPage:nil];
            _artistHeader.hidden = YES;
            SVWishlistRefreshIfStale();   // every time the page opens (never from the change notification)
            break;
        }
        case DestKind::NowPlaying:
            [self showHostView:[self nowPlayingHostView]];
            [self applyArtistPage:nil];
            _artistHeader.hidden = YES;
            break;
        case DestKind::Visualizer: {
            NSView *host = [self visualizerHostView];
            [self showHostView:host];
            [self applyArtistPage:nil];
            _artistHeader.hidden = YES;
            // Keyboard to the visualizer so its preset keys (arrows, R, L) work right away.
            NSWindow *window = self.view.window;
            NSView *focusTarget = SVFirstFocusableView(host);
            if (window && focusTarget) [window makeFirstResponder:focusTarget];
            break;
        }
    }

    [self updateChrome];
    [_sidebar reflectDestination:d];
    [self persistDestination:d];
    [self setNowPlayingVisible:d.kind == DestKind::NowPlaying];
    [self setVisualizerVisible:d.kind == DestKind::Visualizer];
}

- (void)updateChrome {
    auto cur = _history.current();
    Destination d = cur ? *cur : Destination{DestKind::Albums, ""};
    NSString *title = @"Albums";
    NSString *subtitle = @"";
    if (d.kind == DestKind::Album) title = SVToNS(shellcore::albumKeyTitle(d.name));
    else if (d.kind == DestKind::NowPlaying) title = @"Now Playing";   // the album name is on the page itself
    else if (d.kind == DestKind::Visualizer) title = @"Visualizer";
    else if (d.kind == DestKind::Bandcamp) title = @"Bandcamp";
    else if (d.kind == DestKind::Wishlist) title = @"Wishlist";
    else if (d.kind != DestKind::Albums) title = SVToNS(d.name);
    if (d.kind == DestKind::Playlist) {
        t_size idx = SVFindPlaylistExact(d.name);
        if (idx != pfc_infinite) {
            t_size n = SVPlaylistItemCount(idx);
            NSString *count = [NSNumberFormatter localizedStringFromNumber:@(n) numberStyle:NSNumberFormatterDecimalStyle];
            subtitle = [NSString stringWithFormat:@"%@ %@", count, n == 1 ? @"track" : @"tracks"];
        }
    }
    _titleLabel.stringValue = title;
    _subtitleLabel.stringValue = subtitle;
    [_navButtons setEnabled:_history.canGoBack() forSegment:0];
    [_navButtons setEnabled:_history.canGoForward() forSegment:1];
}

- (void)persistDestination:(const Destination &)d {
    if (_suppressPersist || _pendingArtistRestore || _pendingAlbumRestore || _pendingRemoteAlbum) return;
    if (d.kind == DestKind::NowPlaying || d.kind == DestKind::Visualizer) return;   // launch never reopens these pages
    shell_config::setInt(shell_config::kLastDestKind, (int64_t)d.kind);
    shell_config::setString(shell_config::kLastDestName, d.name.c_str());
}

- (void)navSegmentClicked:(NSSegmentedControl *)sender {
    if (sender.selectedSegment == 0) [self goBack];
    else if (sender.selectedSegment == 1) [self goForward];
}

#pragma mark Now Playing

- (void)toggleNowPlayingRequested:(NSNotification *)note {
    auto cur = _history.current();
    if (cur && cur->kind == DestKind::NowPlaying) [self closeNowPlaying];
    else [self navigateTo:Destination{DestKind::NowPlaying, ""}];
}

// Back to where the user came from; Albums when Now Playing is the only entry.
- (void)closeNowPlaying {
    if (_history.canGoBack()) [self goBack];
    else [self navigateTo:Destination{DestKind::Albums, ""}];
}

- (void)setNowPlayingVisible:(BOOL)visible {
    if (visible == _nowPlayingVisible) return;
    _nowPlayingVisible = visible;
    if (!visible) [self exitFocusModeForced:YES];
    [_nowPlayingPage setShown:visible];
    if (visible && !_escapeMonitor) {
        // Esc has no key equivalent path through the root view, so watch key-downs while the page is up.
        __weak ShellVancedController *weakSelf = self;
        _escapeMonitor = [NSEvent addLocalMonitorForEventsMatchingMask:NSEventMaskKeyDown handler:^NSEvent *(NSEvent *event) {
            return [weakSelf handleNowPlayingEscape:event] ? nil : event;
        }];
    } else if (!visible && _escapeMonitor) {
        [NSEvent removeMonitor:_escapeMonitor];
        _escapeMonitor = nil;
    }
    [self postNowPlayingState];
}

#pragma mark Visualizer

- (void)setVisualizerVisible:(BOOL)visible {
    if (visible == _visualizerVisible) return;
    _visualizerVisible = visible;
    [self postVisualizerState];
}

- (void)postVisualizerState {
    if (_visualizerAvailable < 0) _visualizerAvailable = SVElementAvailable(kSVGuidMilkVanced) ? 1 : 0;
    [[NSNotificationCenter defaultCenter] postNotificationName:kVisualizerDidChangeNotification
                                                        object:nil userInfo:@{@"visible": @(_visualizerVisible),
                                                                    @"available": @(_visualizerAvailable == 1)}];
}

- (void)visualizerQueried:(NSNotification *)note {
    if (!self.isViewLoaded) return;
    [self postVisualizerState];
}

// PlayVanced's bar button.
- (void)toggleVisualizerRequested:(NSNotification *)note {
    [self toggleVisualizer];
}

// ⌥⌘V, like the Now Playing button: open the page, or leave it when it is current.
- (void)toggleVisualizer {
    auto cur = _history.current();
    if (cur && cur->kind == DestKind::Visualizer) {
        if (_history.canGoBack()) [self goBack];
        else [self navigateTo:Destination{DestKind::Albums, ""}];
    } else {
        [self navigateTo:Destination{DestKind::Visualizer, ""}];
    }
}

#pragma mark Now Playing focus mode

// PlayVanced's bar button. Opens Now Playing when needed; ignored mid-transition.
- (void)toggleNowPlayingFullScreenRequested:(NSNotification *)note {
    if (self.view.isHiddenOrHasHiddenAncestor || !self.view.window) return;
    if (_focusMode) { [self exitFocusModeForced:NO]; return; }
    if (_focusTransition) return;
    auto cur = _history.current();
    if (!(cur && cur->kind == DestKind::NowPlaying)) [self navigateTo:Destination{DestKind::NowPlaying, ""}];
    if (!_nowPlayingVisible) return;   // navigation did not land (showCurrent runs synchronously)
    [self enterFocusMode];
}

- (void)setNavChromeHidden:(BOOL)hidden {
    _navBar.hidden = hidden;
    _navHairline.hidden = hidden;
    _navBarHeight.constant = hidden ? 0 : kNavBarHeight;
    _navHairlineHeight.constant = hidden ? 0 : 1;
}

- (void)observeFullScreenOfWindow:(NSWindow *)window {
    if (_focusWindow == window) return;
    NSNotificationCenter *nc = [NSNotificationCenter defaultCenter];
    if (_focusWindow) {
        for (NSNotificationName n in @[NSWindowWillEnterFullScreenNotification, NSWindowDidEnterFullScreenNotification,
                                       NSWindowWillExitFullScreenNotification, NSWindowDidExitFullScreenNotification])
            [nc removeObserver:self name:n object:_focusWindow];
    }
    _focusWindow = window;
    [nc addObserver:self selector:@selector(windowWillEnterFullScreen:) name:NSWindowWillEnterFullScreenNotification object:window];
    [nc addObserver:self selector:@selector(windowDidEnterFullScreen:) name:NSWindowDidEnterFullScreenNotification object:window];
    [nc addObserver:self selector:@selector(windowWillExitFullScreen:) name:NSWindowWillExitFullScreenNotification object:window];
    [nc addObserver:self selector:@selector(windowDidExitFullScreen:) name:NSWindowDidExitFullScreenNotification object:window];
}

- (void)enterFocusMode {
    NSWindow *window = self.view.window;
    if (_focusMode || _focusTransition || !_nowPlayingVisible || !window) return;
    [self observeFullScreenOfWindow:window];
    _focusMode = YES;
    _focusExitPending = NO;
    _focusWasCollapsed = _sidebarItem.isCollapsed;
    _focusEnteredFullScreen = !(window.styleMask & NSWindowStyleMaskFullScreen);
    _sidebarItem.collapsed = YES;
    [self setNavChromeHidden:YES];
    [self postNowPlayingState];
    if (_focusEnteredFullScreen) [self toggleFullScreenOfWindow:window];   // transition cleared by didEnter
}

// Our toggleFullScreen: with a watchdog: a window that refuses sends no will-enter/exit, and without
// one the transition flag would never clear (button and Esc ignored for good).
- (void)toggleFullScreenOfWindow:(NSWindow *)window {
    NSUInteger seq = ++_focusToggleSeq;
    _focusSawWillNotification = NO;
    _focusTransition = YES;
    [window toggleFullScreen:nil];
    __weak ShellVancedController *weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        ShellVancedController *s = weakSelf;
        if (!s || seq != s->_focusToggleSeq || !s->_focusTransition || s->_focusSawWillNotification) return;
        s->_focusTransition = NO;   // refused: no animation is coming
        if (s->_focusMode) {
            s->_focusEnteredFullScreen = NO;   // focus mode stays, without full screen
            if (s->_focusExitPending) [s endFocusModeLeavingFullScreen:NO];
        } else {
            [s settleFocus];
        }
    });
}

// force: leaving the page / tearing down, which must not be lost to an animation in flight.
- (void)exitFocusModeForced:(BOOL)force {
    if (!_focusMode) return;
    if (_focusTransition) {
        if (force) _focusExitPending = YES;
        return;
    }
    [self endFocusModeLeavingFullScreen:YES];
}

// Puts back the sidebar, the top strip and (if we entered it) the window state.
- (void)endFocusModeLeavingFullScreen:(BOOL)leave {
    if (!_focusMode) return;
    _focusMode = NO;
    _focusExitPending = NO;
    _focusSettling = YES;
    _sidebarItem.collapsed = _focusWasCollapsed;
    [self setNavChromeHidden:NO];
    [self postNowPlayingState];
    NSWindow *window = _focusWindow;
    BOOL toggleBack = leave && _focusEnteredFullScreen && window && (window.styleMask & NSWindowStyleMaskFullScreen);
    _focusEnteredFullScreen = NO;
    if (toggleBack) {
        [self toggleFullScreenOfWindow:window];   // transition and settle flag cleared by didExit
    } else if (!_focusTransition) {
        [self settleFocus];
    }
}

- (void)settleFocus {
    __weak ShellVancedController *weakSelf = self;   // may run from dealloc: never retain self
    dispatch_async(dispatch_get_main_queue(), ^{ ShellVancedController *s = weakSelf; if (s) s->_focusSettling = NO; });
}

// The shell is leaving the window / going away: restore everything without animation guards.
- (void)abandonFocusMode {
    if (!_focusMode) return;
    _focusTransition = NO;
    [self endFocusModeLeavingFullScreen:YES];
}

- (void)windowWillEnterFullScreen:(NSNotification *)note { _focusTransition = YES; _focusSawWillNotification = YES; }

- (void)windowDidEnterFullScreen:(NSNotification *)note {
    _focusTransition = NO;
    if (_focusMode && _focusExitPending) [self endFocusModeLeavingFullScreen:YES];
}

- (void)windowWillExitFullScreen:(NSNotification *)note {
    _focusTransition = YES;
    _focusSawWillNotification = YES;
    // The user left full screen (green button, menu, ⌃⌘F): restore, no second toggle.
    if (_focusMode) {
        _focusEnteredFullScreen = NO;
        [self endFocusModeLeavingFullScreen:NO];
    }
}

- (void)windowDidExitFullScreen:(NSNotification *)note {
    _focusTransition = NO;
    [self settleFocus];
}

- (void)postNowPlayingState {
    [[NSNotificationCenter defaultCenter] postNotificationName:kNowPlayingDidChangeNotification
                                                        object:nil userInfo:@{@"visible": @(_nowPlayingVisible), @"available": @YES,
                                                                    @"fullScreen": @(_focusMode)}];
}

- (void)nowPlayingQueried:(NSNotification *)note {
    if (!self.isViewLoaded) return;   // not in the layout yet; loadView announces itself
    [self postNowPlayingState];
}

- (BOOL)handleNowPlayingEscape:(NSEvent *)event {
    if (event.keyCode != kKeyCodeEscape || !_nowPlayingVisible || self.view.isHiddenOrHasHiddenAncestor) return NO;
    NSWindow *window = self.view.window;
    if (!window || event.window != window || !window.isKeyWindow || window.attachedSheet) return NO;
    NSEventModifierFlags mods = event.modifierFlags & (NSEventModifierFlagCommand | NSEventModifierFlagOption |
                                                      NSEventModifierFlagControl | NSEventModifierFlagShift);
    if (mods != 0) return NO;
    NSResponder *fr = window.firstResponder;
    BOOL typing = [fr isKindOfClass:[NSTextView class]] &&
        (((NSTextView *)fr).isFieldEditor || ((NSTextView *)fr).isEditable);
    if (typing) return NO;   // Esc belongs to the field (sidebar filter, rename)
    if (_focusMode) {
        [self exitFocusModeForced:NO];   // first Esc leaves focus mode (ignored mid-animation); the next closes the page
        return YES;
    }
    [self closeNowPlaying];
    return YES;
}

#pragma mark ShellSidebarDelegate

- (void)sidebar:(ShellSidebarController *)sidebar didChooseDestination:(const Destination &)destination {
    [self navigateTo:destination];
}

#pragma mark Playlist changes

- (void)playlistsDidChange:(NSNotification *)note {
    [_sidebar reloadPlaylists];

    auto missing = [](const Destination &e) {
        return e.kind == DestKind::Playlist && SVFindPlaylistExact(e.name) == pfc_infinite;
    };
    auto cur = _history.current();
    BOOL currentGone = cur && missing(*cur);
    _history.removeIf(missing);
    if (currentGone) {
        [self navigateTo:Destination{DestKind::Albums, ""}];
    } else {
        [self updateChrome];
    }
}

- (void)playlistRenamed:(NSNotification *)note {
    NSString *oldName = note.userInfo[@"old"];
    NSString *newName = note.userInfo[@"new"];
    if (oldName.length == 0 || newName.length == 0) return;
    _history.renamePlaylist(SVToStd(oldName), SVToStd(newName));
    // Keep the "playing from" label (and its indicator) on the renamed playlist.
    try {
        if (strcmp(upnext::fb::getSourceLabel().c_str(), oldName.UTF8String) == 0)
            upnext::fb::setSourceLabel(newName.UTF8String);
    } catch (...) {}
    if (auto cur = _history.current()) {
        [_sidebar reflectDestination:*cur];
        [self persistDestination:*cur];
    }
    [self updateChrome];
}

// Keeps the page in sync when something else activates another playlist.
- (void)activePlaylistDidChange:(NSNotification *)note {
    if (_trackNavigationPending) return;   // PlayVanced bar click is opening an album/artist page
    auto cur = _history.current();
    if (!cur || cur->kind != DestKind::Playlist) return;
    // A deleted page is handled by playlistsDidChange: (back to Albums).
    if (SVFindPlaylistExact(cur->name) == pfc_infinite) return;
    t_size active = pfc_infinite;
    try { active = playlist_manager::get()->get_active_playlist(); } catch (...) {}
    std::string name = SVPlaylistName(active);
    if (name.empty() || name == cur->name || name == shellcore::kNowPlayingPlaylistName) return;
    NSResponder *fr = self.view.window.firstResponder;
    _keepFocusOnPlaylistShow = [fr isKindOfClass:[NSTextView class]] &&
        (((NSTextView *)fr).isFieldEditor || ((NSTextView *)fr).isEditable);
    [self navigateTo:Destination{DestKind::Playlist, name}];
    _keepFocusOnPlaylistShow = NO;
}

#pragma mark Keyboard shortcuts

- (BOOL)handleKeyEquivalent:(NSEvent *)event {
    if (event.type != NSEventTypeKeyDown || !self.view.window.isKeyWindow) return NO;
    NSEventModifierFlags mods = event.modifierFlags & (NSEventModifierFlagCommand | NSEventModifierFlagOption |
                                                      NSEventModifierFlagControl | NSEventModifierFlagShift);
    NSString *key = event.charactersIgnoringModifiers.lowercaseString;
    if (key.length != 1) return NO;

    // ⌘[ ⌘] ⌘N ⌘1 ⌘2 ⌘3 belong to the text field being edited (rename, search, ...).
    BOOL typing = SVWindowIsTyping(self.view.window);

    if (mods == NSEventModifierFlagCommand) {
        if ([key isEqualToString:@"f"] || [key isEqualToString:@"l"]) {
            auto cur = _history.current();
            if (cur && cur->kind == DestKind::Playlist) [[self playlistPage] focusFilter];
            else [self focusSearch];
            return YES;          // a deliberate no-op on artist / album pages
        }
        if (typing && ![key isEqualToString:@"f"] && ![key isEqualToString:@"l"]) return NO;
        if ([key isEqualToString:@"["]) { [self goBack]; return YES; }
        if ([key isEqualToString:@"]"]) { [self goForward]; return YES; }
        if ([key isEqualToString:@"1"]) { [self navigateTo:Destination{DestKind::Albums, ""}]; return YES; }
        if ([key isEqualToString:@"2"] && SVRemoteAlbumsAvailable()) {   // without Bandcamp the key is left alone
            [self navigateTo:Destination{DestKind::Bandcamp, ""}];
            return YES;
        }
        if ([key isEqualToString:@"3"] && SVWishlistPageAvailable()) {   // likewise without the wishlist row
            [self navigateTo:Destination{DestKind::Wishlist, ""}];
            return YES;
        }
        if ([key isEqualToString:@"n"]) {
            [self exitFocusModeForced:YES];
            if (_sidebarItem.isCollapsed) _sidebarItem.collapsed = NO;
            [_sidebar createPlaylistAndBeginRename];
            return YES;
        }
    } else if (mods == (NSEventModifierFlagCommand | NSEventModifierFlagShift) && [key isEqualToString:@"f"]) {
        // ⌘⇧F: "Search in Your Library" (sidebar), from any page; ⌘F stays page-local.
        if (_focusMode) {
            if (_focusTransition) return YES;   // mid-animation: ignore
            [self exitFocusModeForced:NO];
        }
        if (_sidebarItem.isCollapsed) _sidebarItem.collapsed = NO;
        [_sidebar focusLibrarySearch];
        return YES;
    } else if (mods == (NSEventModifierFlagCommand | NSEventModifierFlagOption) && [key isEqualToString:@"v"]) {
        if (typing) return NO;   // leave ⌥⌘V to the field being edited
        [self toggleVisualizer];
        return YES;
    } else if (mods == (NSEventModifierFlagCommand | NSEventModifierFlagOption | NSEventModifierFlagShift) &&
               [key isEqualToString:@"v"]) {
        if (typing) return NO;
        // ⇧⌥⌘V: MilkVanced toggles its standalone visualizer window.
        [[NSNotificationCenter defaultCenter] postNotificationName:@"fb2k.toggleVisualizerWindow" object:nil];
        return YES;
    } else if (mods == (NSEventModifierFlagCommand | NSEventModifierFlagControl) && [key isEqualToString:@"s"]) {
        [self toggleSidebar:nil];
        return YES;
    }
    return NO;
}

- (void)focusSearch {
    auto cur = _history.current();
    if (!cur) return;
    NSView *page = cur->kind == DestKind::Albums ? _albumsView
                 : (cur->kind == DestKind::Bandcamp ? _bandcampView : (cur->kind == DestKind::Wishlist ? _wishlistView : nil));
    if (!page) return;
    NSSearchField *field = SVFirstVisibleSearchField(page);
    if (!field) return;
    [self.view.window makeFirstResponder:field];
    [field selectText:nil];
}

@end
