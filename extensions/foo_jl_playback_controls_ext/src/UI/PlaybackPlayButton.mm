//
//  PlaybackPlayButton.mm
//  foo_jl_playback_controls_ext
//
//  The stacked layout's Play/Pause button
//

#import "PlaybackPlayButton.h"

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
    NSRect bounds = self.bounds;
    CGFloat d = MIN(_diameter, MIN(NSWidth(bounds), NSHeight(bounds)));
    return NSMakeRect(NSMidX(bounds) - d / 2, NSMidY(bounds) - d / 2, d, d);
}

- (void)drawRect:(NSRect)dirtyRect {
    // Colours are resolved here, under the view's effective appearance, so
    // the button follows light and dark with the window.
    NSRect circle = [self circleRect];
    CGContextRef ctx = NSGraphicsContext.currentContext.CGContext;

    CGFloat alpha = 1.0;
    if (!self.isEnabled) {
        alpha = 0.35;
    } else if (self.isHighlighted) {
        alpha = 0.7;
    }

    CGContextSaveGState(ctx);
    CGContextSetAlpha(ctx, alpha);
    CGContextBeginTransparencyLayer(ctx, NULL);

    [[NSColor labelColor] setFill];
    [[NSBezierPath bezierPathWithOvalInRect:circle] fill];

    NSImage *icon = _showsPause ? _pauseImage : _playImage;
    if (icon) {
        NSSize size = icon.size;
        // play.fill is a triangle: nudged right so it looks centred in the circle
        CGFloat nudge = _showsPause ? 0 : 1;
        NSRect iconRect = NSMakeRect(round(NSMidX(circle) - size.width / 2 + nudge),
                                     round(NSMidY(circle) - size.height / 2),
                                     size.width, size.height);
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
