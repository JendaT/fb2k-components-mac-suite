//
//  WaveformSeekbarView.mm
//  foo_wave_seekbar_mac
//
//  The view around core's SeekbarScene, which decides what is shown and what
//  the mouse does: it passes events on, draws the scene in CoreGraphics and
//  carries out what it asks.
//

#import "WaveformSeekbarView.h"
#include "../fb2k_sdk.h"
#include "../Core/SdkNames.h"
#include "../Core/WaveformConfig.h"
#include "Bridge.h"
#include "MacCanvas.h"
#include "SeekbarPainter.h"
#include "wave_seekbar/SeekbarScene.h"
#include "wave_seekbar/fb2k/BeatLoopDeck.h"
#include "../../../../shared/jl_beatgrid_api.h"
#include <memory>

@interface WaveformSeekbarView ()
- (CGFloat)backingScale;
- (void)performSeekToTime:(double)seekTime;
@end

namespace {

// The scene's surroundings: the view, which owns both
struct ViewSceneHost final : jl::wave_seekbar::SceneHost {
    explicit ViewSceneHost(WaveformSeekbarView *owner) : view(owner) {}

    jl::Rect bounds() override { return jl::rect(view.bounds); }
    double scale() override { return [view backingScale]; }
    jl::Rect aligned(const jl::Rect &rect) override {
        return jl::rect([view backingAlignedRect:jl::cg(rect) options:NSAlignAllEdgesNearest]);
    }
    jl::Size pixels(jl::Size points) override { return jl::size([view convertSizeToBacking:jl::cg(points)]); }
    bool resizing() override { return view.inLiveResize; }
    bool dark() override {
        NSAppearanceName name = [view.effectiveAppearance
            bestMatchFromAppearancesWithNames:@[ NSAppearanceNameAqua, NSAppearanceNameDarkAqua ]];
        return [name isEqualToString:NSAppearanceNameDarkAqua];
    }
    double now() override { return CFAbsoluteTimeGetCurrent(); }
    void redraw() override { [view setNeedsDisplay:YES]; }
    double playbackTime() override {
        if (![view.delegate respondsToSelector:@selector(waveformSeekbarViewPlaybackTime:)]) return NAN;
        return [view.delegate waveformSeekbarViewPlaybackTime:view];
    }
    void seek(double seconds) override { [view performSeekToTime:seconds]; }
    void settingsChanged() override {
        [[NSNotificationCenter defaultCenter] postNotificationName:@"WaveformSeekbarSettingsChanged" object:nil];
    }
    void showMenu(const std::vector<jl::MenuItem> &items, jl::Point corner, std::function<void(int)> chosen) override {
        [jl::menu(items, std::move(chosen)) popUpMenuPositioningItem:nil atLocation:jl::cg(corner) inView:view];
    }
    void setGrabbing(bool on) override {
        if (on) [[NSCursor closedHandCursor] push];
        else [NSCursor pop];
    }
    bool altHeld() override { return (NSEvent.modifierFlags & NSEventModifierFlagOption) != 0; }

    __unsafe_unretained WaveformSeekbarView *view;
};

}  // namespace

@implementation WaveformSeekbarView {
    NSTrackingArea *_trackingArea;
    // In the order they need each other
    std::unique_ptr<ViewSceneHost> _host;
    std::unique_ptr<jl::wave_seekbar::MacSeekbarPainter> _painter;
    std::unique_ptr<jl::wave_seekbar::MixerDeck> _deck;
    std::unique_ptr<jl::wave_seekbar::SeekbarScene> _scene;
}

#pragma mark - Initialization

- (instancetype)initWithFrame:(NSRect)frameRect {
    self = [super initWithFrame:frameRect];
    if (self) {
        [self commonInit];
    }
    return self;
}

- (instancetype)initWithCoder:(NSCoder *)coder {
    self = [super initWithCoder:coder];
    if (self) {
        [self commonInit];
    }
    return self;
}

- (void)commonInit {
    _host = std::make_unique<ViewSceneHost>(self);
    _painter = std::make_unique<jl::wave_seekbar::MacSeekbarPainter>();
    _deck = std::make_unique<jl::wave_seekbar::BeatLoopDeck>();
    _scene = std::make_unique<jl::wave_seekbar::SeekbarScene>(*_host, *_painter, *_deck, jl::wave_seekbar::services());
    jl_beatgrid::ptr grids;
    _scene->setHaveBeatGrids(fb2k::std_api_try_get(grids));

    self.wantsLayer = YES;
    self.layer.cornerRadius = 6.0;
    self.layer.masksToBounds = YES;
    self.layerContentsRedrawPolicy = NSViewLayerContentsRedrawDuringViewResize;

    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(handleSettingsChanged:)
                                                 name:@"WaveformSeekbarSettingsChanged"
                                               object:nil];

    [self setAccessibilityRole:NSAccessibilitySliderRole];
    [self setAccessibilityLabel:@"Waveform Seekbar"];
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    _scene.reset();     // before what it uses
}

- (void)handleSettingsChanged:(NSNotification *)notification {
    [self reloadSettings];
}

- (void)reloadSettings {
    _scene->reloadSettings();
    [self setNeedsDisplay:YES];
}

- (void)setHostPresentation:(const jl::wave_seekbar::SlotPresentation &)presentation {
    self.layer.cornerRadius = presentation.containerRadius;
    self.layer.masksToBounds = presentation.containerRadius > 0.0;
    _scene->setPresentation(presentation);
    [self setNeedsDisplay:YES];
}

- (void)viewDidChangeEffectiveAppearance {
    [super viewDidChangeEffectiveAppearance];
    _scene->reloadColours();
    [self setNeedsDisplay:YES];
}

#pragma mark - The Track

- (const WaveformData *)waveformData { return _scene->waveform(); }
- (void)setWaveformData:(const WaveformData *)waveformData { _scene->setWaveform(waveformData); }
- (const WaveformDetail *)waveformDetail { return _scene->detail(); }
- (void)setWaveformDetail:(const WaveformDetail *)waveformDetail { _scene->setDetail(waveformDetail); }
- (const jl::wave_seekbar::PhraseGrid *)phraseGrid { return _scene->phraseGrid(); }
- (void)setPhraseGrid:(const jl::wave_seekbar::PhraseGrid *)phraseGrid { _scene->setPhraseGrid(phraseGrid); }
- (double)trackDuration { return _scene->trackDuration(); }
- (void)setTrackDuration:(double)trackDuration { _scene->setDuration(trackDuration); }
- (double)trackBpm { return _scene->tagBpm(); }
- (void)setTrackBpm:(double)trackBpm { _scene->setTagBpm(trackBpm); }
- (double)playbackPosition { return _scene->position(); }
- (void)setPlaybackPosition:(double)playbackPosition { _scene->setPosition(playbackPosition); }
- (BOOL)isPlaying { return _scene->isPlaying(); }
- (void)setPlaying:(BOOL)playing { _scene->setPlaying(playing); }
- (BOOL)isAnalyzing { return _scene->analyzing(); }
- (void)setAnalyzing:(BOOL)analyzing { _scene->setAnalyzing(analyzing); }
- (double)zoomFactor { return _scene->view().range().zoom; }

- (BOOL)changesAt:(double)seconds { return _scene->changesAt(seconds); }
- (void)followLoopAt:(double)seconds { _scene->mixer().check(seconds); }
- (double)displayedTimeFor:(double)seconds { return _scene->mixer().displayedTimeFor(seconds); }
- (BOOL)ownSeekPendingFor:(double)time { return _scene->mixer().ownSeekPending(time); }
- (void)positionChecksStopped { _scene->mixer().checksStopped(); }

- (void)performSeekToTime:(double)seekTime {
    if ([self.delegate respondsToSelector:@selector(waveformSeekbarView:requestsSeekToTime:)]) {
        [self.delegate waveformSeekbarView:self requestsSeekToTime:seekTime];
    }
}

- (void)clearWaveform {
    self.waveformData = nil;
    self.playbackPosition = 0.0;
    self.trackDuration = 0.0;
    [self setNeedsDisplay:YES];
}

- (void)refreshDisplay {
    [self setNeedsDisplay:YES];
}

#pragma mark - Drawing

- (BOOL)isOpaque {
    return _scene && _scene->opaque();      // asked while the view is being made too
}

- (CGFloat)backingScale {
    const CGFloat scale = self.window.backingScaleFactor;
    return scale > 0 ? scale : 2.0;
}

- (void)drawRect:(NSRect)dirtyRect {
    CGContextRef context = [[NSGraphicsContext currentContext] CGContext];
    if (!context) return;

    @try {
        _painter->setContext(context);
        jl::MacCanvas canvas(context, jl::MacCanvas::Y::Up);
        _scene->draw(canvas);
    } @catch (NSException *e) {
        // An exception out of drawRect: takes foobar2000 down
        jl::wave_seekbar::services().log->line(std::string("Drawing failed: ") + (e.reason ? e.reason.UTF8String : "?"));
    } @finally {
        _painter->setContext(nullptr);
    }
}

// One rebuild at the size the resize ended at
- (void)viewDidEndLiveResize {
    [super viewDidEndLiveResize];
    [self setNeedsDisplay:YES];
}

#pragma mark - Mouse Events

- (jl::Point)pointOf:(NSEvent *)event {
    return jl::point([self convertPoint:event.locationInWindow fromView:nil]);
}

- (void)updateTrackingAreas {
    [super updateTrackingAreas];

    if (_trackingArea) {
        [self removeTrackingArea:_trackingArea];
    }

    _trackingArea = [[NSTrackingArea alloc]
        initWithRect:self.bounds
        options:(NSTrackingMouseEnteredAndExited | NSTrackingMouseMoved | NSTrackingActiveInActiveApp)
        owner:self
        userInfo:nil];
    [self addTrackingArea:_trackingArea];

    // The view can move or shrink away from the mouse without an exit event
    if (_scene->hovering() && self.window) {
        const NSPoint mouse = [self convertPoint:self.window.mouseLocationOutsideOfEventStream fromView:nil];
        if (!NSPointInRect(mouse, self.bounds)) _scene->forgetPointer();
    }
}

// Hidden or moved while the mouse was over it: no exit event either
- (void)viewDidHide {
    [super viewDidHide];
    _scene->forgetPointer();
}

- (void)viewDidMoveToWindow {
    [super viewDidMoveToWindow];
    _scene->forgetPointer();
}

- (void)mouseEntered:(NSEvent *)event {
    _scene->pointerEntered([self pointOf:event]);
}

- (void)mouseMoved:(NSEvent *)event {
    _scene->pointerMoved([self pointOf:event]);
}

- (void)mouseExited:(NSEvent *)event {
    _scene->pointerLeft();
}

- (void)mouseDown:(NSEvent *)event {
    _scene->press({ [self pointOf:event], jl::modifiers(event.modifierFlags) });
}

- (void)mouseDragged:(NSEvent *)event {
    _scene->drag([self pointOf:event]);
}

- (void)mouseUp:(NSEvent *)event {
    _scene->release();
}

- (void)rightMouseDown:(NSEvent *)event {
    if ([self.delegate respondsToSelector:@selector(waveformSeekbarViewRequestsContextMenu:atPoint:)]) {
        [self.delegate waveformSeekbarViewRequestsContextMenu:self atPoint:jl::cg([self pointOf:event])];
    }
}

- (void)scrollWheel:(NSEvent *)event {
    jl::WheelInput wheel;
    wheel.dx = event.scrollingDeltaX;
    // Away from the user, whatever the scroll direction setting
    wheel.dy = event.isDirectionInvertedFromDevice ? -event.scrollingDeltaY : event.scrollingDeltaY;
    wheel.precise = event.hasPreciseScrollingDeltas;
    wheel.momentum = event.momentumPhase != NSEventPhaseNone;
    if (!_scene->wheel(wheel, [self pointOf:event])) [super scrollWheel:event];
}

- (void)magnifyWithEvent:(NSEvent *)event {
    if (!_scene->magnify(event.magnification, [self pointOf:event])) [super magnifyWithEvent:event];
}

#pragma mark - Accessibility

- (NSString *)accessibilityValue { return jl::ns(_scene->spokenValue()); }
- (BOOL)accessibilityPerformIncrement { return _scene->step(5.0); }
- (BOOL)accessibilityPerformDecrement { return _scene->step(-5.0); }

@end
