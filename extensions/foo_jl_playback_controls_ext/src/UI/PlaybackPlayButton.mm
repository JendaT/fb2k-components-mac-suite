//
//  PlaybackPlayButton.mm
//  foo_jl_playback_controls_ext
//
//  The stacked layout's Play/Pause button
//

#import "PlaybackPlayButton.h"
#import "ViewGeometry.h"
#include "playback_controls/PlayButton.h"

namespace play_button = jl::playback_controls::play_button;

@implementation PlaybackPlayButton {
    CGFloat _diameter;
    NSImage *_playImage;
    NSImage *_pauseImage;
}

- (instancetype)initWithDiameter:(CGFloat)diameter target:(id)target action:(SEL)action {
    self = [super initWithFrame:NSMakeRect(0, 0, diameter, diameter)];
    if (self) {
        _diameter = diameter;
        _showsPause = NO;

        NSImageSymbolConfiguration *config =
            [NSImageSymbolConfiguration configurationWithPointSize:13 weight:NSFontWeightBold];
        _playImage = [[NSImage imageWithSystemSymbolName:@"play.fill" accessibilityDescription:nil]
                      imageWithSymbolConfiguration:config];
        _pauseImage = [[NSImage imageWithSystemSymbolName:@"pause.fill" accessibilityDescription:nil]
                       imageWithSymbolConfiguration:config];

        self.title = @"";
        self.bordered = NO;
        self.imagePosition = NSNoImage;
        self.target = target;
        self.action = action;
        self.accessibilityLabel = @"Play";
        self.translatesAutoresizingMaskIntoConstraints = NO;
    }
    return self;
}

- (NSSize)intrinsicContentSize {
    return NSMakeSize(_diameter, _diameter);
}

- (void)setShowsPause:(BOOL)showsPause {
    if (_showsPause == showsPause) return;
    _showsPause = showsPause;
    self.accessibilityLabel = showsPause ? @"Pause" : @"Play";
    [self setNeedsDisplay:YES];
}

- (NSRect)circleRect {
    return viewRect(play_button::circle(coreRect(self.bounds), _diameter));
}

- (void)drawRect:(NSRect)dirtyRect {
    // Colours are resolved here, under the view's effective appearance, so
    // the button follows light and dark with the window.
    NSRect circle = [self circleRect];
    CGContextRef ctx = NSGraphicsContext.currentContext.CGContext;

    CGContextSaveGState(ctx);
    CGContextSetAlpha(ctx, play_button::alpha(self.isEnabled, self.isHighlighted));
    CGContextBeginTransparencyLayer(ctx, NULL);

    [[NSColor labelColor] setFill];
    [[NSBezierPath bezierPathWithOvalInRect:circle] fill];

    NSImage *icon = _showsPause ? _pauseImage : _playImage;
    if (icon) {
        NSSize size = icon.size;
        NSRect iconRect = viewRect(play_button::icon(coreRect(circle), {size.width, size.height}, _showsPause));
        // The symbol is a template (black); tint it in its own layer
        CGContextBeginTransparencyLayerWithRect(ctx, NSRectToCGRect(iconRect), NULL);
        [icon drawInRect:iconRect];
        [[NSColor controlBackgroundColor] setFill];
        NSRectFillUsingOperation(iconRect, NSCompositingOperationSourceAtop);
        CGContextEndTransparencyLayer(ctx);
    }

    CGContextEndTransparencyLayer(ctx);
    CGContextRestoreGState(ctx);
}

- (void)viewDidChangeEffectiveAppearance {
    [super viewDidChangeEffectiveAppearance];
    [self setNeedsDisplay:YES];
}

#pragma mark - Focus ring

- (NSRect)focusRingMaskBounds {
    return [self circleRect];
}

- (void)drawFocusRingMask {
    [[NSBezierPath bezierPathWithOvalInRect:[self circleRect]] fill];
}

@end
