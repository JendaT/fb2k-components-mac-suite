//
//  MVVisualizerView.mm
//  foo_jl_milkvanced_mac
//
//  Threading:
//  - Main thread: AppKit, foobar2000 services, config, preset scanning results,
//    preset loads (under the CGL lock with the context current), render-gate inputs.
//  - CVDisplayLink thread: a clock only. It evaluates the render gate from the snapshot
//    + feed atomics and posts one coalesced main-thread display request. No GL work.
//  - Drawing happens in -drawRect:, which the view's NSOpenGLLayer calls on the main
//    thread inside its own draw pass and then presents (no CGLFlushDrawable here).
//

#import "MVVisualizerView.h"
#import "../Integration/MVAudioFeed.h"
#import "../Integration/MVConfig.h"
#import <QuartzCore/QuartzCore.h>
#import <OpenGL/OpenGL.h>
#import <OpenGL/gl3.h>
#include "../fb2k_sdk.h"
#include "../Core/PresetCycleCore.h"
#include "../Core/RenderGateCore.h"

#include <projectM-4/audio.h>
#include <projectM-4/callbacks.h>
#include <projectM-4/core.h>
#include <projectM-4/parameters.h>
#include <projectM-4/render_opengl.h>

#include <mach/mach_time.h>
#include <memory>
#include <mutex>

#pragma clang diagnostic ignored "-Wdeprecated-declarations"   // NSOpenGL* / CGL are deprecated but required here

namespace {

const double kSoftCutSeconds = 2.7;
const double kPresetDurationSeconds = 1.0e6;   // auto-advance is driven by PresetCycle, not projectM
const double kNameShowSeconds = 2.0;
const double kNameFadeSeconds = 0.3;
const double kHousekeepingInterval = 0.5;
const size_t kSilenceFrames = 735;             // 1/60 s at 44.1 kHz
const double kFrameIntervalSeconds = 1.0 / 60.0; // display requests capped at ~60 Hz on faster displays
const double kFrameToleranceSeconds = 0.002;     // tick jitter allowance, so 60 Hz never halves

NSHashTable<MVVisualizerView *> *g_liveViews = nil;   // weak; for on_quit

// Render-gate inputs owned by the view (playback state comes from the feed's atomics).
struct ViewInputs {
    bool hasWindow = false, viewHidden = false, windowMiniaturized = false, windowOccluded = false,
         isActiveRenderer = false;
};

// Display link user data. The callback holds `lock` for the whole frame; teardown
// clears `view` under the same lock, so no frame runs after teardown.
struct LinkContext {
    std::mutex lock;
    __unsafe_unretained MVVisualizerView *view = nil;
};

// Locks ctx, makes it current, and restores the previous current context on exit.
struct ScopedCGL {
    CGLContextObj ctx, prev;
    explicit ScopedCGL(CGLContextObj c) : ctx(c), prev(CGLGetCurrentContext()) {
        CGLLockContext(ctx);
        CGLSetCurrentContext(ctx);
    }
    ~ScopedCGL() {
        CGLSetCurrentContext(prev);
        CGLUnlockContext(ctx);
    }
    ScopedCGL(const ScopedCGL &) = delete;
    ScopedCGL &operator=(const ScopedCGL &) = delete;
};

NSAttributedString *shadowedString(NSString *text, NSFont *font, NSTextAlignment alignment) {
    NSShadow *shadow = [[NSShadow alloc] init];
    shadow.shadowColor = [NSColor colorWithWhite:0 alpha:0.8];
    shadow.shadowBlurRadius = 3;
    shadow.shadowOffset = NSMakeSize(0, -1);
    NSMutableParagraphStyle *para = [[NSMutableParagraphStyle alloc] init];
    para.alignment = alignment;
    return [[NSAttributedString alloc] initWithString:text ?: @"" attributes:@{
        NSFontAttributeName: font,
        NSForegroundColorAttributeName: [NSColor whiteColor],
        NSShadowAttributeName: shadow,
        NSParagraphStyleAttributeName: para,
    }];
}

// TEMPORARY render diagnostics (main thread only). Every call site is bounded by a
// per-view counter; a process-wide cap of 400 lines is the safety net.
int g_mvDiagNextId = 0;
void mvDiagV(int viewId, NSString *line) {
    static int total = 0;
    if (++total > 400 || g_mvShutDown.load()) return;
    FB2K_console_formatter() << "[MilkVanced diag] v" << viewId << " " << (line.UTF8String ?: "");
}

const char *mvStateName(milk::RenderState s) {
    switch (s) {
        case milk::RenderState::Off: return "Off";
        case milk::RenderState::Render: return "Render";
        case milk::RenderState::Settle: return "Settle";
        case milk::RenderState::Frozen: return "Frozen";
    }
    return "?";
}

} // namespace

@interface MVVisualizerView ()
- (void)mv_tickFromDisplayLink:(uint64_t)hostTime;
- (void)mv_shutdown;
- (void)mv_presetFailed:(const char *)file message:(const char *)message;
@end

static CVReturn MVDisplayLinkCallback(CVDisplayLinkRef, const CVTimeStamp *, const CVTimeStamp *outputTime,
                                      CVOptionFlags, CVOptionFlags *, void *userData) {
    LinkContext *ctx = static_cast<LinkContext *>(userData);
    std::lock_guard<std::mutex> g(ctx->lock);
    if (!ctx->view || g_mvShutDown.load()) return kCVReturnSuccess;
    @autoreleasepool {
        [ctx->view mv_tickFromDisplayLink:(outputTime ? outputTime->hostTime : mach_absolute_time())];
    }
    return kCVReturnSuccess;
}

static void MVPresetSwitchFailed(const char *file, const char *message, void *userData) {
    [(__bridge MVVisualizerView *)userData mv_presetFailed:file message:message];
}

@implementation MVVisualizerView {
    // GL / projectM (guarded by the CGL lock)
    CGLContextObj _cgl;
    projectm_handle _pm;
    std::vector<float> _audio;     // render scratch
    std::vector<float> _silence;

    // Display link (main thread)
    CVDisplayLinkRef _link;
    LinkContext *_linkCtx;
    BOOL _linkRunning;
    BOOL _frozenShown;
    std::atomic<bool> _stateCheckPending;
    std::atomic<bool> _displayPending;  // a display request from the link is queued on main
    uint64_t _nextDueHostTime;          // link thread only (serialised by LinkContext::lock)
    uint64_t _frameHostTicks;           // set once in init
    uint64_t _toleranceHostTicks;       // set once in init

    std::mutex _inputsLock;
    ViewInputs _inputs;            // guarded by _inputsLock

    MVAudioFeed *_feed;            // set once in init

    // Presets (main thread)
    std::unique_ptr<milk::PresetCycle> _cycle;
    NSString *_scannedFolder;
    NSUInteger _scanGeneration;
    BOOL _shuffle;
    NSString *_currentPresetPath;
    double _secondsOnPreset;
    BOOL _needsInitialLoad;
    BOOL _loadingSync;             // inside projectm_load_preset_file on the main thread
    BOOL _syncFailed;
    NSString *_syncFailMessage;

    // Overlay (main thread)
    NSTextField *_nameLabel;
    NSUInteger _nameToken;
    NSView *_dimView;
    NSStackView *_messageStack;
    NSTextField *_messageLabel;
    NSButton *_messageButton;
    void (^_messageAction)(void);
    NSString *_externalMessage;
    NSString *_externalButtonTitle;
    NSString *_presetMessage;
    NSButton *_openButton;
    NSTrackingArea *_hoverArea;
    BOOL _hovering;

    NSTimer *_housekeeping;
    NSMutableArray<id> *_windowObservers;
    id _configObserver;
    BOOL _shutDown;

    // TEMPORARY diagnostics (main thread)
    int _diagDraws, _diagLoads, _diagFails;
    int _diagLastState, _diagId, _diagRepeat, _diagHeartbeats, _diagRenderReads;
    uint64_t _diagDrawTotal;
    BOOL _diagTickLogged, _diagNoDrawLogged;
    double _diagCreatedAt;
}

- (instancetype)initWithFrame:(NSRect)frameRect {
    NSOpenGLPixelFormatAttribute attrs[] = {
        NSOpenGLPFAOpenGLProfile, NSOpenGLProfileVersion3_2Core,
        NSOpenGLPFADoubleBuffer,
        NSOpenGLPFAAccelerated,
        NSOpenGLPFAAllowOfflineRenderers,
        NSOpenGLPFAColorSize, 24,
        NSOpenGLPFAAlphaSize, 8,
        NSOpenGLPFADepthSize, 24,
        0
    };
    NSOpenGLPixelFormat *pf = [[NSOpenGLPixelFormat alloc] initWithAttributes:attrs];
    if ((self = [super initWithFrame:frameRect pixelFormat:pf])) {
        self.wantsBestResolutionOpenGLSurface = YES;
        self.wantsLayer = YES;
        _silence.assign(kSilenceFrames * 2, 0.0f);
        _stateCheckPending.store(false);
        _displayPending.store(false);
        _nextDueHostTime = 0;
        _frameHostTicks = (uint64_t)(kFrameIntervalSeconds * CVGetHostClockFrequency());
        _toleranceHostTicks = (uint64_t)(kFrameToleranceSeconds * CVGetHostClockFrequency());
        _windowObservers = [NSMutableArray array];
        _diagLastState = -1;
        _diagId = ++g_mvDiagNextId;
        _diagCreatedAt = CACurrentMediaTime();
        _feed = [[MVAudioFeed alloc] init];
        __weak MVVisualizerView *weakSelf = self;
        _feed.onPlaybackStateChange = ^{ [weakSelf mv_updateRenderState]; };

        [self mv_buildOverlay];

        _configObserver = [[NSNotificationCenter defaultCenter]
            addObserverForName:MVConfigDidChangeNotification object:nil queue:[NSOperationQueue mainQueue]
                    usingBlock:^(NSNotification *) { [weakSelf mv_configChanged]; }];

        if (!g_liveViews) g_liveViews = [NSHashTable weakObjectsHashTable];
        [g_liveViews addObject:self];

        [self reloadPresets];
    }
    return self;
}

- (void)dealloc {
    [self mv_teardown];
    if (_link) { CVDisplayLinkRelease(_link); _link = NULL; }
    delete _linkCtx;
    _linkCtx = nullptr;
    if (_cgl) { CGLReleaseContext(_cgl); _cgl = NULL; }
}

// Stops rendering and destroys projectM. No foobar2000 calls (safe from dealloc).
- (void)mv_teardown {
    [_housekeeping invalidate];
    _housekeeping = nil;
    for (id o in _windowObservers) [[NSNotificationCenter defaultCenter] removeObserver:o];
    [_windowObservers removeAllObjects];
    if (_configObserver) { [[NSNotificationCenter defaultCenter] removeObserver:_configObserver]; _configObserver = nil; }

    if (_linkCtx) {
        std::lock_guard<std::mutex> g(_linkCtx->lock);   // waits for an in-flight frame
        _linkCtx->view = nil;
    }
    if (_link) CVDisplayLinkStop(_link);
    _linkRunning = NO;

    if (_cgl) {
        ScopedCGL lock(_cgl);
        if (_pm) {
            projectm_set_preset_switch_failed_event_callback(_pm, NULL, NULL);
            projectm_destroy(_pm);
            _pm = NULL;
        }
    }
}

- (void)mv_shutdown {
    if (_shutDown) return;
    _shutDown = YES;
    [self mv_teardown];
    [_feed shutdown];
    _cycle.reset();
}

#pragma mark - Overlay

- (void)mv_buildOverlay {
    _dimView = [[NSView alloc] initWithFrame:self.bounds];
    _dimView.wantsLayer = YES;
    _dimView.layer.backgroundColor = [NSColor blackColor].CGColor;
    _dimView.alphaValue = 0.2;
    _dimView.hidden = YES;
    _dimView.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    [self addSubview:_dimView];

    _nameLabel = [NSTextField labelWithString:@""];
    _nameLabel.wantsLayer = YES;
    _nameLabel.alphaValue = 0;
    _nameLabel.lineBreakMode = NSLineBreakByTruncatingTail;
    _nameLabel.translatesAutoresizingMaskIntoConstraints = NO;
    [self addSubview:_nameLabel];

    _messageLabel = [NSTextField wrappingLabelWithString:@""];
    _messageLabel.selectable = NO;
    _messageLabel.translatesAutoresizingMaskIntoConstraints = NO;
    [_messageLabel setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow
                                            forOrientation:NSLayoutConstraintOrientationHorizontal];
    _messageButton = [NSButton buttonWithTitle:@"" target:self action:@selector(mv_messageButtonClicked:)];
    _messageButton.bezelStyle = NSBezelStyleRounded;
    _messageStack = [NSStackView stackViewWithViews:@[_messageLabel, _messageButton]];
    _messageStack.orientation = NSUserInterfaceLayoutOrientationVertical;
    _messageStack.alignment = NSLayoutAttributeCenterX;
    _messageStack.spacing = 10;
    _messageStack.hidden = YES;
    _messageStack.translatesAutoresizingMaskIntoConstraints = NO;
    [self addSubview:_messageStack];

    _openButton = [NSButton buttonWithTitle:@"Open in Window" target:self action:@selector(mv_openInWindowClicked:)];
    _openButton.bezelStyle = NSBezelStyleRounded;
    _openButton.controlSize = NSControlSizeSmall;
    _openButton.font = [NSFont systemFontOfSize:[NSFont systemFontSizeForControlSize:NSControlSizeSmall]];
    _openButton.hidden = YES;
    _openButton.translatesAutoresizingMaskIntoConstraints = NO;
    [self addSubview:_openButton];

    [NSLayoutConstraint activateConstraints:@[
        [_nameLabel.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:12],
        [_nameLabel.bottomAnchor constraintEqualToAnchor:self.bottomAnchor constant:-10],
        [_nameLabel.trailingAnchor constraintLessThanOrEqualToAnchor:self.trailingAnchor constant:-12],

        [_messageStack.centerXAnchor constraintEqualToAnchor:self.centerXAnchor],
        [_messageStack.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
        [_messageStack.leadingAnchor constraintGreaterThanOrEqualToAnchor:self.leadingAnchor constant:20],
        [_messageStack.trailingAnchor constraintLessThanOrEqualToAnchor:self.trailingAnchor constant:-20],
        [_messageLabel.widthAnchor constraintLessThanOrEqualToConstant:420],

        [_openButton.bottomAnchor constraintEqualToAnchor:self.bottomAnchor constant:-8],
        [_openButton.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:-8],
    ]];
}

- (void)showOverlayMessage:(NSString *)message buttonTitle:(NSString *)title action:(void (^)(void))action {
    _externalMessage = [message copy];
    _externalButtonTitle = [title copy];
    _messageAction = [action copy];
    [self mv_refreshMessage];
}

- (void)mv_refreshMessage {
    NSString *text = _externalMessage ?: _presetMessage;
    if (text.length == 0) {
        _messageStack.hidden = YES;
        return;
    }
    _messageLabel.attributedStringValue =
        shadowedString(text, [NSFont systemFontOfSize:13 weight:NSFontWeightMedium], NSTextAlignmentCenter);
    BOOL showButton = _externalMessage && _externalButtonTitle.length > 0;
    _messageButton.title = showButton ? _externalButtonTitle : @"";
    _messageButton.hidden = !showButton;
    _messageStack.hidden = NO;
}

- (void)mv_messageButtonClicked:(id)sender {
    if (_externalMessage && _messageAction) _messageAction();
}

- (void)setOnOpenInWindow:(void (^)(void))onOpenInWindow {
    _onOpenInWindow = [onOpenInWindow copy];
    [self mv_updateOpenButton];
}

// "Open in Window" (bottom right) shows only while the pointer is over the view.
- (void)mv_updateOpenButton {
    _openButton.hidden = !(_onOpenInWindow && _hovering);
}

- (void)updateTrackingAreas {
    [super updateTrackingAreas];
    if (!_hoverArea) {
        _hoverArea = [[NSTrackingArea alloc] initWithRect:NSZeroRect
                                                  options:NSTrackingMouseEnteredAndExited | NSTrackingActiveAlways |
                                                          NSTrackingInVisibleRect
                                                    owner:self
                                                 userInfo:nil];
        [self addTrackingArea:_hoverArea];
    }
}

- (void)mouseEntered:(NSEvent *)event {
    _hovering = YES;
    [self mv_updateOpenButton];
}

- (void)mouseExited:(NSEvent *)event {
    _hovering = NO;
    [self mv_updateOpenButton];
}

- (void)mv_openInWindowClicked:(id)sender {
    if (_onOpenInWindow) _onOpenInWindow();
}

- (void)mv_flashText:(NSString *)text {
    NSUInteger token = ++_nameToken;
    _nameLabel.attributedStringValue =
        shadowedString(text, [NSFont systemFontOfSize:13 weight:NSFontWeightMedium], NSTextAlignmentLeft);
    _nameLabel.alphaValue = 1;
    __weak MVVisualizerView *weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(kNameShowSeconds * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        MVVisualizerView *s = weakSelf;
        if (!s || s->_nameToken != token) return;
        NSTextField *label = s->_nameLabel;
        [NSAnimationContext runAnimationGroup:^(NSAnimationContext *context) {
            context.duration = kNameFadeSeconds;
            label.animator.alphaValue = 0;
        } completionHandler:nil];
    });
}

#pragma mark - Responder / keys

- (BOOL)acceptsFirstResponder { return YES; }

- (void)mouseDown:(NSEvent *)event {
    [self.window makeFirstResponder:self];
    [super mouseDown:event];
}

- (void)keyDown:(NSEvent *)event {
    NSEventModifierFlags mods = event.modifierFlags &
        (NSEventModifierFlagCommand | NSEventModifierFlagControl | NSEventModifierFlagOption);
    if (!_isActiveRenderer || self.window.firstResponder != self || mods != 0 || !_cycle || _cycle->empty()) {
        [super keyDown:event];
        return;
    }
    BOOL smooth = [self mv_isAnimating];
    switch (event.keyCode) {
        case 124: [self mv_loadIndex:_cycle->next() smooth:smooth]; return;       // right arrow
        case 123: [self mv_loadIndex:_cycle->previous() smooth:smooth]; return;   // left arrow
        default: break;
    }
    NSString *chars = event.charactersIgnoringModifiers.lowercaseString;
    if ([chars isEqualToString:@"r"]) {
        [self mv_loadIndex:_cycle->random() smooth:smooth];
    } else if ([chars isEqualToString:@"l"]) {
        _cycle->setLocked(!_cycle->locked());
        [self mv_flashText:_cycle->locked() ? @"Preset locked" : @"Preset unlocked"];
    } else {
        [super keyDown:event];
    }
}

#pragma mark - Active renderer

- (void)setActiveRenderer:(BOOL)active {
    if (active != _isActiveRenderer && _diagRepeat++ < 40) mvDiagV(_diagId, [NSString stringWithFormat:@"setActiveRenderer %d -> %d", (int)_isActiveRenderer, (int)active]);
    _isActiveRenderer = active;
    [self mv_updateRenderState];
}

#pragma mark - GL setup

- (void)prepareOpenGL {
    [super prepareOpenGL];
    NSOpenGLContext *ctx = self.openGLContext;
    GLint swap = 1;
    [ctx setValues:&swap forParameter:NSOpenGLContextParameterSwapInterval];
    if (!_cgl) _cgl = CGLRetainContext(ctx.CGLContextObj);
    {
        NSSize px = [self convertRectToBacking:self.bounds].size;
        CALayer *layer = self.layer;
        void *layerCtx = [layer isKindOfClass:[NSOpenGLLayer class]] ? ((NSOpenGLLayer *)layer).openGLContext.CGLContextObj : NULL;
        mvDiagV(_diagId, [NSString stringWithFormat:@"prepareOpenGL: backing %.0fx%.0f _cgl=%p view.ctx=%p current=%p layer=%@ layer.ctx=%p",
                px.width, px.height, _cgl, ctx.CGLContextObj, CGLGetCurrentContext(),
                layer ? NSStringFromClass([layer class]) : @"nil", layerCtx]);
    }

    if (_shutDown || g_mvShutDown.load()) return;

    {
        ScopedCGL lock(_cgl);
        if (!_pm) {
            _pm = projectm_create();
            if (_pm) {
                projectm_set_soft_cut_duration(_pm, kSoftCutSeconds);
                projectm_set_preset_duration(_pm, kPresetDurationSeconds);
                projectm_set_hard_cut_enabled(_pm, false);
                projectm_set_preset_switch_failed_event_callback(_pm, MVPresetSwitchFailed, (__bridge void *)self);
                NSSize px = [self convertRectToBacking:self.bounds].size;
                projectm_set_window_size(_pm, (size_t)MAX(px.width, 1.0), (size_t)MAX(px.height, 1.0));
            }
        }
    }
    if (!_pm) FB2K_console_formatter() << "[MilkVanced] projectM could not initialise OpenGL";
    mvDiagV(_diagId, _pm ? @"projectM created ok" : @"projectM create FAILED");
    [self mv_applyTextureSearchPath];

    if (!_link) {
        _linkCtx = new LinkContext();
        _linkCtx->view = self;
        if (CVDisplayLinkCreateWithActiveCGDisplays(&_link) == kCVReturnSuccess) {
            CVDisplayLinkSetOutputCallback(_link, MVDisplayLinkCallback, _linkCtx);
            CVDisplayLinkSetCurrentCGDisplayFromOpenGLContext(_link, _cgl, self.pixelFormat.CGLPixelFormatObj);
        } else {
            _link = NULL;
        }
    }

    if (_needsInitialLoad && _cycle && !_cycle->empty()) {
        _needsInitialLoad = NO;
        [self mv_loadIndex:_cycle->current() smooth:NO];
    }
    [self mv_updateRenderState];
}

- (void)update {
    if (_cgl) CGLLockContext(_cgl);
    [super update];
    if (_cgl) CGLUnlockContext(_cgl);
}

- (void)reshape {
    [super reshape];
    [self mv_updateProjectMSize];
}

// Backing scale changes (Retina <-> non-Retina display) resize the drawable without a bounds change.
- (void)viewDidChangeBackingProperties {
    [super viewDidChangeBackingProperties];
    [self mv_updateProjectMSize];
    [self setNeedsDisplay:YES];
}

// Main thread. Sizes projectM to the current backing pixel size.
- (void)mv_updateProjectMSize {
    if (!_cgl || !_pm) return;
    NSSize px = [self convertRectToBacking:self.bounds].size;
    ScopedCGL lock(_cgl);
    if (_pm) projectm_set_window_size(_pm, (size_t)MAX(px.width, 1.0), (size_t)MAX(px.height, 1.0));
}

// Called by the view's NSOpenGLLayer on the main thread inside its draw pass; the layer
// presents the result. Off clears to black so the presented buffer is defined.
- (void)drawRect:(NSRect)dirtyRect {
    if (_shutDown) return;
    milk::RenderState state = [self mv_currentState];
    _diagDrawTotal++;
    if (_diagDraws < 3) {
        _diagDraws++;
        CGLContextObj cur = CGLGetCurrentContext();
        GLint fbo = -1, vp[4] = {0, 0, 0, 0};
        if (cur) {
            glGetIntegerv(GL_DRAW_FRAMEBUFFER_BINDING, &fbo);
            glGetIntegerv(GL_VIEWPORT, vp);
        }
        NSSize px = [self convertRectToBacking:self.bounds].size;
        mvDiagV(_diagId, [NSString stringWithFormat:@"drawRect #%d: state=%s pm=%d current=%p _cgl=%p same=%d entryDrawFBO=%d viewport=%dx%d backing %.0fx%.0f",
                _diagDraws, mvStateName(state), _pm != NULL, cur, _cgl, cur == _cgl, fbo, vp[2], vp[3], px.width, px.height]);
    }
    if (state == milk::RenderState::Off) {
        if (_cgl) {
            ScopedCGL lock(_cgl);
            glClearColor(0, 0, 0, 1);
            glClear(GL_COLOR_BUFFER_BIT);
        }
        return;
    }
    [self mv_drawFrameWithState:state];
}

// Rebuilds projectM's texture manager (GL calls), so the context must be current.
- (void)mv_applyTextureSearchPath {
    if (!_cgl || !_scannedFolder) return;
    ScopedCGL lock(_cgl);
    if (_pm) {
        const char *paths[] = { _scannedFolder.fileSystemRepresentation };
        projectm_set_texture_search_paths(_pm, paths, 1);
    }
}

#pragma mark - Render gate

// Any thread.
- (milk::RenderState)mv_currentState {
    ViewInputs v;
    {
        std::lock_guard<std::mutex> g(_inputsLock);
        v = _inputs;
    }
    milk::RenderInputs in{v.hasWindow, v.viewHidden, v.windowMiniaturized, v.windowOccluded, v.isActiveRenderer,
                          (bool)_feed.playing, _feed.secondsSinceStopped};
    return milk::renderState(in);
}

- (BOOL)mv_isAnimating {
    milk::RenderState s = [self mv_currentState];
    return s == milk::RenderState::Render || s == milk::RenderState::Settle;
}

// Main thread: refresh inputs and start/stop the display link.
- (void)mv_updateRenderState {
    _stateCheckPending.store(false);
    if (_shutDown) return;
    NSWindow *w = self.window;
    {
        std::lock_guard<std::mutex> g(_inputsLock);
        _inputs.hasWindow = (w != nil);
        _inputs.viewHidden = self.isHiddenOrHasHiddenAncestor;
        _inputs.windowMiniaturized = w.isMiniaturized;
        _inputs.windowOccluded = w ? !(w.occlusionState & NSWindowOcclusionStateVisible) : true;
        _inputs.isActiveRenderer = _isActiveRenderer;
    }
    milk::RenderState state = [self mv_currentState];
    if ((int)state != _diagLastState && _diagRepeat++ < 40) {
        ViewInputs v;
        {
            std::lock_guard<std::mutex> g(_inputsLock);
            v = _inputs;
        }
        mvDiagV(_diagId, [NSString stringWithFormat:@"render state %s -> %s (window=%d hidden=%d mini=%d occluded=%d active=%d playing=%d pm=%d link=%d)",
                _diagLastState < 0 ? "none" : mvStateName((milk::RenderState)_diagLastState), mvStateName(state),
                v.hasWindow, v.viewHidden, v.windowMiniaturized, v.windowOccluded, v.isActiveRenderer,
                (int)_feed.playing, _pm != NULL, _link != NULL]);
        _diagLastState = (int)state;
    }
    _feed.pulling = (state == milk::RenderState::Render);
    switch (state) {
        case milk::RenderState::Render:
        case milk::RenderState::Settle:
            _frozenShown = NO;
            _dimView.hidden = YES;
            if (!_linkRunning && _link && _pm) {
                CVReturn r = CVDisplayLinkStart(_link);
                if (_diagRepeat++ < 40) mvDiagV(_diagId, [NSString stringWithFormat:@"display link start (CVReturn %d)", (int)r]);
                _linkRunning = YES;
            }
            break;
        case milk::RenderState::Off:
            _frozenShown = NO;
            [self mv_stopLink];
            break;
        case milk::RenderState::Frozen:
            [self mv_freeze];
            break;
    }
}

- (void)mv_stopLink {
    if (_linkRunning && _link) {
        CVDisplayLinkStop(_link);
        if (_diagRepeat++ < 40) mvDiagV(_diagId, @"display link stop");
    }
    _linkRunning = NO;
}

// Main thread, state is Frozen: stop the clock, show the dim overlay and request one final display.
- (void)mv_freeze {
    [self mv_stopLink];
    if (_frozenShown) return;
    _frozenShown = YES;
    _dimView.hidden = NO;
    if (_pm) [self setNeedsDisplay:YES];
}

#pragma mark - Rendering

// Display link thread (LinkContext lock held): clock only, no GL work.
- (void)mv_tickFromDisplayLink:(uint64_t)hostTime {
    milk::RenderState state = [self mv_currentState];
    if (state == milk::RenderState::Off) {
        [self mv_requestStateCheck];
        return;
    }
    // ~60 Hz cap via a deadline: 120 Hz posts every other tick, 75-144 Hz stay near 60 fps,
    // 60 Hz and slower post every tick (the tolerance absorbs timestamp jitter).
    if (_nextDueHostTime != 0 && hostTime + _toleranceHostTicks < _nextDueHostTime) return;
    if (_displayPending.exchange(true)) return;   // previous request not yet handled
    uint64_t due = _nextDueHostTime;
    if (due == 0 || hostTime > due + _frameHostTicks) due = hostTime;   // first tick / fell behind
    _nextDueHostTime = due + _frameHostTicks;
    __weak MVVisualizerView *weakSelf = self;
    dispatch_async(dispatch_get_main_queue(), ^{
        MVVisualizerView *s = weakSelf;
        if (!s) return;
        s->_displayPending.store(false);
        if (s->_shutDown) return;
        milk::RenderState now = [s mv_currentState];
        if (now == milk::RenderState::Render || now == milk::RenderState::Settle) {
            if (!s->_diagTickLogged) {
                s->_diagTickLogged = YES;
                mvDiagV(s->_diagId, [NSString stringWithFormat:@"first display request from link (layer=%@ hidden=%d bounds %.0fx%.0f)",
                        s.layer ? NSStringFromClass([s.layer class]) : @"nil", (int)s.isHiddenOrHasHiddenAncestor,
                        s.bounds.size.width, s.bounds.size.height]);
            }
            [s setNeedsDisplay:YES];
        } else {
            [s mv_updateRenderState];   // Frozen -> final display + stop; Off -> stop
        }
    });
}

- (void)mv_requestStateCheck {
    if (_stateCheckPending.exchange(true)) return;
    __weak MVVisualizerView *weakSelf = self;
    dispatch_async(dispatch_get_main_queue(), ^{ [weakSelf mv_updateRenderState]; });
}

// Main thread, from drawRect. Feeds audio (or silence) and renders one frame under the
// context lock. No buffer flush: the layer presents.
- (void)mv_drawFrameWithState:(milk::RenderState)state {
    if (!_cgl || !_pm) return;
    ScopedCGL lock(_cgl);
    if (state == milk::RenderState::Render) {
        size_t frames = 0;
        if ([_feed copyLatestStereoFrames:_audio frames:&frames]) {
            size_t maxFrames = projectm_pcm_get_max_samples();
            if (maxFrames == 0) maxFrames = frames;
            for (size_t off = 0; off < frames; off += maxFrames) {
                size_t n = MIN(maxFrames, frames - off);
                projectm_pcm_add_float(_pm, _audio.data() + off * 2, (unsigned)n, PROJECTM_STEREO);
            }
        }
    } else {
        projectm_pcm_add_float(_pm, _silence.data(), (unsigned)kSilenceFrames, PROJECTM_STEREO);
    }
    projectm_opengl_render_frame(_pm);
    if (_diagRenderReads < 3) {
        _diagRenderReads++;
        GLint fbo = -1, vp[4] = {0, 0, 0, 0};
        glGetIntegerv(GL_DRAW_FRAMEBUFFER_BINDING, &fbo);
        glGetIntegerv(GL_VIEWPORT, vp);
        GLubyte px[4] = {0, 0, 0, 0};
        glReadPixels(vp[2] / 2, vp[3] / 2, 1, 1, GL_RGBA, GL_UNSIGNED_BYTE, px);
        GLenum err = glGetError();
        GLenum status = glCheckFramebufferStatus(GL_DRAW_FRAMEBUFFER);
        mvDiagV(_diagId, [NSString stringWithFormat:@"rendered frame #%d (%s): centre RGBA=%d,%d,%d,%d drawFBO=%d status=0x%x glError=0x%x viewport=%dx%d layer.opaque=%d view.isOpaque=%d preset=%@",
                _diagRenderReads, mvStateName(state), px[0], px[1], px[2], px[3], fbo, status, err, vp[2], vp[3],
                (int)self.layer.opaque, (int)self.isOpaque, _currentPresetPath.lastPathComponent ?: @"(none)"]);
    }
}

#pragma mark - Window tracking

- (void)viewWillMoveToWindow:(NSWindow *)newWindow {
    [super viewWillMoveToWindow:newWindow];
    for (id o in _windowObservers) [[NSNotificationCenter defaultCenter] removeObserver:o];
    [_windowObservers removeAllObjects];
}

- (void)viewDidMoveToWindow {
    [super viewDidMoveToWindow];
    NSWindow *w = self.window;
    [_housekeeping invalidate];
    _housekeeping = nil;
    if (w && !_shutDown) {
        __weak MVVisualizerView *weakSelf = self;
        NSNotificationCenter *nc = [NSNotificationCenter defaultCenter];
        for (NSNotificationName name in @[NSWindowDidChangeOcclusionStateNotification,
                                          NSWindowDidMiniaturizeNotification,
                                          NSWindowDidDeminiaturizeNotification]) {
            [_windowObservers addObject:[nc addObserverForName:name object:w queue:[NSOperationQueue mainQueue]
                                                    usingBlock:^(NSNotification *) { [weakSelf mv_updateRenderState]; }]];
        }
        [_windowObservers addObject:[nc addObserverForName:NSWindowDidChangeScreenNotification object:w
                                                     queue:[NSOperationQueue mainQueue]
                                                usingBlock:^(NSNotification *) { [weakSelf mv_screenChanged]; }]];
        _housekeeping = [NSTimer timerWithTimeInterval:kHousekeepingInterval repeats:YES block:^(NSTimer *) {
            [weakSelf mv_housekeeping];
        }];
        [[NSRunLoop mainRunLoop] addTimer:_housekeeping forMode:NSRunLoopCommonModes];
        if (_isActiveRenderer) [w makeFirstResponder:self];
    }
    [self mv_updateRenderState];
}

- (void)viewDidHide {
    [super viewDidHide];
    [self mv_updateRenderState];
}

- (void)viewDidUnhide {
    [super viewDidUnhide];
    [self mv_updateRenderState];
}

- (void)mv_screenChanged {
    if (_link && _cgl) CVDisplayLinkSetCurrentCGDisplayFromOpenGLContext(_link, _cgl, self.pixelFormat.CGLPixelFormatObj);
    [self mv_updateProjectMSize];
    [self mv_updateRenderState];
}

- (void)mv_housekeeping {
    if (_shutDown) return;
    if (_diagHeartbeats < 60 && (++_diagHeartbeats % 4) == 0) {   // every 2 s, 15 lines per view
        NSRect lf = self.layer.frame;
        mvDiagV(_diagId, [NSString stringWithFormat:@"heartbeat: draws=%llu state=%s active=%d linkRunning=%d pm=%d presets=%zu current=%@ hidden=%d layer=%@ opaque=%d frame=%.0fx%.0f superlayer=%d",
                (unsigned long long)_diagDrawTotal, mvStateName([self mv_currentState]), (int)_isActiveRenderer,
                (int)_linkRunning, _pm != NULL, _cycle ? _cycle->size() : (size_t)0,
                _currentPresetPath.lastPathComponent ?: @"(none)", (int)self.isHiddenOrHasHiddenAncestor,
                self.layer ? NSStringFromClass([self.layer class]) : @"nil", (int)self.layer.opaque,
                lf.size.width, lf.size.height, self.layer.superlayer != nil]);
    }
    if (_diagDraws == 0 && !_diagNoDrawLogged && CACurrentMediaTime() - _diagCreatedAt > 5.0) {
        _diagNoDrawLogged = YES;
        mvDiagV(_diagId, [NSString stringWithFormat:@"no drawRect after 5 s (state=%s pm=%d cgl=%p link=%d running=%d layer=%@)",
                mvStateName([self mv_currentState]), _pm != NULL, _cgl, _link != NULL, (int)_linkRunning,
                self.layer ? NSStringFromClass([self.layer class]) : @"nil"]);
    }
    if (![self mv_isAnimating] || !_cycle || _cycle->empty()) return;
    _secondsOnPreset += kHousekeepingInterval;
    if (_cycle->shouldAutoAdvance(_secondsOnPreset, MVAutoAdvanceSeconds()))
        [self mv_loadIndex:_cycle->next() smooth:YES];
}

#pragma mark - Presets

- (void)reloadPresets {
    if (_shutDown || g_mvShutDown.load()) return;
    NSString *folder = MVEnsurePresetFolder();
    _scannedFolder = folder;
    NSUInteger generation = ++_scanGeneration;
    __weak MVVisualizerView *weakSelf = self;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        auto paths = std::make_shared<std::vector<std::string>>();
        NSURL *root = [NSURL fileURLWithPath:folder isDirectory:YES];
        NSDirectoryEnumerator *e = [[NSFileManager defaultManager]
                       enumeratorAtURL:root
            includingPropertiesForKeys:@[NSURLIsRegularFileKey]
                               options:NSDirectoryEnumerationSkipsHiddenFiles
                          errorHandler:^BOOL(NSURL *, NSError *) { return YES; }];
        for (NSURL *url in e) {
            NSString *ext = url.pathExtension.lowercaseString;
            if (![ext isEqualToString:@"milk"] && ![ext isEqualToString:@"prjm"]) continue;
            NSNumber *isFile = nil;
            [url getResourceValue:&isFile forKey:NSURLIsRegularFileKey error:nil];
            if (!isFile.boolValue) continue;
            const char *p = url.path.UTF8String;
            if (p) paths->push_back(p);
        }
        auto sorted = std::make_shared<std::vector<std::string>>(milk::sortPresetPaths(std::move(*paths)));
        dispatch_async(dispatch_get_main_queue(), ^{
            [weakSelf mv_applyScan:sorted generation:generation folder:folder];
        });
    });
}

- (void)mv_applyScan:(std::shared_ptr<std::vector<std::string>>)sorted
          generation:(NSUInteger)generation
              folder:(NSString *)folder {
    if (generation != _scanGeneration || _shutDown || g_mvShutDown.load()) return;
    [self mv_applyTextureSearchPath];

    uint32_t seed = (uint32_t)(uint64_t)([NSDate date].timeIntervalSince1970 * 1000.0);
    _cycle = std::make_unique<milk::PresetCycle>(*sorted, seed);
    mvDiagV(_diagId, [NSString stringWithFormat:@"scan: %zu presets in %@ (pm=%d)", sorted->size(), folder, _pm != NULL]);
    _shuffle = MVShuffle();
    _cycle->setShuffle(_shuffle);

    if (_cycle->empty()) {
        _presetMessage = [NSString stringWithFormat:@"No presets yet — put MilkDrop presets (.milk) in %@",
                                                    folder.stringByAbbreviatingWithTildeInPath];
        [self mv_refreshMessage];
        if (_currentPresetPath) {
            _currentPresetPath = nil;
            [self mv_loadPath:@"idle://" smooth:NO];   // back to projectM's idle preset
        }
        return;
    }
    _presetMessage = nil;
    [self mv_refreshMessage];

    if (_currentPresetPath) {
        int keep = _cycle->indexOf(_currentPresetPath.UTF8String ?: "");
        if (keep >= 0 && _cycle->setCurrent(keep)) return;   // still showing a preset from the new list
    }
    int last = _cycle->indexOf(MVLastPreset().UTF8String ?: "");
    int idx = (last >= 0 && _cycle->setCurrent(last)) ? last : (_shuffle ? _cycle->random() : _cycle->current());
    if (!_pm) {
        _needsInitialLoad = YES;   // prepareOpenGL loads it
        return;
    }
    [self mv_loadIndex:idx smooth:(_currentPresetPath != nil)];
}

- (void)mv_configChanged {
    if (_shutDown || g_mvShutDown.load()) return;
    if (![MVPresetFolder() isEqualToString:_scannedFolder ?: @""]) {
        [self reloadPresets];
        return;
    }
    BOOL shuffle = MVShuffle();
    if (shuffle != _shuffle) {
        _shuffle = shuffle;
        if (_cycle) _cycle->setShuffle(shuffle);
    }
}

// Main thread. Loads idx, skipping presets that fail to load.
- (void)mv_loadIndex:(int)idx smooth:(BOOL)smooth {
    if (!_cycle || _shutDown) return;
    if (!_pm) {
        _needsInitialLoad = YES;
        return;
    }
    for (size_t attempt = 0; attempt <= _cycle->size() && idx >= 0; attempt++) {
        NSString *path = [NSString stringWithUTF8String:_cycle->pathAt(idx).c_str()];
        if (path.length && [self mv_loadPath:path smooth:smooth]) {
            [self mv_presetDidLoad:path];
            return;
        }
        if (_syncFailMessage && !g_mvShutDown.load())
            FB2K_console_formatter() << "[MilkVanced] Preset failed: " << path.lastPathComponent.UTF8String
                                     << " (" << _syncFailMessage.UTF8String << ")";
        idx = _cycle->skipFailed(idx);
    }
}

// Main thread. Returns NO when projectM reported the load as failed.
- (BOOL)mv_loadPath:(NSString *)path smooth:(BOOL)smooth {
    if (!_cgl) return NO;
    ScopedCGL lock(_cgl);
    _syncFailed = NO;
    _syncFailMessage = nil;
    if (_pm) {
        _loadingSync = YES;
        projectm_load_preset_file(_pm, path.fileSystemRepresentation, smooth ? true : false);
        _loadingSync = NO;
    } else {
        _syncFailed = YES;
    }
    if (_diagLoads < 5) {
        _diagLoads++;
        mvDiagV(_diagId, [NSString stringWithFormat:@"preset load #%d %@: %@%@", _diagLoads, path.lastPathComponent,
                _syncFailed ? @"FAILED " : @"ok", _syncFailMessage ?: @""]);
    }
    return !_syncFailed;
}

- (void)mv_presetDidLoad:(NSString *)path {
    _currentPresetPath = path;
    _secondsOnPreset = 0;
    MVSetLastPreset(path);
    [self mv_flashText:path.lastPathComponent.stringByDeletingPathExtension];
    // A frozen view repaints its still frame with the new preset.
    if (!_linkRunning && [self mv_currentState] == milk::RenderState::Frozen) [self setNeedsDisplay:YES];
}

// Called by projectM under the CGL lock on the main thread: synchronously inside
// mv_loadPath, or for errors surfacing later during a drawRect frame.
- (void)mv_presetFailed:(const char *)file message:(const char *)message {
    if (_diagFails < 5 && NSThread.isMainThread) {
        _diagFails++;
        mvDiagV(_diagId, [NSString stringWithFormat:@"failure callback #%d (sync=%d): %s: %s", _diagFails, (int)_loadingSync,
                file ?: "", message ?: ""]);
    }
    if (_loadingSync) {
        _syncFailed = YES;
        _syncFailMessage = [NSString stringWithUTF8String:message ?: ""] ?: @"";
        return;
    }
    NSString *path = [NSString stringWithUTF8String:file ?: ""];
    __weak MVVisualizerView *weakSelf = self;
    dispatch_async(dispatch_get_main_queue(), ^{ [weakSelf mv_handleLateFailure:path]; });
}

- (void)mv_handleLateFailure:(NSString *)path {
    if (_shutDown || !_cycle || _cycle->empty()) return;
    if (![path isEqualToString:_currentPresetPath ?: @""]) return;   // only the preset we think is showing matters
    int idx = _cycle->indexOf(path.UTF8String ?: "");
    if (idx < 0) return;
    if (!g_mvShutDown.load())
        FB2K_console_formatter() << "[MilkVanced] Preset failed: " << path.lastPathComponent.UTF8String;
    [self mv_loadIndex:_cycle->skipFailed(idx) smooth:NO];
}

@end

void MVVisualizerShutdownAll(void) {
    g_mvShutDown.store(true);
    for (MVVisualizerView *view in g_liveViews.allObjects) [view mv_shutdown];
}
