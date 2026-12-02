//
//  MVVisualizerView.mm
//  foo_jl_milkvanced_mac
//
//  Rendering surface: a layer-hosting child view whose layer is an MVGLLayer
//  (CAOpenGLLayer, synchronous). Core Animation creates the CGL context, makes it
//  current, binds its own target framebuffer (not 0) and calls -drawInCGLContext:
//  on the main thread; projectM is patched to draw into that framebuffer
//  (patches/projectm-4.1.8-target-framebuffer.patch).
//
//  Threading:
//  - Main thread: AppKit, foobar2000 services, config, preset scanning results,
//    preset loads (under the CGL lock with the context current), render-gate inputs,
//    and the layer's draw callbacks.
//  - CVDisplayLink thread: a clock only. It evaluates the render gate from the snapshot
//    + feed atomics and posts one coalesced main-thread display request. No GL work.
//

#import "MVVisualizerView.h"
#import "../Integration/MVAudioFeed.h"
#import "../Integration/MVConfig.h"
#import <QuartzCore/QuartzCore.h>
#import <OpenGL/OpenGL.h>
#import <OpenGL/gl3.h>
#include "../fb2k_sdk.h"
#include "../Core/PresetCycleCore.h"
#include "../Core/PresetFeaturesCore.h"
#include "../Core/ShownStoreCore.h"
#include "../Core/TextureCheckCore.h"
#include "../Core/RenderGateCore.h"
#include "../Core/TransitionCore.h"

#include <projectM-4/audio.h>
#include <projectM-4/callbacks.h>
#include <projectM-4/core.h>
#include <projectM-4/parameters.h>
#include <projectM-4/render_opengl.h>

#include <mach/mach_time.h>
#include <memory>
#include <mutex>

#pragma clang diagnostic ignored "-Wdeprecated-declarations"   // CGL / CAOpenGLLayer are deprecated but required here

namespace {

const double kPresetDurationSeconds = 1.0e6;   // auto-advance is driven by PresetCycle, not projectM
const double kNameShowSeconds = 2.0;
const double kNameFadeSeconds = 0.3;
const double kHousekeepingInterval = 0.5;
const size_t kSilenceFrames = 735;             // 1/60 s at 44.1 kHz
const double kFrameIntervalSeconds = 1.0 / 60.0; // display requests capped at ~60 Hz on faster displays
const double kFrameToleranceSeconds = 0.002;     // tick jitter allowance, so 60 Hz never halves

NSHashTable<MVVisualizerView *> *g_liveViews = nil;   // weak; for on_quit
bool g_presetLocked = false;   // main thread; shared, so the lock follows the active renderer

// Presets shown in the current run, shared by every view and persisted in
// MVShownFilePath() (main thread). Views export to it after each load and import
// from it when they take over rendering.
struct ShownState {
    bool loaded = false;
    uint64_t folderHash = 0;
    std::vector<uint64_t> hashes;
    bool dirty = false;
    double lastSave = 0;
};
ShownState g_shown;
const double kShownSaveInterval = 30.0;

// Everything the background scan hands to the main thread.
struct ScanResult {
    std::shared_ptr<std::vector<std::string>> paths;   // sorted
    std::vector<uint64_t> hashes;                      // stable hash per path
    uint64_t folderHash = 0;
    std::vector<uint64_t> stored;                      // shown hashes from the file
    std::vector<bool> missingTextures;                 // per path: samples an image that isn't installed
    std::vector<float> features;                       // normalised table, only when requested
};

// Reads a preset whole (capped) into buf; false when unreadable.
bool MVReadPreset(const std::string &path, std::string &buf, size_t cap) {
    FILE *f = fopen(path.c_str(), "rb");
    if (!f) return false;
    buf.resize(cap);
    size_t n = fread(&buf[0], 1, cap, f);
    fclose(f);
    buf.resize(n);
    return true;
}

// Writes atomically (temp file + rename). Plain file I/O: safe after on_quit.
void MVSaveShown(bool force) {
    if (!g_shown.loaded || !g_shown.dirty) return;
    double now = CACurrentMediaTime();
    if (!force && now - g_shown.lastSave < kShownSaveInterval) return;
    std::string bytes = milk::serializeShown(g_shown.folderHash, g_shown.hashes);
    NSData *data = [NSData dataWithBytes:bytes.data() length:bytes.size()];
    [data writeToFile:MVShownFilePath() atomically:YES];
    g_shown.dirty = false;
    g_shown.lastSave = now;
}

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

} // namespace

@interface MVVisualizerView ()
- (void)mv_tickFromDisplayLink:(uint64_t)hostTime;
- (void)mv_shutdown;
- (void)mv_presetFailed:(const char *)file message:(const char *)message;
- (void)mv_presetSwitchRequested:(bool)isHardCut;
// MVGLLayer callbacks (main thread)
- (void)mv_layerCreatedContext:(CGLContextObj)ctx;
- (void)mv_layerReleasingContext:(CGLContextObj)ctx;
- (BOOL)mv_layerCanDraw;
- (void)mv_layerDrawInContext:(CGLContextObj)ctx;
@end

#pragma mark - MVGLLayer

@interface MVGLLayer : CAOpenGLLayer
@property (nonatomic, weak) MVVisualizerView *owner;
@end

@implementation MVGLLayer

- (CGLPixelFormatObj)copyCGLPixelFormatForDisplayMask:(uint32_t)mask {
    CGLPixelFormatAttribute attrs[] = {
        kCGLPFAOpenGLProfile, (CGLPixelFormatAttribute)kCGLOGLPVersion_3_2_Core,
        kCGLPFAAccelerated,
        kCGLPFADisplayMask, (CGLPixelFormatAttribute)mask,
        kCGLPFAColorSize, (CGLPixelFormatAttribute)24,
        kCGLPFAAlphaSize, (CGLPixelFormatAttribute)8,
        kCGLPFADepthSize, (CGLPixelFormatAttribute)24,
        (CGLPixelFormatAttribute)0
    };
    CGLPixelFormatObj pf = NULL;
    GLint count = 0;
    if (CGLChoosePixelFormat(attrs, &pf, &count) != kCGLNoError || !pf) {
        attrs[3] = (CGLPixelFormatAttribute)0;   // drop the display mask and everything after
        pf = NULL;
        CGLChoosePixelFormat(attrs, &pf, &count);
    }
    return pf;
}

- (CGLContextObj)copyCGLContextForPixelFormat:(CGLPixelFormatObj)pf {
    CGLContextObj ctx = [super copyCGLContextForPixelFormat:pf];
    if (ctx) [self.owner mv_layerCreatedContext:ctx];
    return ctx;
}

- (void)releaseCGLContext:(CGLContextObj)ctx {
    [self.owner mv_layerReleasingContext:ctx];
    [super releaseCGLContext:ctx];
}

- (BOOL)canDrawInCGLContext:(CGLContextObj)ctx
                pixelFormat:(CGLPixelFormatObj)pf
               forLayerTime:(CFTimeInterval)t
                displayTime:(const CVTimeStamp *)ts {
    MVVisualizerView *owner = self.owner;
    return owner ? [owner mv_layerCanDraw] : NO;
}

- (void)drawInCGLContext:(CGLContextObj)ctx
             pixelFormat:(CGLPixelFormatObj)pf
            forLayerTime:(CFTimeInterval)t
             displayTime:(const CVTimeStamp *)ts {
    [self.owner mv_layerDrawInContext:ctx];
    [super drawInCGLContext:ctx pixelFormat:pf forLayerTime:t displayTime:ts];   // flushes
}

@end

// Layer-hosting view for the GL layer; never takes mouse events (they go to the visualizer view).
@interface MVGLHostView : NSView
@end

@implementation MVGLHostView
- (NSView *)hitTest:(NSPoint)point { return nil; }
- (BOOL)isOpaque { return YES; }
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

static void MVPresetSwitchRequested(bool isHardCut, void *userData) {
    [(__bridge MVVisualizerView *)userData mv_presetSwitchRequested:isHardCut];
}

@implementation MVVisualizerView {
    // GL surface
    MVGLHostView *_glHost;
    MVGLLayer *_glLayer;

    // GL / projectM (guarded by the CGL lock). _cgl is the layer's context (retained).
    CGLContextObj _cgl;
    projectm_handle _pm;
    size_t _pmWidth, _pmHeight;
    std::vector<float> _audio;     // render scratch
    std::vector<float> _silence;

    // One-shot layer draws while the clock is stopped (main thread)
    BOOL _offClearPending;
    BOOL _frozenFramePending;
    int _lastState;                // milk::RenderState of the last mv_updateRenderState, -1 = none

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
    std::shared_ptr<std::vector<std::string>> _scanPaths;   // the list behind _cycle
    std::shared_ptr<std::vector<uint64_t>> _pathHashes;    // stable hash per _cycle index
    uint64_t _folderHash;
    uint64_t _exportedShownVersion;
    BOOL _featuresPending;      // a feature extraction for _scanGeneration is running
    BOOL _shuffle;
    NSString *_currentPresetPath;
    double _secondsOnPreset;
    double _presetRandomUnit;   // per-preset draw in [0, 1] for the random auto-advance extra
    BOOL _userBlend;            // the load in progress was triggered by a key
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
}

- (instancetype)initWithFrame:(NSRect)frameRect {
    if ((self = [super initWithFrame:frameRect])) {
        self.wantsLayer = YES;
        _silence.assign(kSilenceFrames * 2, 0.0f);
        _stateCheckPending.store(false);
        _displayPending.store(false);
        _nextDueHostTime = 0;
        _frameHostTicks = (uint64_t)(kFrameIntervalSeconds * CVGetHostClockFrequency());
        _toleranceHostTicks = (uint64_t)(kFrameToleranceSeconds * CVGetHostClockFrequency());
        _lastState = -1;
        _windowObservers = [NSMutableArray array];
        _feed = [[MVAudioFeed alloc] init];
        __weak MVVisualizerView *weakSelf = self;
        _feed.onPlaybackStateChange = ^{ [weakSelf mv_updateRenderState]; };

        [self mv_buildGLSurface];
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

- (BOOL)isOpaque { return YES; }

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

    _glLayer.owner = nil;   // no more draws or context callbacks
    [self mv_destroyProjectM];
}

// Main thread. Destroys projectM in its context (outside a layer draw).
- (void)mv_destroyProjectM {
    if (!_cgl || !_pm) return;
    ScopedCGL lock(_cgl);
    projectm_set_preset_switch_failed_event_callback(_pm, NULL, NULL);
    projectm_set_preset_switch_requested_event_callback(_pm, NULL, NULL);
    projectm_destroy(_pm);
    _pm = NULL;
    _pmWidth = _pmHeight = 0;
}

- (void)mv_shutdown {
    if (_shutDown) return;
    _shutDown = YES;
    [self mv_teardown];
    [_feed shutdown];
    _cycle.reset();
}

#pragma mark - GL surface

- (void)mv_buildGLSurface {
    _glLayer = [MVGLLayer layer];
    _glLayer.owner = self;
    _glLayer.asynchronous = NO;
    _glLayer.needsDisplayOnBoundsChange = YES;
    _glLayer.opaque = YES;
    _glLayer.backgroundColor = [NSColor blackColor].CGColor;
    _glLayer.contentsScale = NSScreen.mainScreen.backingScaleFactor ?: 1.0;

    _glHost = [[MVGLHostView alloc] initWithFrame:self.bounds];
    _glHost.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    _glHost.layer = _glLayer;     // layer first, then wantsLayer: a layer-hosting view
    _glHost.wantsLayer = YES;
    [self addSubview:_glHost];
}

- (void)mv_requestLayerDisplay {
    [_glLayer setNeedsDisplay];
}

- (void)mv_updateContentsScale {
    CGFloat scale = self.window.backingScaleFactor;
    if (scale <= 0) scale = NSScreen.mainScreen.backingScaleFactor ?: 1.0;
    if (_glLayer.contentsScale != scale) _glLayer.contentsScale = scale;
}

// Backing scale changes (Retina <-> non-Retina display) resize the drawable without a bounds change.
- (void)viewDidChangeBackingProperties {
    [super viewDidChangeBackingProperties];
    [self mv_updateContentsScale];
    [self mv_requestLayerDisplay];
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
        case 124: [self mv_userLoadIndex:_cycle->next() smooth:smooth]; return;       // right arrow
        case 123: [self mv_userLoadIndex:_cycle->previous() smooth:smooth]; return;   // left arrow
        default: break;
    }
    NSString *chars = event.charactersIgnoringModifiers.lowercaseString;
    if ([chars isEqualToString:@"r"]) {
        [self mv_userLoadIndex:_cycle->random() smooth:smooth];
    } else if ([chars isEqualToString:@"l"]) {
        g_presetLocked = !g_presetLocked;
        _cycle->setLocked(g_presetLocked);
        [self mv_flashText:g_presetLocked ? @"Preset locked" : @"Preset unlocked"];
    } else {
        [super keyDown:event];
    }
}

#pragma mark - Active renderer

- (void)setActiveRenderer:(BOOL)active {
    BOOL activating = active && !_isActiveRenderer;
    _isActiveRenderer = active;
    if (activating) [self mv_adoptSharedPreset];
    [self mv_updateRenderState];
}

// Main thread. The preset follows the renderer: a view taking over shows the shared
// current preset (MVLastPreset, recorded by every load) with an instant switch, continues
// the cycle from there and adopts the shared lock. Inactive views never load presets.
- (void)mv_adoptSharedPreset {
    if (_shutDown || !_cycle || _cycle->empty()) return;
    _cycle->setLocked(g_presetLocked);
    [self mv_importShown];
    NSString *shared = MVLastPreset();
    int idx = _cycle->indexOf(shared.UTF8String ?: "");
    BOOL adopt = idx >= 0 && milk::shouldAdoptSharedPreset((_currentPresetPath ?: @"").UTF8String ?: "",
                                                           shared.UTF8String ?: "") &&
                 _cycle->setCurrent(idx);
    if (!adopt && !_needsInitialLoad) return;
    if (!_pm) {
        _needsInitialLoad = YES;   // the first layer draw creates projectM and loads it
        return;
    }
    _needsInitialLoad = NO;
    [self mv_loadIndex:_cycle->current() smooth:NO];
}

#pragma mark - Layer callbacks (main thread)

- (void)mv_layerCreatedContext:(CGLContextObj)ctx {
    if (ctx == _cgl) return;
    NSString *reload = nil;
    if (_cgl) {
        if (_pm) reload = _currentPresetPath;
        [self mv_destroyProjectM];   // lives in the old context
        CGLReleaseContext(_cgl);
    }
    _cgl = CGLRetainContext(ctx);
    if (reload) {
        _currentPresetPath = nil;
        _needsInitialLoad = YES;     // reloaded once projectM exists in the new context
    }
}

- (void)mv_layerReleasingContext:(CGLContextObj)ctx {
    if (ctx != _cgl) return;
    if (_pm && _currentPresetPath) _needsInitialLoad = YES;
    _currentPresetPath = nil;
    [self mv_destroyProjectM];
    CGLReleaseContext(_cgl);
    _cgl = NULL;
}

- (BOOL)mv_layerCanDraw {
    if (_shutDown || g_mvShutDown.load()) return NO;
    switch ([self mv_currentState]) {
        case milk::RenderState::Render:
        case milk::RenderState::Settle: return YES;
        case milk::RenderState::Frozen: return _frozenFramePending;
        case milk::RenderState::Off: return _offClearPending;
    }
    return NO;
}

// Core Animation has made ctx current, locked it and bound its target framebuffer.
- (void)mv_layerDrawInContext:(CGLContextObj)ctx {
    if (_shutDown || g_mvShutDown.load()) return;
    if (ctx != _cgl) [self mv_layerCreatedContext:ctx];
    milk::RenderState state = [self mv_currentState];

    CGFloat scale = _glLayer.contentsScale > 0 ? _glLayer.contentsScale : 1.0;
    NSSize sz = _glLayer.bounds.size;
    size_t w = (size_t)MAX(sz.width * scale, 1.0), h = (size_t)MAX(sz.height * scale, 1.0);

    if (state == milk::RenderState::Off) {
        _offClearPending = NO;
        glClearColor(0, 0, 0, 1);
        glClear(GL_COLOR_BUFFER_BIT);
        return;
    }
    if (!_pm) [self mv_createProjectMWidth:w height:h];
    if (!_pm) {
        glClearColor(0, 0, 0, 1);
        glClear(GL_COLOR_BUFFER_BIT);
        return;
    }
    if (w != _pmWidth || h != _pmHeight) {
        _pmWidth = w;
        _pmHeight = h;
        projectm_set_window_size(_pm, w, h);
    }
    if (state == milk::RenderState::Frozen) _frozenFramePending = NO;
    [self mv_drawFrameWithState:state];
}

// Inside a layer draw (context current and locked).
- (void)mv_createProjectMWidth:(size_t)w height:(size_t)h {
    _pm = projectm_create();
    if (_pm) {
        projectm_set_preset_duration(_pm, kPresetDurationSeconds);
        [self mv_applyTransitionSettings];
        projectm_set_preset_switch_failed_event_callback(_pm, MVPresetSwitchFailed, (__bridge void *)self);
        projectm_set_preset_switch_requested_event_callback(_pm, MVPresetSwitchRequested, (__bridge void *)self);
        projectm_set_window_size(_pm, w, h);
        _pmWidth = w;
        _pmHeight = h;
        if (_scannedFolder) {
            const char *paths[] = { _scannedFolder.fileSystemRepresentation };
            projectm_set_texture_search_paths(_pm, paths, 1);
        }
    } else if (!g_mvShutDown.load()) {
        FB2K_console_formatter() << "[MilkVanced] projectM could not initialise OpenGL";
    }
    if (_pm && _needsInitialLoad) {
        // Load outside the layer draw: preset loads take the context lock themselves.
        __weak MVVisualizerView *weakSelf = self;
        dispatch_async(dispatch_get_main_queue(), ^{ [weakSelf mv_initialLoad]; });
    }
}

// Context current and locked (inside a layer draw, or under ScopedCGL).
- (void)mv_applyTransitionSettings {
    if (!_pm) return;
    projectm_set_soft_cut_duration(_pm, MVBlendSeconds());
    projectm_set_hard_cut_enabled(_pm, MVChangeOnBeat() ? true : false);
    projectm_set_hard_cut_duration(_pm, [self mv_presetDueSeconds]);   // beats only count once a change is due
}

// When the current preset's change is due: interval + its random extra (MilkDrop 2 timing).
- (double)mv_presetDueSeconds {
    return milk::presetDueSeconds(MVAutoAdvanceSeconds(), MVAutoAdvanceRandomSeconds(), _presetRandomUnit);
}

- (void)mv_initialLoad {
    if (_shutDown || !_pm || !_needsInitialLoad || !_cycle || _cycle->empty()) return;
    _needsInitialLoad = NO;
    [self mv_loadIndex:_cycle->current() smooth:NO];
}

// Rebuilds projectM's texture manager (GL calls), so the context must be current.
- (void)mv_applyTextureSearchPath {
    if (!_cgl || !_pm || !_scannedFolder) return;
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
    BOOL changed = ((int)state != _lastState);
    _lastState = (int)state;
    _feed.pulling = (state == milk::RenderState::Render);
    switch (state) {
        case milk::RenderState::Render:
        case milk::RenderState::Settle:
            _frozenShown = NO;
            _dimView.hidden = YES;
            [self mv_startLink];
            if (changed) [self mv_requestLayerDisplay];
            break;
        case milk::RenderState::Off:
            _frozenShown = NO;
            [self mv_stopLink];
            if (changed) {
                _offClearPending = YES;   // one black frame, so a later show never flashes a stale one
                [self mv_requestLayerDisplay];
            }
            break;
        case milk::RenderState::Frozen:
            [self mv_freeze];
            break;
    }
}

- (void)mv_startLink {
    if (_linkRunning) return;
    if (!_link) {
        if (CVDisplayLinkCreateWithActiveCGDisplays(&_link) != kCVReturnSuccess) {
            _link = NULL;
            return;
        }
        if (!_linkCtx) _linkCtx = new LinkContext();
        _linkCtx->view = self;
        CVDisplayLinkSetOutputCallback(_link, MVDisplayLinkCallback, _linkCtx);
        [self mv_pointLinkAtScreen];
    }
    _linkRunning = (CVDisplayLinkStart(_link) == kCVReturnSuccess);
}

- (void)mv_pointLinkAtScreen {
    if (!_link) return;
    NSNumber *screenNumber = self.window.screen.deviceDescription[@"NSScreenNumber"];
    if (screenNumber) CVDisplayLinkSetCurrentCGDisplay(_link, (CGDirectDisplayID)screenNumber.unsignedIntValue);
}

- (void)mv_stopLink {
    if (_linkRunning && _link) CVDisplayLinkStop(_link);
    _linkRunning = NO;
}

// Main thread, state is Frozen: stop the clock, show the dim overlay and request one final display.
- (void)mv_freeze {
    [self mv_stopLink];
    if (_frozenShown) return;
    _frozenShown = YES;
    _dimView.hidden = NO;
    _frozenFramePending = YES;
    [self mv_requestLayerDisplay];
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
            [s mv_requestLayerDisplay];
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

// Inside a layer draw (context current and locked, target framebuffer bound).
// Feeds audio (or silence) and renders one frame; the layer flushes.
- (void)mv_drawFrameWithState:(milk::RenderState)state {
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
                                                    usingBlock:^(NSNotification *) {
                MVVisualizerView *s = weakSelf;
                [s mv_updateRenderState];
                if (s.onVisibilityChanged) s.onVisibilityChanged();
            }]];
        }
        [_windowObservers addObject:[nc addObserverForName:NSWindowDidChangeScreenNotification object:w
                                                     queue:[NSOperationQueue mainQueue]
                                                usingBlock:^(NSNotification *) { [weakSelf mv_screenChanged]; }]];
        _housekeeping = [NSTimer timerWithTimeInterval:kHousekeepingInterval repeats:YES block:^(NSTimer *) {
            [weakSelf mv_housekeeping];
        }];
        [[NSRunLoop mainRunLoop] addTimer:_housekeeping forMode:NSRunLoopCommonModes];
        [self mv_updateContentsScale];
        [self mv_pointLinkAtScreen];
        if (_isActiveRenderer) [w makeFirstResponder:self];
    }
    [self mv_updateRenderState];
    if (_onVisibilityChanged) _onVisibilityChanged();
}

- (void)viewDidHide {
    [super viewDidHide];
    [self mv_updateRenderState];
    if (_onVisibilityChanged) _onVisibilityChanged();
}

- (void)viewDidUnhide {
    [super viewDidUnhide];
    [self mv_updateRenderState];
    if (_onVisibilityChanged) _onVisibilityChanged();
}

- (void)mv_screenChanged {
    [self mv_pointLinkAtScreen];
    [self mv_updateContentsScale];
    [self mv_requestLayerDisplay];
    [self mv_updateRenderState];
}

- (void)mv_housekeeping {
    if (_shutDown) return;
    if (![self mv_isAnimating] || !_cycle || _cycle->empty()) return;
    _secondsOnPreset += kHousekeepingInterval;
    MVSaveShown(false);
    if (_cycle->shouldAutoAdvance(_secondsOnPreset, milk::autoAdvanceDeadline([self mv_presetDueSeconds], MVChangeOnBeat())))
        [self mv_loadIndex:_cycle->next() smooth:YES];
}

#pragma mark - Presets

- (void)reloadPresets {
    if (_shutDown || g_mvShutDown.load()) return;
    NSString *folder = MVEnsurePresetFolder();
    _scannedFolder = folder;
    NSUInteger generation = ++_scanGeneration;
    NSString *shownPath = MVShownFilePath();
    BOOL wantFeatures = MVSimilarPresets() && MVSimilarBy() == MVSimilarBySettings;
    __weak MVVisualizerView *weakSelf = self;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        auto paths = std::make_shared<std::vector<std::string>>();
        milk::TextureIndex textures;
        NSURL *root = [NSURL fileURLWithPath:folder isDirectory:YES];
        NSDirectoryEnumerator *e = [[NSFileManager defaultManager]
                       enumeratorAtURL:root
            includingPropertiesForKeys:@[NSURLIsRegularFileKey]
                               options:NSDirectoryEnumerationSkipsHiddenFiles
                          errorHandler:^BOOL(NSURL *, NSError *) { return YES; }];
        for (NSURL *url in e) {
            NSString *ext = url.pathExtension.lowercaseString;
            BOOL preset = [ext isEqualToString:@"milk"] || [ext isEqualToString:@"prjm"];
            const char *p = url.path.UTF8String;
            if (!p) continue;
            std::string texBase = preset ? std::string() : milk::textureBaseName(p);
            if (!preset && texBase.empty()) continue;
            NSNumber *isFile = nil;
            [url getResourceValue:&isFile forKey:NSURLIsRegularFileKey error:nil];
            if (!isFile.boolValue) continue;
            if (preset) paths->push_back(p);
            else textures.add(texBase);   // same files projectM's texture search finds
        }
        auto r = std::make_shared<ScanResult>();
        r->paths = std::make_shared<std::vector<std::string>>(milk::sortPresetPaths(std::move(*paths)));
        std::string folderUTF8 = folder.UTF8String ?: "";
        r->hashes = milk::presetPathHashes(*r->paths, folderUTF8);
        r->folderHash = milk::fnv1a64(folderUTF8);
        NSData *file = [NSData dataWithContentsOfFile:shownPath];
        if (file.length) milk::deserializeShown(std::string((const char *)file.bytes, file.length), r->folderHash, r->stored);

        // One read per preset: missing textures (whole file) and, when wanted, settings features.
        const auto &list = *r->paths;
        r->missingTextures.assign(list.size(), false);
        std::vector<milk::PresetFeatures> feats(wantFeatures ? list.size() : 0);
        std::string buf;
        for (size_t i = 0; i < list.size(); i++) {
            if (g_mvShutDown.load()) return;
            if (!MVReadPreset(list[i], buf, milk::kTextureCheckMaxBytes)) continue;
            r->missingTextures[i] = milk::presetNeedsMissingTexture(buf, textures);
            if (wantFeatures)
                feats[i] = milk::parsePresetFeatures(buf.size() > milk::kFeatureReadBytes ? buf.substr(0, milk::kFeatureReadBytes) : buf);
        }
        if (wantFeatures) r->features = milk::normalizePresetFeatures(feats);
        dispatch_async(dispatch_get_main_queue(), ^{
            [weakSelf mv_applyScan:r generation:generation folder:folder];
        });
    });
}

- (void)mv_applyScan:(std::shared_ptr<ScanResult>)r
          generation:(NSUInteger)generation
              folder:(NSString *)folder {
    if (generation != _scanGeneration || _shutDown || g_mvShutDown.load()) return;
    [self mv_applyTextureSearchPath];

    uint32_t seed = (uint32_t)(uint64_t)([NSDate date].timeIntervalSince1970 * 1000.0);
    auto sorted = r->paths;
    _cycle = std::make_unique<milk::PresetCycle>(*sorted, seed);
    size_t skipped = _cycle->setExcluded(r->missingTextures);
    if (skipped > 0)
        FB2K_console_formatter() << "[MilkVanced] Skipping " << (unsigned)skipped << " presets with missing textures";
    if (!r->features.empty()) _cycle->setFeatures(std::move(r->features), milk::kFeatureCount);
    _shuffle = MVShuffle();
    _cycle->setShuffle(_shuffle);
    _cycle->setSimilar(MVSimilarPresets());
    _cycle->setSimilarBySettings(MVSimilarBy() == MVSimilarBySettings);
    _cycle->setLocked(g_presetLocked);
    _scanPaths = sorted;
    _featuresPending = NO;
    _pathHashes = std::make_shared<std::vector<uint64_t>>(std::move(r->hashes));
    _folderHash = r->folderHash;
    if (!g_shown.loaded || g_shown.folderHash != _folderHash) {
        // First list for this folder: take the file (empty when it was for another folder).
        g_shown.loaded = true;
        g_shown.folderHash = _folderHash;
        g_shown.hashes = r->stored;
        g_shown.dirty = false;
    }
    [self mv_importShown];
    [self mv_requestFeaturesIfNeeded];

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
    int idx;
    if (last >= 0 && _cycle->setCurrent(last)) idx = last;
    else if (last >= 0 && _cycle->isExcluded(last)) idx = _cycle->skipFailed(last);   // next usable one
    else idx = _shuffle ? _cycle->randomAny() : _cycle->current();
    if (!_pm || !_isActiveRenderer) {
        _needsInitialLoad = YES;   // the first layer draw creates projectM and loads it
        return;
    }
    [self mv_loadIndex:idx smooth:(_currentPresetPath != nil)];
}

// Similar-by-settings: reads the start of every preset on a background queue and
// hands the normalised feature table to the cycle. Until then it uses folders.
- (void)mv_requestFeaturesIfNeeded {
    if (!_cycle || _cycle->empty() || _cycle->hasFeatures() || _featuresPending || !_scanPaths) return;
    if (!_cycle->similar() || !_cycle->similarBySettings()) return;
    _featuresPending = YES;
    NSUInteger generation = _scanGeneration;
    auto paths = _scanPaths;
    __weak MVVisualizerView *weakSelf = self;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        uint64_t t0 = mach_absolute_time();
        std::vector<milk::PresetFeatures> feats(paths->size());
        std::string buf;
        for (size_t i = 0; i < paths->size(); i++) {
            if (g_mvShutDown.load()) return;
            FILE *f = fopen((*paths)[i].c_str(), "rb");
            if (!f) continue;   // neutral row
            buf.resize(milk::kFeatureReadBytes);
            size_t n = fread(&buf[0], 1, buf.size(), f);
            fclose(f);
            buf.resize(n);
            feats[i] = milk::parsePresetFeatures(buf);
        }
        auto table = std::make_shared<std::vector<float>>(milk::normalizePresetFeatures(feats));
        mach_timebase_info_data_t tb;
        mach_timebase_info(&tb);
        double ms = (double)(mach_absolute_time() - t0) * tb.numer / tb.denom / 1.0e6;
        size_t count = paths->size();
        dispatch_async(dispatch_get_main_queue(), ^{
            MVVisualizerView *strongSelf = weakSelf;
            if (strongSelf) [strongSelf mv_applyFeatures:table generation:generation count:count ms:ms];
        });
    });
}

- (void)mv_applyFeatures:(std::shared_ptr<std::vector<float>>)table
              generation:(NSUInteger)generation
                   count:(size_t)count
                      ms:(double)ms {
    if (generation != _scanGeneration || _shutDown || g_mvShutDown.load()) return;   // a rescan took over
    _featuresPending = NO;
    if (!_cycle || _cycle->size() != count) return;
    _cycle->setFeatures(std::move(*table), milk::kFeatureCount);
    FB2K_console_formatter() << "[MilkVanced] Preset settings read for " << (unsigned)count
                             << " presets in " << (unsigned)llround(ms) << " ms";
}

// Shared shown set -> this view's cycle (same folder only).
- (void)mv_importShown {
    if (!_cycle || !_pathHashes || !g_shown.loaded || g_shown.folderHash != _folderHash) return;
    _cycle->setShown(milk::mapShownHashes(*_pathHashes, g_shown.hashes));
    _exportedShownVersion = _cycle->shownVersion();
}

// This view's cycle -> shared shown set, saved within kShownSaveInterval.
- (void)mv_exportShown {
    if (!_cycle || !_pathHashes || !g_shown.loaded || g_shown.folderHash != _folderHash) return;
    if (_cycle->shownVersion() == _exportedShownVersion) return;
    _exportedShownVersion = _cycle->shownVersion();
    g_shown.hashes = milk::shownHashesFor(*_pathHashes, _cycle->shownIndices());
    g_shown.dirty = true;
    MVSaveShown(false);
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
    if (_cycle) {
        _cycle->setSimilar(MVSimilarPresets());
        _cycle->setSimilarBySettings(MVSimilarBy() == MVSimilarBySettings);
        [self mv_requestFeaturesIfNeeded];
    }
    if (_cgl && _pm) {
        ScopedCGL lock(_cgl);
        [self mv_applyTransitionSettings];
    }
}

// Key-triggered load: blends over MilkDrop's shorter user blend time.
- (void)mv_userLoadIndex:(int)idx smooth:(BOOL)smooth {
    _userBlend = YES;
    [self mv_loadIndex:idx smooth:smooth];
    _userBlend = NO;
}

// Main thread (outside a layer draw). Loads idx, skipping presets that fail to load.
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

// Main thread (outside a layer draw). Returns NO when projectM reported the load as failed.
- (BOOL)mv_loadPath:(NSString *)path smooth:(BOOL)smooth {
    if (!_cgl || !_pm) return NO;
    ScopedCGL lock(_cgl);
    _syncFailed = NO;
    _syncFailMessage = nil;
    _loadingSync = YES;
    // projectM reads the soft-cut duration when the transition starts (inside this load).
    projectm_set_soft_cut_duration(_pm, _userBlend ? milk::kUserBlendSeconds : MVBlendSeconds());
    projectm_load_preset_file(_pm, path.fileSystemRepresentation, smooth ? true : false);
    _loadingSync = NO;
    return !_syncFailed;
}

- (void)mv_presetDidLoad:(NSString *)path {
    _currentPresetPath = path;
    [self mv_exportShown];
    _secondsOnPreset = 0;
    _presetRandomUnit = arc4random_uniform(1000001) / 1000000.0;
    if (_cgl && _pm) {
        ScopedCGL lock(_cgl);
        projectm_set_hard_cut_duration(_pm, [self mv_presetDueSeconds]);
    }
    MVSetLastPreset(path);
    [self mv_flashText:path.lastPathComponent.stringByDeletingPathExtension];
    // A frozen view repaints its still frame with the new preset.
    if (!_linkRunning && [self mv_currentState] == milk::RenderState::Frozen) {
        _frozenFramePending = YES;
        [self mv_requestLayerDisplay];
    }
}

// Called by projectM under the CGL lock on the main thread: synchronously inside
// mv_loadPath, or for errors surfacing later during a layer draw.
- (void)mv_presetFailed:(const char *)file message:(const char *)message {
    if (_loadingSync) {
        _syncFailed = YES;
        _syncFailMessage = [NSString stringWithUTF8String:message ?: ""] ?: @"";
        return;
    }
    NSString *path = [NSString stringWithUTF8String:file ?: ""];
    __weak MVVisualizerView *weakSelf = self;
    dispatch_async(dispatch_get_main_queue(), ^{ [weakSelf mv_handleLateFailure:path]; });
}

// Called by projectM inside render_frame (main thread, during the layer draw). Preset
// loads take the context lock themselves, so the change is deferred to the next turn.
- (void)mv_presetSwitchRequested:(bool)isHardCut {
    if (!isHardCut) return;   // timed switches come from PresetCycle, not projectM
    __weak MVVisualizerView *weakSelf = self;
    dispatch_async(dispatch_get_main_queue(), ^{ [weakSelf mv_beatChange]; });
}

// A beat: blend to the next preset. Resets the auto-advance timer (mv_presetDidLoad).
- (void)mv_beatChange {
    if (_shutDown || g_mvShutDown.load() || !_cycle) return;
    if (!milk::acceptBeatChange(MVChangeOnBeat(), _isActiveRenderer && [self mv_isAnimating], !_cycle->empty(),
                                g_presetLocked, _secondsOnPreset, [self mv_presetDueSeconds]))
        return;
    [self mv_loadIndex:_cycle->next() smooth:YES];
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
    MVSaveShown(true);
    for (MVVisualizerView *view in g_liveViews.allObjects) [view mv_shutdown];
}
