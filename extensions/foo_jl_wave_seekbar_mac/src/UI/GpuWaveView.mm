//
//  GpuWaveView.mm
//  foo_wave_seekbar_mac
//

#import "GpuWaveView.h"

#import <QuartzCore/QuartzCore.h>

#include <algorithm>
#include <atomic>
#include <cmath>

#include "GpuEngine.h"

using namespace waveseek::gpu;

namespace {

constexpr CFTimeInterval kMinFrameInterval = 1.0 / 60.0 - 0.0025;   // 60 a second at most
constexpr CFTimeInterval kSettleTime = 3.0;      // frames after the last change while paused
constexpr CFTimeInterval kResizeQuiet = 0.1;     // a new size is taken once it stands still
constexpr double kMaxStep = 0.05;                // seconds a design moves on in one frame
constexpr double kMaxDrift = 0.15;               // seconds the clock smooths out
constexpr CFTimeInterval kSeekGuard = 1.0;       // positions from before a seek may still arrive
constexpr int kMaxUnfinishedFrames = 2;
constexpr int kMaxErrors = 3;                    // GPU errors in a row; one can be another app's doing
constexpr CGFloat kMinWidth = 64, kMinHeight = 16;   // pixels; below that only the background

using Color = std::array<float, 3>;

// Lets background work find the view again, on the main thread only. A weak
// reference would do that too, but copying one on another thread can make that
// thread the one that deallocates the view.
struct OwnerLink {
    __unsafe_unretained GpuWaveView *view = nil;
};

Color linearColor(NSColor *color, Color fallback) {
    static NSColorSpace *space = [] {
        CGColorSpaceRef cg = CGColorSpaceCreateWithName(kCGColorSpaceLinearSRGB);
        NSColorSpace *s = cg ? [[NSColorSpace alloc] initWithCGColorSpace:cg] : nil;
        CGColorSpaceRelease(cg);
        return s;
    }();
    NSColor *c = space ? [color colorUsingColorSpace:space] : nil;
    if (!c || c.numberOfComponents != 4) return fallback;
    CGFloat v[4];
    [c getComponents:v];
    return {{(float)std::clamp(v[0], 0.0, 1.0), (float)std::clamp(v[1], 0.0, 1.0), (float)std::clamp(v[2], 0.0, 1.0)}};
}

float luminance(const Color& c) { return 0.2126f * c[0] + 0.7152f * c[1] + 0.0722f * c[2]; }

}  // namespace

@interface GpuWaveView ()
- (void)failed:(NSString *)message generation:(uint64_t)generation;
- (void)compiled:(ProgramPtr)program error:(const std::string &)error generation:(uint64_t)generation;
- (void)tickAt:(CFTimeInterval)now;
@end

namespace {

// What outlives the view while frames are in flight: the layer, the queues and
// the renderer. Used on its own serial queue; the counters from any thread.
class RenderCore : public std::enable_shared_from_this<RenderCore> {
public:
    RenderCore(id<MTLDevice> device, CAMetalLayer *metalLayer, std::shared_ptr<OwnerLink> link)
        : owner(std::move(link)), layer(metalLayer), commandQueue([device newCommandQueue]), renderer(device),
          queue(dispatch_queue_create("com.foobar2000.foo-jl-wave-seekbar.gpu-render",
              dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL, QOS_CLASS_USER_INTERACTIVE, 0))) {}
    ~RenderCore() {
        // The last frame can end after the view, on Metal's thread; layers go on the main thread
        CAMetalLayer *last = layer;
        layer = nil;
        if (!NSThread.isMainThread) dispatch_async(dispatch_get_main_queue(), ^{ (void)last; });
    }

    bool usable() const { return commandQueue != nil; }
    bool behind() const { return busy.load() || unfinished.load() >= kMaxUnfinishedFrames; }
    void close() { closed = true; }

    // Main thread. No program or features: only the background.
    void submit(std::shared_ptr<const FrameInput> input, ProgramPtr program,
                std::shared_ptr<const TrackFeatures> features, uint64_t generation) {
        busy = true;
        auto self = shared_from_this();
        dispatch_async(queue, ^{
            @autoreleasepool { self->render(*input, program, features, generation); }
            self->busy = false;
        });
    }

private:
    void report(const std::string& message, uint64_t generation) {
        if (closed || failedGeneration.exchange(generation) == generation) return;
        auto link = owner;
        NSString *text = [NSString stringWithUTF8String:message.c_str()] ?: @"GPU error";
        dispatch_async(dispatch_get_main_queue(), ^{ [link->view failed:text generation:generation]; });
    }

    void render(const FrameInput& input, const ProgramPtr& program,
                const std::shared_ptr<const TrackFeatures>& features, uint64_t generation) {
        if (closed || failedGeneration == generation) return;
        if (startOver.exchange(false)) renderer.reset();
        id<CAMetalDrawable> drawable = [layer nextDrawable];
        id<MTLCommandBuffer> commands = [commandQueue commandBuffer];
        if (!drawable || !commands) return;         // a later frame will do
        if (program && features) {
            std::string error;
            if (!renderer.encode(commands, drawable.texture, program, features, input, error)) {
                report(error, generation);
                return;
            }
        } else {
            MTLRenderPassDescriptor *pass = [MTLRenderPassDescriptor renderPassDescriptor];
            pass.colorAttachments[0].texture = drawable.texture;
            pass.colorAttachments[0].loadAction = MTLLoadActionClear;
            pass.colorAttachments[0].storeAction = MTLStoreActionStore;
            pass.colorAttachments[0].clearColor = MTLClearColorMake(input.background[0], input.background[1], input.background[2], 1);
            [[commands renderCommandEncoderWithDescriptor:pass] endEncoding];
        }
        ++unfinished;
        auto self = shared_from_this();
        [commands addCompletedHandler:^(id<MTLCommandBuffer> done) {
            --self->unfinished;
            if (done.status != MTLCommandBufferStatusError) { self->errors = 0; return; }
            self->startOver = true;         // what the frame left behind cannot be trusted
            if (++self->errors >= kMaxErrors)
                self->report(std::string("GPU error: ") + (done.error.localizedDescription.UTF8String ?: "unknown"), generation);
        }];
        [commands presentDrawable:drawable];
        [commands commit];
    }

    std::shared_ptr<OwnerLink> owner;
    CAMetalLayer *layer;
    id<MTLCommandQueue> commandQueue;
    Renderer renderer;
    dispatch_queue_t queue;
    std::atomic<bool> busy{false}, closed{false}, startOver{false};
    std::atomic<int> unfinished{0}, errors{0};
    std::atomic<uint64_t> failedGeneration{0};      // its error is reported; it draws no more
};

}  // namespace

// A display link retains its target; this keeps it from retaining the view.
@interface GpuWaveDisplayLinkTarget : NSObject
@property (nonatomic, weak) GpuWaveView *view;
- (void)displayLinkFired:(CADisplayLink *)link API_AVAILABLE(macos(14.0));
@end

@implementation GpuWaveDisplayLinkTarget
- (void)displayLinkFired:(CADisplayLink *)link {
    [self.view tickAt:link.targetTimestamp];
}
@end

@implementation GpuWaveView {
    CAMetalLayer *_metalLayer;
    std::shared_ptr<OwnerLink> _link;
    std::shared_ptr<RenderCore> _core;
    std::string _unusable;              // why there is no core
    id _displayLink;                    // CADisplayLink (macOS 14+); otherwise _timer
    NSTimer *_timer;
    BOOL _shutdown, _failed;

    // The design. _wanted holds the latest request's number, so that a compile
    // that was overtaken is skipped or dropped.
    std::string _slug;                  // asked for
    std::vector<float> _slugParams;
    ProgramPtr _program;                // drawn
    std::array<float, kMaxParams> _params;
    BOOL _compiling;
    uint64_t _generation, _programGeneration;   // of the request, and of the design drawn
    std::shared_ptr<std::atomic<uint64_t>> _wanted;

    std::shared_ptr<const TrackFeatures> _features;
    BOOL _blankShown;                   // the background is up; nothing more to draw

    // The clock
    double _position, _reported;
    CFTimeInterval _reportedAt, _seekAt;
    double _sinceSeek, _seekFrom, _seekTo;     // seconds
    BOOL _playing;
    CFTimeInterval _lastTick, _lastFrame, _activeUntil;

    CGSize _drawnSize;                  // of the drawable, pixels
    CGFloat _drawnScale;                // drawable pixels per point
    CFTimeInterval _resizedAt;

    BOOL _mouseInside;
    NSPoint _mouse;
    double _hover;
    Color _background, _accent, _hot;
    double _bpm, _anchor;
    std::array<float, kLiveBands> _bands;
    std::array<float, kLiveSamples * 2> _samples;
}

- (instancetype)initWithFrame:(NSRect)frame {
    self = [super initWithFrame:frame];
    if (self) [self setUp];
    return self;
}

- (instancetype)initWithCoder:(NSCoder *)coder {
    self = [super initWithCoder:coder];
    if (self) [self setUp];
    return self;
}

- (void)setUp {
    const FrameInput defaults;
    _background = defaults.background;
    _accent = defaults.accent;
    _hot = defaults.hot;
    _params = {};
    _bands = {};
    _samples = {};
    _sinceSeek = 1000;
    _seekAt = -1000;
    _wanted = std::make_shared<std::atomic<uint64_t>>(0);
    _link = std::make_shared<OwnerLink>();
    _link->view = self;

    _metalLayer = [CAMetalLayer layer];
    _metalLayer.pixelFormat = kScreenFormat;
    CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceExtendedLinearSRGB);
    _metalLayer.colorspace = space;
    CGColorSpaceRelease(space);
    _metalLayer.wantsExtendedDynamicRangeContent = YES;     // small highlights go a little above white
    _metalLayer.opaque = YES;
    _metalLayer.contentsGravity = kCAGravityResize;
    id<MTLDevice> device = sharedDevice(&_unusable);
    if (device) {
        _metalLayer.device = device;
        _core = std::make_shared<RenderCore>(device, _metalLayer, _link);
        if (!_core->usable()) {
            _core.reset();
            _unusable = "Metal gave no command queue";
        }
    }
    self.wantsLayer = YES;
    self.layerContentsRedrawPolicy = NSViewLayerContentsRedrawNever;
    self.layerContentsPlacement = NSViewLayerContentsPlacementScaleAxesIndependently;
}

- (void)dealloc {
    if (_link) _link->view = nil;
    if (_wanted) ++*_wanted;
    if (_core) _core->close();
    [NSNotificationCenter.defaultCenter removeObserver:self];
    [self stopTicking];
}

- (void)shutdown {
    _shutdown = YES;
    ++*_wanted;
    if (_core) _core->close();
    self.liveData = nil;
    [self stopTicking];
}

#pragma mark - View

- (CALayer *)makeBackingLayer { return _metalLayer; }
- (BOOL)isOpaque { return YES; }
- (NSView *)hitTest:(NSPoint)point { return nil; }

- (void)viewWillMoveToWindow:(NSWindow *)window {
    [super viewWillMoveToWindow:window];
    [NSNotificationCenter.defaultCenter removeObserver:self name:NSWindowDidChangeOcclusionStateNotification object:nil];
    if (window)
        [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(occlusionChanged:)
                                                   name:NSWindowDidChangeOcclusionStateNotification object:window];
}

- (void)viewDidMoveToWindow {
    [super viewDidMoveToWindow];
    [self stopTicking];                 // the link belongs to the old window's screen
    [self sizeChanged];
}

- (void)occlusionChanged:(NSNotification *)note { [self touch]; }
- (void)viewDidHide { [super viewDidHide]; [self updateTicking]; }
- (void)viewDidUnhide { [super viewDidUnhide]; [self touch]; }

- (void)setFrameSize:(NSSize)size {
    const BOOL same = NSEqualSizes(size, self.frame.size);
    [super setFrameSize:size];
    if (!same) [self sizeChanged];
}
- (void)viewDidChangeBackingProperties {
    [super viewDidChangeBackingProperties];
    [self sizeChanged];
}
- (void)viewDidEndLiveResize {
    [super viewDidEndLiveResize];
    [self sizeChanged];
}

- (void)sizeChanged {
    _resizedAt = CACurrentMediaTime();
    [self touch];
}

// The drawable follows the view once its size stands still; until then the last
// size is drawn and the layer stretches it. NO when the view is too small.
- (BOOL)fitDrawableAt:(CFTimeInterval)now {
    const CGFloat backing = self.window.backingScaleFactor > 0 ? self.window.backingScaleFactor : 1;
    const NSSize points = self.bounds.size;
    CGFloat w = points.width * backing, h = points.height * backing;
    if (!(w >= kMinWidth && h >= kMinHeight)) return NO;
    // Very large panels are drawn coarser
    const CGFloat shrink = std::min({(CGFloat)1, (CGFloat)kMaxTargetWidth / w, (CGFloat)kMaxTargetWidth / h,
                                     std::sqrt((CGFloat)kMaxTargetPixels / (w * h))});
    const CGSize size = CGSizeMake(std::max(kMinHeight, std::floor(w * shrink + 0.01)), std::max(kMinHeight, std::floor(h * shrink + 0.01)));
    if (CGSizeEqualToSize(size, _drawnSize) && _drawnScale == backing * shrink) return YES;
    if (_drawnSize.width > 0 && (self.inLiveResize || now - _resizedAt < kResizeQuiet)) return YES;
    _drawnSize = size;
    _drawnScale = backing * shrink;
    _metalLayer.drawableSize = size;
    return YES;
}

#pragma mark - Input

- (void)setDesign:(const std::string &)slug params:(const std::vector<float> &)params {
    if (_shutdown) return;
    _slugParams = params;
    if (slug == _slug && !_failed) {
        if (!_compiling) [self setParams:params];
        return;
    }
    _slug = slug;
    _failed = NO;
    _compiling = YES;
    const uint64_t generation = ++*_wanted;
    _generation = generation;
    auto link = _link;
    if (!_core) {
        const std::string reason = _unusable;
        dispatch_async(dispatch_get_main_queue(), ^{ [link->view compiled:nullptr error:reason generation:generation]; });
        return;
    }
    auto wanted = _wanted;
    compileProgramAsync(slug, [wanted, generation] { return wanted->load() == generation; },
                        [link, generation](ProgramPtr program, const std::string& error) {
                            [link->view compiled:program error:error generation:generation];
                        });
}

- (void)compiled:(ProgramPtr)program error:(const std::string &)error generation:(uint64_t)generation {
    if (_shutdown || generation != _generation) return;
    _compiling = NO;
    if (!program) {
        [self failed:[NSString stringWithUTF8String:error.c_str()] ?: @"unknown error" generation:generation];
        return;
    }
    _program = program;
    _programGeneration = generation;
    _params = {};
    [self setParams:_slugParams];
    [self touch];
}

- (void)failed:(NSString *)message generation:(uint64_t)generation {
    if (_shutdown || _failed) return;
    if (generation != _generation) {        // of the previous design; the new one gets its chance
        if (generation == _programGeneration) _program = nullptr;
        [self touch];
        return;
    }
    _failed = YES;
    _program = nullptr;
    [self stopTicking];
    if (self.onFailure) self.onFailure(message);
}

- (void)setParams:(const std::vector<float> &)params {
    _slugParams = params;
    if (_compiling || !_program) return;            // taken when the design is there
    const Design* design = findDesign(_slug);
    std::array<float, kMaxParams> values{};
    for (size_t i = 0; design && i < design->params.size(); ++i)
        values[i] = i < params.size() && std::isfinite(params[i]) ? params[i] : design->params[i].defaultValue;
    if (values == _params) return;
    _params = values;
    [self touch];
}

- (void)setFeatures:(std::shared_ptr<const TrackFeatures>)features {
    if (features && !features->isValid()) features = nullptr;
    if (features == _features) return;
    _features = std::move(features);
    _sinceSeek = 1000;
    if (!_features) _seekAt = -1000;   // another track: its positions are not from before a seek
    [self touch];
}

- (void)setPosition:(double)seconds playing:(BOOL)playing {
    if (!std::isfinite(seconds)) return;
    const CFTimeInterval now = CACurrentMediaTime();
    const BOOL toggled = playing != _playing;
    const BOOL stale = now - _seekAt < kSeekGuard && std::fabs(seconds - _position) > 0.5;
    if (!stale) {
        const BOOL moved = std::fabs(seconds - _position) > 0.001;
        _reported = seconds;
        _reportedAt = now;
        if (!playing || ![self isTicking]) _position = seconds;
        if (moved && !playing) [self touch];
    }
    _playing = playing;
    if (toggled) {
        if (playing && stale) { _reported = _position; _reportedAt = now; }
        [self touch];
    }
}

- (void)seekFrom:(double)from to:(double)to {
    if (!std::isfinite(from) || !std::isfinite(to)) return;
    const CFTimeInterval now = CACurrentMediaTime();
    const BOOL again = now - _seekAt < kSeekGuard && std::fabs(to - _seekTo) < 0.1;
    if (!again) {
        _seekFrom = from;
        _sinceSeek = 0;
        _seekAt = now;
        _seekTo = to;
        [self jumpTo:to];
    }
}

- (void)jumpTo:(double)seconds {
    if (!std::isfinite(seconds)) return;
    _position = _reported = seconds;
    _reportedAt = CACurrentMediaTime();
    [self touch];
}

- (void)setMousePoint:(NSPoint)point {
    if (_mouseInside && NSEqualPoints(point, _mouse)) return;
    _mouseInside = YES;
    _mouse = point;
    [self touch];
}

- (void)clearMouse {
    if (!_mouseInside) return;
    _mouseInside = NO;
    [self touch];
}

- (void)setBackgroundColor:(NSColor *)background waveColor:(NSColor *)wave highlightColor:(NSColor *)highlight {
    __block Color bg, accent, hot;
    [self.effectiveAppearance performAsCurrentDrawingAppearance:^{
        bg = linearColor(background, self->_background);
        accent = linearColor(wave, self->_accent);
        const Color orange = luminance(bg) < 0.18f ? Color{{1.0f, 0.42f, 0.10f}} : Color{{0.85f, 0.18f, 0.02f}};
        hot = highlight ? linearColor(highlight, orange) : orange;
    }];
    if (bg == _background && accent == _accent && hot == _hot) return;
    _background = bg;
    _accent = accent;
    _hot = hot;
    [self touch];
}

- (void)setBeatGridBpm:(double)bpm anchor:(double)anchor {
    if (bpm == _bpm && anchor == _anchor) return;
    _bpm = bpm;
    _anchor = anchor;
    [self touch];
}

#pragma mark - Frames

- (BOOL)isTicking { return _displayLink != nil || _timer != nil; }

- (BOOL)isShown {
    NSWindow *window = self.window;
    return window && !self.hiddenOrHasHiddenAncestor && (window.occlusionState & NSWindowOcclusionStateVisible);
}

- (BOOL)shouldTickAt:(CFTimeInterval)now {
    if (_shutdown || _failed || !_core || ![self isShown]) return NO;
    if (!_program || !_features) return !_blankShown;
    return _playing || now < _activeUntil;
}

// Something changed: draw, and while paused go on until it has settled.
- (void)touch {
    _activeUntil = CACurrentMediaTime() + kSettleTime;
    _blankShown = NO;
    [self updateTicking];
}

- (void)updateTicking {
    if (![self shouldTickAt:CACurrentMediaTime()]) { [self stopTicking]; return; }
    if ([self isTicking]) return;
    _lastTick = _lastFrame = 0;
    if (_playing) _position = _reported + (CACurrentMediaTime() - _reportedAt);     // the clock stood still meanwhile
    if (@available(macOS 14.0, *)) {
        GpuWaveDisplayLinkTarget *target = [[GpuWaveDisplayLinkTarget alloc] init];
        target.view = self;
        CADisplayLink *link = [self displayLinkWithTarget:target selector:@selector(displayLinkFired:)];
        link.preferredFrameRateRange = CAFrameRateRangeMake(30, 60, 60);
        [link addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
        _displayLink = link;
        return;
    }
    __weak GpuWaveView *weakSelf = self;
    _timer = [NSTimer timerWithTimeInterval:1.0 / 60.0 repeats:YES block:^(NSTimer *timer) {
        GpuWaveView *view = weakSelf;
        if (view) [view tickAt:CACurrentMediaTime()];
        else [timer invalidate];
    }];
    [NSRunLoop.mainRunLoop addTimer:_timer forMode:NSRunLoopCommonModes];
}

- (void)stopTicking {
    [_displayLink invalidate];
    _displayLink = nil;
    [_timer invalidate];
    _timer = nil;
}

- (void)advanceClockTo:(CFTimeInterval)now {
    const double step = _lastTick > 0 ? std::clamp(now - _lastTick, 0.0, 0.25) : 0;
    _lastTick = now;
    _sinceSeek = std::min(_sinceSeek + step, 1000.0);
    _hover += ((_mouseInside ? 1 : 0) - _hover) * std::min(1.0, step * 10);
    if (_hover < 0.001) _hover = 0;
    if (_playing) {
        const double due = _reported + (now - _reportedAt), off = due - (_position + step);
        _position = std::fabs(off) > kMaxDrift ? due : _position + step + off * std::min(1.0, step * 3);
    }
}

- (void)tickAt:(CFTimeInterval)now {
    if (![self shouldTickAt:now]) { [self stopTicking]; return; }
    if (_lastFrame > 0 && now - _lastFrame < kMinFrameInterval) return;
    [self advanceClockTo:now];
    if (_core->behind()) return;
    const BOOL fits = [self fitDrawableAt:now];
    if (!fits && _drawnSize.width <= 0) return;     // never had a size to draw at

    auto input = std::make_shared<FrameInput>();
    input->background = _background;
    const BOOL draws = fits && _program && _features;
    if (!draws && _blankShown) return;
    if (draws) {
        if (_playing && self.liveData) self.liveData(_bands.data(), _samples.data());
        input->position = _position;
        input->dt = _lastFrame > 0 ? std::clamp(now - _lastFrame, 0.0, kMaxStep) : 1.0 / 60.0;
        input->sinceSeek = _sinceSeek;
        input->duration = _trackDuration;
        input->seekFrom = _seekFrom / (_trackDuration > 0 ? _trackDuration : _features->duration);
        input->playing = _playing;
        input->scale = (float)_drawnScale;
        if (_mouseInside || _hover > 0) {           // stays where it left while the hover fades
            const NSSize size = self.bounds.size;
            input->mouseX = (float)(_mouse.x / size.width * _drawnSize.width);
            input->mouseY = (float)((self.isFlipped ? _mouse.y : size.height - _mouse.y) / size.height * _drawnSize.height);
        }
        input->hover = (float)_hover;
        input->bpm = _bpm;
        input->beatAnchor = _anchor;
        input->accent = _accent;
        input->hot = _hot;
        input->dark = luminance(_background) < 0.18f;
        input->params = _params;
        input->liveSpec = _bands;
        input->liveWave = _samples;
    }
    _lastFrame = now;
    _core->submit(input, draws ? _program : nullptr, draws ? _features : nullptr, _program ? _programGeneration : _generation);
    if (!draws) _blankShown = YES;
}

@end
