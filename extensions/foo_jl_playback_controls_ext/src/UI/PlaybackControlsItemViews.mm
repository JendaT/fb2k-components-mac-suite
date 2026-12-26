//
//  PlaybackControlsItemViews.mm
//  foo_jl_playback_controls_ext
//
//  The views of an arrangement's items
//

#import "PlaybackControlsItemViews.h"
#import "PlaybackPlayButton.h"
#import "TrackInfoView.h"
#import "VolumeSliderView.h"
#include "Bridge.h"
#include "MacImages.h"
#include "playback_controls/TrackInfo.h"
#include <algorithm>
#include <cmath>

using namespace jl::playback_controls;

#pragma mark - Button

@implementation PlaybackControlsItemButton {
    CGFloat _iconSize;
    Face _wished;
    void (^_onClick)(NSView *);
    std::string _symbol;
    std::optional<bool> _pressed;
}

- (instancetype)initWithIconSize:(CGFloat)iconSize face:(Face)face onClick:(void (^)(NSView *))onClick {
    self = [super initWithFrame:NSZeroRect];
    if (self) {
        _iconSize = iconSize;
        _wished = face;
        _onClick = [onClick copy];
        self.title = @"";
        self.bordered = NO;
        [self setFace:face];
        self.lineBreakMode = NSLineBreakByTruncatingTail;
        self.contentTintColor = [NSColor labelColor];
        self.target = self;
        self.action = @selector(clicked:);
        [self setButtonType:NSButtonTypeMomentaryPushIn];
    }
    return self;
}

- (void)setFace:(Face)face {
    _face = face;
    self.imagePosition = face == Face::Icon ? NSImageOnly : face == Face::Text ? NSNoImage : NSImageLeading;
}

- (void)clicked:(id)sender {
    _onClick(self);
}

- (void)showLook:(const ItemLook &)look {
    if (_symbol != look.symbol) {
        _symbol = look.symbol;
        if (_wished != Face::Text) {  // even with NSNoImage it would lie under the text
            self.image = [self symbolImage];
            [self setFace:self.image ? _wished : Face::Text];
        }
    }
    if (_face != Face::Icon) self.title = jl::ns(look.value);
    self.enabled = look.enabled;
    self.toolTip = jl::ns(look.tooltip);
    self.accessibilityLabel = jl::ns(look.label);
    self.contentTintColor = look.pressed.value_or(false) ? [NSColor controlAccentColor] : [NSColor labelColor];
    _pressed = look.pressed;
}

- (NSImage *)symbolImage {
    NSImageSymbolConfiguration *config =
        [NSImageSymbolConfiguration configurationWithPointSize:_iconSize weight:NSFontWeightMedium];
    return [[NSImage imageWithSystemSymbolName:jl::ns(_symbol) accessibilityDescription:nil] imageWithSymbolConfiguration:config];
}

- (NSAccessibilitySubrole)accessibilitySubrole {
    return _pressed ? NSAccessibilityToggleSubrole : [super accessibilitySubrole];
}

- (id)accessibilityValue {
    return _pressed ? @(*_pressed) : [super accessibilityValue];
}

@end

#pragma mark - Cover

@implementation PlaybackControlsArtButton {
    jl::SharedBytes _file;
    int _side;        // the pixels it was decoded for, 0 before
    BOOL _decoding;
}

- (void)showCover:(const jl::SharedBytes &)file {
    if (_file == file) return;
    _file = file;
    _side = 0;
    if (file) {
        [self decode];  // what shows now stays until then
    } else {
        [self showPicture:nil];
    }
}

- (void)showPicture:(NSImage *)picture {
    self.image = picture ?: [self symbolImage];
    self.imageScaling = picture ? NSImageScaleProportionallyUpOrDown : NSImageScaleProportionallyDown;
    ((NSButtonCell *)self.cell).imageDimsWhenDisabled = !picture;
}

// Only as large as it shows, on another thread, and one at a time
- (void)decode {
    const int side = (int)std::ceil(std::max(NSWidth(self.bounds), NSHeight(self.bounds)) * self.window.backingScaleFactor);
    if (!_file || side <= 0 || side == _side || _decoding) return;
    _decoding = YES;
    _side = side;
    const jl::SharedBytes file = _file;
    __weak PlaybackControlsArtButton *weakSelf = self;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        CGImageRef decoded = jl::newDecoded(*file, side);
        NSImage *picture = decoded ? [[NSImage alloc] initWithCGImage:decoded size:NSZeroSize] : nil;
        CGImageRelease(decoded);
        dispatch_async(dispatch_get_main_queue(), ^{ [weakSelf decoded:picture of:file]; });
    });
}

- (void)decoded:(NSImage *)picture of:(const jl::SharedBytes &)file {
    _decoding = NO;
    if (file == _file) [self showPicture:picture];
    [self decode];  // another cover or another size since
}

- (void)setFrameSize:(NSSize)size {
    [super setFrameSize:size];
    [self decode];
}

- (void)viewDidMoveToWindow {
    [super viewDidMoveToWindow];
    [self decode];
}

- (void)viewDidChangeBackingProperties {
    [super viewDidChangeBackingProperties];
    [self decode];
}

@end

// Kept as it is for JL Shell's bar, and only given the look here
@interface PlaybackControlsDiscButton : PlaybackPlayButton <PlaybackControlsItemView>
@property (nonatomic, copy) void (^onClick)(NSView *);
@end

@implementation PlaybackControlsDiscButton

- (void)clicked:(id)sender {
    self.onClick(self);
}

- (void)showLook:(const ItemLook &)look {
    self.showsPause = look.symbol == "pause.fill";
    self.toolTip = jl::ns(look.tooltip);
}

@end

#pragma mark - Texts

@interface PlaybackControlsTextItem : TrackInfoView <PlaybackControlsItemView, TrackInfoViewDelegate>
@property (nonatomic, copy) void (^onClick)(NSView *);
@end

@implementation PlaybackControlsTextItem

- (void)trackInfoViewDidClick:(TrackInfoView *)view {
    self.onClick(self);
}

- (void)showLook:(const ItemLook &)look {
    self.topRowText = jl::ns(look.value);
    if (look.second) self.bottomRowText = jl::ns(*look.second);
    self.topRowColor = look.dimmed ? [NSColor secondaryLabelColor] : [NSColor labelColor];
    self.enabled = look.enabled;
    self.toolTip = jl::ns(look.tooltip);
    self.accessibilityLabel = jl::ns(look.label);
}

@end

@implementation PlaybackControlsTimeLabel

+ (instancetype)label {
    PlaybackControlsTimeLabel *label = [self labelWithString:@""];
    label.font = jl::font(track_info::timeFont());
    label.lineBreakMode = NSLineBreakByTruncatingTail;
    label.usesSingleLineMode = YES;
    return label;
}

- (void)showLook:(const ItemLook &)look {
    self.stringValue = jl::ns(look.value);
    self.textColor = look.dimmed ? [NSColor secondaryLabelColor] : [NSColor labelColor];
    self.toolTip = jl::ns(look.tooltip);
    self.accessibilityLabel = jl::ns(look.label);
}

@end

#pragma mark - Position

@interface PlaybackControlsSeekItem () <NSViewToolTipOwner>
@end

@implementation PlaybackControlsSeekItem {
    SeekModel _model;
    void (^_onSeek)(const SeekTo &);
    BOOL _dragging;
}

- (instancetype)initWithOnSeek:(void (^)(const SeekTo &))onSeek {
    self = [super initWithFrame:NSZeroRect];
    if (self) {
        _onSeek = [onSeek copy];
        self.controlSize = NSControlSizeMini;
        self.minValue = 0;
        self.maxValue = 1;
        self.continuous = YES;
        self.target = self;
        self.action = @selector(moved:);
        __weak PlaybackControlsSeekItem *weakSelf = self;
        self.dragBegan = ^{ [weakSelf beginDrag]; };
        self.dragEnded = ^{ [weakSelf endDrag]; };
    }
    return self;
}

- (void)beginDrag {
    _dragging = YES;
    _model.begin();
}

- (void)endDrag {
    _dragging = NO;
    const auto to = _model.release();
    [self showKnob];
    if (to) _onSeek(*to);
}

- (void)moved:(id)sender {
    const BOOL byMouse = _dragging;  // or by a key or VoiceOver
    if (!byMouse) [self beginDrag];
    _model.drag(self.doubleValue);
    [self showKnob];
    if (!byMouse) [self endDrag];
}

- (void)showLook:(const ItemLook &)look {
    self.enabled = look.enabled;
    self.accessibilityLabel = jl::ns(look.label);
}

- (void)showPosition:(const SeekDisplay &)position {
    _model.show(position);
    [self showKnob];
}

- (void)showKnob {
    self.doubleValue = _model.knob();
    self.accessibilityValueDescription = jl::ns(_model.text());
}

// A tooltip keeps its text while the pointer is in its place, so there is one for every few points.
- (void)setFrameSize:(NSSize)size {
    [super setFrameSize:size];
    [self removeAllToolTips];
    const double step = std::max(4.0, size.width / 64);
    for (double x = 0; x < size.width; x += step) {
        [self addToolTipRect:NSMakeRect(x, 0, std::min(step, size.width - x), size.height) owner:self userData:nullptr];
    }
}

- (NSString *)view:(NSView *)view stringForToolTip:(NSToolTipTag)tag point:(NSPoint)point userData:(void *)data {
    const NSRect range = self.knobRange;
    return jl::ns(_model.timeAt((point.x - NSMinX(range)) / std::max(1.0, NSWidth(range))));
}

@end

#pragma mark - Drawn only

@implementation PlaybackControlsDividerView

- (void)drawRect:(NSRect)dirtyRect {
    [[NSColor separatorColor] setFill];
    NSRectFillUsingOperation(self.bounds, NSCompositingOperationSourceOver);
}

@end

@implementation PlaybackControlsGroupBackground

- (void)drawRect:(NSRect)dirtyRect {
    [[[NSColor labelColor] colorWithAlphaComponent:0.06] setFill];
    [[NSBezierPath bezierPathWithRoundedRect:self.bounds xRadius:6 yRadius:6] fill];
}

- (NSView *)hitTest:(NSPoint)point {
    return nil;
}

@end

#pragma mark - Volume

static const NSSize kPopoverSlider = {140, 24};
static const CGFloat kPopoverMargin = 12;

@implementation PlaybackControlsVolumeItem {
    VolumeMemory *_memory;
    __weak id<VolumeSliderViewDelegate> _delegate;
    VolumeSliderView *_slider;
    PlaybackControlsItemButton *_button;
    VolumeDisplay _volume;
    NSPopover *_popover;               // while it is open
    VolumeSliderView *_popoverSlider;  // the one in it
}

- (instancetype)initWithIconSize:(CGFloat)iconSize memory:(VolumeMemory &)memory
                        delegate:(id<VolumeSliderViewDelegate>)delegate {
    self = [super initWithFrame:NSZeroRect];
    if (self) {
        _memory = &memory;
        _delegate = delegate;
        _slider = [self makeSlider];
        __weak PlaybackControlsVolumeItem *weakSelf = self;
        _button = [[PlaybackControlsItemButton alloc] initWithIconSize:iconSize face:Face::Icon
                                                               onClick:^(NSView *view) { [weakSelf togglePopover]; }];
        _button.hidden = YES;
        for (NSView *view in @[ _slider, _button ]) {
            view.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
            view.frame = self.bounds;
            [self addSubview:view];
        }
    }
    return self;
}

- (void)setFillColor:(NSColor *)fillColor {
    _fillColor = fillColor;
    _slider.fillColor = fillColor;
    _popoverSlider.fillColor = fillColor;
}

- (VolumeSliderView *)makeSlider {
    VolumeSliderView *slider = [[VolumeSliderView alloc] initWithOrientation:VolumeSliderOrientationHorizontal memory:*_memory];
    slider.delegate = _delegate;
    slider.fillColor = _fillColor;
    return slider;
}

- (void)setCollapsed:(BOOL)collapsed {
    if (_collapsed == collapsed) return;
    _collapsed = collapsed;
    _slider.hidden = collapsed;
    _button.hidden = !collapsed;
    if (!collapsed) [_popover close];
}

- (void)scrollWheel:(NSEvent *)event {
    if (!_collapsed || ![_slider takeWheel:event]) [super scrollWheel:event];
}

- (void)viewWillMoveToWindow:(NSWindow *)window {
    [super viewWillMoveToWindow:window];
    if (!window) [_popover close];
}

- (void)showLook:(const ItemLook &)look {
    [_button showLook:look];
}

- (void)showVolume:(const VolumeDisplay &)volume {
    _volume = volume;
    [self showVolumeIn:_slider];
    if (_popover.shown) [self showVolumeIn:_popoverSlider];
}

- (void)showVolumeIn:(VolumeSliderView *)slider {
    if (_volume.stepped) {
        [slider setStepVolume:_volume.value canStepDown:_volume.canStepDown canStepUp:_volume.canStepUp
                  deviceMuted:_volume.deviceMuted ? @(*_volume.deviceMuted) : nil];
    } else {
        [slider setVolumeDB:_volume.db];
    }
}

- (void)togglePopover {
    if (_popover.shown) {
        [_popover close];
        return;
    }
    if (!self.window) return;
    _popover = [self makePopover];
    [_popover showRelativeToRect:self.bounds ofView:self preferredEdge:NSRectEdgeMaxY];
}

- (NSPopover *)makePopover {
    _popoverSlider = [self makeSlider];
    [self showVolumeIn:_popoverSlider];
    _popoverSlider.frame = NSMakeRect(kPopoverMargin, kPopoverMargin, kPopoverSlider.width, kPopoverSlider.height);
    const NSRect around = NSInsetRect(_popoverSlider.frame, -kPopoverMargin, -kPopoverMargin);
    NSViewController *controller = [[NSViewController alloc] initWithNibName:nil bundle:nil];
    controller.view = [[NSView alloc] initWithFrame:around];
    [controller.view addSubview:_popoverSlider];
    NSPopover *popover = [[NSPopover alloc] init];
    popover.behavior = NSPopoverBehaviorTransient;
    popover.contentViewController = controller;
    popover.contentSize = around.size;
    return popover;
}

@end

#pragma mark -

NSView *PlaybackControlsMakeItemView(const Item &item, VolumeMemory &memory, id<VolumeSliderViewDelegate> volumeDelegate,
                                     void (^onSeek)(const SeekTo &), void (^onClick)(NSView *)) {
    switch (item.type) {
        case ItemType::Space:
        case ItemType::Unknown: return nil;
        case ItemType::Seek: return [[PlaybackControlsSeekItem alloc] initWithOnSeek:onSeek];
        case ItemType::Art: return [[PlaybackControlsArtButton alloc] initWithIconSize:iconSize(item) face:Face::Icon onClick:onClick];
        case ItemType::Group: return item.background ? [[PlaybackControlsGroupBackground alloc] initWithFrame:NSZeroRect] : nil;
        case ItemType::Divider: return [[PlaybackControlsDividerView alloc] initWithFrame:NSZeroRect];
        case ItemType::Time: return [PlaybackControlsTimeLabel label];
        case ItemType::Volume:
            return [[PlaybackControlsVolumeItem alloc] initWithIconSize:iconSize(item) memory:memory delegate:volumeDelegate];
        case ItemType::Text: {
            PlaybackControlsTextItem *text = item.bottom ? [[PlaybackControlsTextItem alloc] initWithFrame:NSZeroRect]
                                                         : [[PlaybackControlsTextItem alloc] initSingleRow];
            text.onClick = onClick;
            text.delegate = text;
            return text;
        }
        case ItemType::PlayPause:
            if (item.disc) {
                PlaybackControlsDiscButton *disc = [[PlaybackControlsDiscButton alloc] initWithDiameter:points(item.size)
                                                                                                 target:nil
                                                                                                 action:@selector(clicked:)];
                disc.target = disc;
                disc.onClick = onClick;
                return disc;
            }
            break;
        default: break;
    }
    const BOOL named = item.type == ItemType::Selector || item.type == ItemType::Command;
    return [[PlaybackControlsItemButton alloc] initWithIconSize:iconSize(item) face:named ? item.face : Face::Icon onClick:onClick];
}
