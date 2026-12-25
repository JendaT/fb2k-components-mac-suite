//
//  GpuWaveView.mm
//  foo_wave_seekbar_mac
//

#import "GpuWaveView.h"

#import <QuartzCore/QuartzCore.h>

#include <algorithm>
#include <atomic>
#include <optional>

#include "GpuEngine.h"
#include "wave_seekbar/DesignViewModel.h"
#include "wave_seekbar/RenderGate.h"

using namespace jl::wave_seekbar;

namespace {

// Lets background work find the view again, on the main thread only. A weak
// reference would do that too, but copying one on another thread can make that
// thread the one that deallocates the view.
struct OwnerLink {
    __unsafe_unretained GpuWaveView *view = nil;
};

std::optional<LinearColour> linearColor(NSColor *color) {
    static NSColorSpace *space = [] {
        CGColorSpaceRef cg = CGColorSpaceCreateWithName(kCGColorSpaceLinearSRGB);
        NSColorSpace *s = cg ? [[NSColorSpace alloc] initWithCGColorSpace:cg] : nil;
        CGColorSpaceRelease(cg);
        return s;
    }();
    NSColor *c = space ? [color colorUsingColorSpace:space] : nil;
    if (!c || c.numberOfComponents != 4) return std::nullopt;
    CGFloat v[4];
    [c getComponents:v];
    return LinearColour{{(float)std::clamp(v[0], 0.0, 1.0), (float)std::clamp(v[1], 0.0, 1.0), (float)std::clamp(v[2], 0.0, 1.0)}};
}

// Errors that the same frame would bring again: the design hangs or reads
// where it must not, or this process may not use the GPU any more
bool isCertain(NSError *error) {
    if (![error.domain isEqualToString:MTLCommandBufferErrorDomain]) return false;
    switch ((MTLCommandBufferError)error.code) {
        case MTLCommandBufferErrorTimeout:
        case MTLCommandBufferErrorPageFault:
        case MTLCommandBufferErrorAccessRevoked:
        case MTLCommandBufferErrorNotPermitted: return true;
        default: return false;
    }
}

class ViewPlatform;

}  // namespace

@interface GpuWaveView ()
- (DesignViewModel &)model;
- (void)tickAt:(CFTimeInterval)now;
@end

namespace {

// What outlives the view while frames are in flight: the layer, the queues and
// the renderer. Used on its own serial queue; the gate from any thread.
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
    RenderGate gate;

    // Main thread
    void submit(std::shared_ptr<const DesignFrameJob> job) {
        gate.queued();
        auto self = shared_from_this();
        dispatch_async(queue, ^{
            @autoreleasepool { self->render(*job); }
            self->gate.encoded();
        });
    }

private:
    void report(const std::string& message, uint64_t generation) {
        if (!gate.reports(generation)) return;
        auto link = owner;
        dispatch_async(dispatch_get_main_queue(), ^{
            if (GpuWaveView *view = link->view) view.model.drawingFailed(message, generation);
        });
    }

    void render(const DesignFrameJob& job) {
        const auto start = gate.begin(job.generation);
        if (!start) return;
        if (start->reset) renderer.reset();
        id<CAMetalDrawable> drawable = [layer nextDrawable];
        id<MTLCommandBuffer> commands = [commandQueue commandBuffer];
        if (!drawable || !commands) return;         // a later frame will do
        if (job.design) {
            std::string error;
            if (gate.takesWarmUp() && !build(drawable.texture, job, *start)) return;
            if (!renderer.encode(commands, drawable.texture, job.design, job.features, job.input, error)) {
                report(error, job.generation);
                return;
            }
        } else {
            const LinearColour& background = job.input.background;
            MTLRenderPassDescriptor *pass = [MTLRenderPassDescriptor renderPassDescriptor];
            pass.colorAttachments[0].texture = drawable.texture;
            pass.colorAttachments[0].loadAction = MTLLoadActionClear;
            pass.colorAttachments[0].storeAction = MTLStoreActionStore;
            pass.colorAttachments[0].clearColor = MTLClearColorMake(background[0], background[1], background[2], 1);
            [[commands renderCommandEncoderWithDescriptor:pass] endEncoding];
        }
        [commands presentDrawable:drawable];
        commit(commands, job.generation, *start);
    }

    // Frames nobody sees, so that a design does not begin again before the
    // user's eyes: the last picture stays up meanwhile, a few tenths of a second.
    // False when one of them failed.
    bool build(id<MTLTexture> target, const DesignFrameJob& job, const RenderGate::Start& start) {
        FrameInput input = job.input;
        input.dt = 1.0 / 60.0;
        for (int i = 1; i <= RenderGate::kWarmUpFrames; ++i) @autoreleasepool {
            id<MTLCommandBuffer> commands = [commandQueue commandBuffer];
            std::string error;
            if (gate.closed() || !commands) return false;
            if (!renderer.encode(commands, target, job.design, job.features, input, error)) { report(error, job.generation); return false; }
            commit(commands, job.generation, start);
            if (i % RenderGate::kMaxUnfinishedFrames) continue;
            [commands waitUntilCompleted];
            if (!gate.stillGood(start)) return false;
        }
        return true;
    }

    void commit(id<MTLCommandBuffer> commands, uint64_t generation, RenderGate::Start start) {
        gate.committed();
        auto self = shared_from_this();
        [commands addCompletedHandler:^(id<MTLCommandBuffer> done) {
            const bool fine = done.status != MTLCommandBufferStatusError;
            if (self->gate.completed(start, fine, !fine && isCertain(done.error)))
                self->report(std::string("GPU error: ") + (done.error.localizedDescription.UTF8String ?: "unknown"), generation);
        }];
        [commands commit];
    }

    std::shared_ptr<OwnerLink> owner;
    CAMetalLayer *layer;
    id<MTLCommandQueue> commandQueue;
    Renderer renderer;
    dispatch_queue_t queue;
};

// What core's model asks of the view, which owns both
class ViewPlatform final : public DesignViewPlatform {
public:
    explicit ViewPlatform(GpuWaveView *owner) : view(owner), link(std::make_shared<OwnerLink>()), wanted(std::make_shared<std::atomic<uint64_t>>(0)) {
        link->view = owner;
    }
    ~ViewPlatform() override {
        link->view = nil;
        close();
        stopTicking();
    }
    // No frame and no compile is started any more
    void close() {
        ++*wanted;
        if (core) core->gate.close();
    }

    double now() override { return CACurrentMediaTime(); }
    Surface surface() override {
        const NSSize size = view.bounds.size;
        return {{size.width, size.height}, view.window.backingScaleFactor, (bool)view.inLiveResize, !view.isFlipped};
    }
    bool shown() override {
        NSWindow *window = view.window;
        return window && !view.hiddenOrHasHiddenAncestor && (window.occlusionState & NSWindowOcclusionStateVisible);
    }
    double screenRate() override { return (double)view.window.screen.maximumFramesPerSecond; }

    bool startTicking(double rate) override;
    void setRate(double rate) override;
    void stopTicking() override {
        [displayLink invalidate];
        displayLink = nil;
        [timer invalidate];
        timer = nil;
    }

    void compile(const std::string &design, uint64_t generation) override {
        *wanted = generation;
        auto to = link;
        if (!core) {
            const std::string reason = unusable;
            dispatch_async(dispatch_get_main_queue(), ^{
                if (GpuWaveView *owner = to->view) owner.model.compiled(nullptr, reason, generation);
            });
            return;
        }
        auto latest = wanted;
        compileProgramAsync(design, [latest, generation] { return latest->load() == generation; },
                            [to, generation](CompiledDesignPtr program, const std::string& error) {
                                if (GpuWaveView *owner = to->view) owner.model.compiled(program, error, generation);
                            });
    }
    void resizeTarget(PixelSize size) override { layer.drawableSize = CGSizeMake((CGFloat)size.width, (CGFloat)size.height); }
    void warmUp() override { core->gate.warmUp(); }
    bool behind() override { return core->gate.behind(); }
    void draw(std::shared_ptr<const DesignFrameJob> job) override { core->submit(std::move(job)); }
    bool readLive(float *bands, float *stereo) override { return view.liveData && view.liveData(bands, stereo); }
    void failed(const std::string &message) override {
        if (view.onFailure) view.onFailure([NSString stringWithUTF8String:message.c_str()] ?: @"unknown error");
    }

    __unsafe_unretained GpuWaveView *view;
    CAMetalLayer *layer = nil;
    std::shared_ptr<OwnerLink> link;
    std::shared_ptr<RenderCore> core;       // null: this Mac can't draw the designs
    std::string unusable;                   // why
    std::shared_ptr<std::atomic<uint64_t>> wanted;      // the latest request: an overtaken one is not compiled

private:
    id displayLink = nil;                   // CADisplayLink (macOS 14+); otherwise timer
    NSTimer *timer = nil;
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

namespace {

API_AVAILABLE(macos(14.0)) void setLinkRate(CADisplayLink *link, double rate) {
    link.preferredFrameRateRange = CAFrameRateRangeMake((float)std::min(30.0, rate), (float)rate, (float)rate);
}

bool ViewPlatform::startTicking(double rate) {
    if (@available(macOS 14.0, *)) {
        GpuWaveDisplayLinkTarget *target = [[GpuWaveDisplayLinkTarget alloc] init];
        target.view = view;
        CADisplayLink *made = [view displayLinkWithTarget:target selector:@selector(displayLinkFired:)];
        setLinkRate(made, rate);
        [made addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
        displayLink = made;
        return made != nil;
    }
    __weak GpuWaveView *weakView = view;
    timer = [NSTimer timerWithTimeInterval:1.0 / rate repeats:YES block:^(NSTimer *fired) {
        GpuWaveView *owner = weakView;
        if (owner) [owner tickAt:CACurrentMediaTime()];
        else [fired invalidate];
    }];
    [NSRunLoop.mainRunLoop addTimer:timer forMode:NSRunLoopCommonModes];
    return true;
}

void ViewPlatform::setRate(double rate) {
    if (@available(macOS 14.0, *)) {
        setLinkRate(displayLink, rate);
        return;
    }
    stopTicking();
    startTicking(rate);
}

}  // namespace

@implementation GpuWaveView {
    std::unique_ptr<ViewPlatform> _platform;
    std::unique_ptr<DesignViewModel> _model;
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
    _platform = std::make_unique<ViewPlatform>(self);
    CAMetalLayer *layer = [CAMetalLayer layer];
    layer.pixelFormat = kScreenFormat;
    CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceExtendedLinearSRGB);
    layer.colorspace = space;
    CGColorSpaceRelease(space);
    layer.wantsExtendedDynamicRangeContent = YES;     // small highlights go a little above white
    layer.opaque = YES;
    layer.contentsGravity = kCAGravityResize;
    _platform->layer = layer;
    id<MTLDevice> device = sharedDevice(&_platform->unusable);
    if (device) {
        layer.device = device;
        _platform->core = std::make_shared<RenderCore>(device, layer, _platform->link);
        if (!_platform->core->usable()) {
            _platform->core.reset();
            _platform->unusable = "Metal gave no command queue";
        }
    }
    _model = std::make_unique<DesignViewModel>(*_platform, _platform->core != nullptr);
    self.wantsLayer = YES;
    self.layerContentsRedrawPolicy = NSViewLayerContentsRedrawNever;
    self.layerContentsPlacement = NSViewLayerContentsPlacementScaleAxesIndependently;
}

- (void)dealloc {
    [NSNotificationCenter.defaultCenter removeObserver:self];
    if (_platform) _platform->close();
    if (_model) _model->shutdown();     // what AppKit still calls starts nothing
}

- (void)shutdown {
    _platform->close();
    self.liveData = nil;
    _model->shutdown();
}

- (DesignViewModel &)model { return *_model; }
- (void)tickAt:(CFTimeInterval)now { _model->tick(now); }
- (BOOL)isTicking { return _model->ticking(); }

#pragma mark - View

- (CALayer *)makeBackingLayer { return _platform->layer; }
- (BOOL)isOpaque { return YES; }
- (NSView *)hitTest:(NSPoint)point { return nil; }

- (void)viewWillMoveToWindow:(NSWindow *)window {
    [super viewWillMoveToWindow:window];
    NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
    [center removeObserver:self name:NSWindowDidChangeOcclusionStateNotification object:nil];
    [center removeObserver:self name:NSWindowDidChangeScreenNotification object:nil];
    [center removeObserver:self name:NSApplicationDidChangeScreenParametersNotification object:nil];
    if (!window) return;
    [center addObserver:self selector:@selector(occlusionChanged:) name:NSWindowDidChangeOcclusionStateNotification object:window];
    [center addObserver:self selector:@selector(screenChanged:) name:NSWindowDidChangeScreenNotification object:window];
    [center addObserver:self selector:@selector(screenChanged:) name:NSApplicationDidChangeScreenParametersNotification object:nil];
}

- (void)viewDidMoveToWindow {
    [super viewDidMoveToWindow];
    if (_model) _model->movedToWindow();
}

- (void)occlusionChanged:(NSNotification *)note { _model->visibilityChanged(true); }
- (void)screenChanged:(NSNotification *)note { _model->screenChanged(); }
- (void)viewDidHide { [super viewDidHide]; _model->visibilityChanged(false); }
- (void)viewDidUnhide { [super viewDidUnhide]; _model->visibilityChanged(true); }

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
// AppKit may set the size before setUp
- (void)sizeChanged { if (_model) _model->sizeChanged(); }

#pragma mark - Input

- (BOOL)reducedQuality { return _model->reducedQuality(); }
- (void)setReducedQuality:(BOOL)reduced { _model->setReducedQuality(reduced); }
- (void)setDesign:(const std::string &)slug params:(const std::vector<float> &)params { _model->setDesign(slug, params); }
- (void)setParams:(const std::vector<float> &)params { _model->setParams(params); }
- (void)setFeatures:(FeaturesPtr)features { _model->setFeatures(std::move(features)); }
- (void)setTrackDuration:(double)seconds { _trackDuration = seconds; _model->setDuration(seconds); }
- (void)setPosition:(double)seconds playing:(BOOL)playing { _model->setPosition(seconds, playing); }
- (void)seekFrom:(double)from to:(double)to { _model->seek(from, to); }
- (void)jumpTo:(double)seconds { _model->jump(seconds); }
- (void)setMousePoint:(NSPoint)point { _model->setMouse(jl::Point{point.x, point.y}); }
- (void)clearMouse { _model->setMouse(std::nullopt); }
- (void)setBeatGridBpm:(double)bpm anchor:(double)anchor { _model->setBeatGrid(bpm, anchor); }

- (void)setBackgroundColor:(NSColor *)background waveColor:(NSColor *)wave highlightColor:(NSColor *)highlight {
    [self.effectiveAppearance performAsCurrentDrawingAppearance:^{
        self->_model->setColours(linearColor(background), linearColor(wave), highlight ? linearColor(highlight) : std::nullopt);
    }];
}

@end
