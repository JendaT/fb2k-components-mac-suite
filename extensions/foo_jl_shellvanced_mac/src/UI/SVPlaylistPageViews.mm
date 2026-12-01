//
//  SVPlaylistPageViews.mm
//  foo_jl_shellvanced_mac
//

#import "SVPlaylistPageViews.h"

NSImage *SVPlaylistSymbol(NSString *name, CGFloat points, NSFontWeight weight, NSString *desc) {
    NSImage *img = [NSImage imageWithSystemSymbolName:name accessibilityDescription:desc];
    if (!img) return nil;
    NSImageSymbolConfiguration *cfg = [NSImageSymbolConfiguration configurationWithPointSize:points weight:weight];
    return [img imageWithSymbolConfiguration:cfg] ?: img;
}

@interface SVPlaylistCoverPlate : NSView
@end

@implementation SVPlaylistCoverPlate
- (BOOL)wantsUpdateLayer { return YES; }
- (void)updateLayer {
    [self.effectiveAppearance performAsCurrentDrawingAppearance:^{
        self.layer.backgroundColor = [[NSColor labelColor] colorWithAlphaComponent:0.08].CGColor;
    }];
}
@end

@implementation SVPlaylistCoverView {
    SVPlaylistCoverPlate *_plate;
    NSImageView *_placeholder;
    NSImageView *_imageView;
    CGFloat _radius;
    BOOL _shadow;
}

- (instancetype)initWithCornerRadius:(CGFloat)radius symbolSize:(CGFloat)symbolSize shadow:(BOOL)shadow {
    if ((self = [super initWithFrame:NSZeroRect])) {
        _radius = radius;
        _shadow = shadow;
        self.translatesAutoresizingMaskIntoConstraints = NO;
        self.wantsLayer = YES;

        _plate = [[SVPlaylistCoverPlate alloc] initWithFrame:NSZeroRect];
        _plate.wantsLayer = YES;
        _plate.layer.cornerRadius = radius;
        _plate.layer.masksToBounds = YES;
        _plate.translatesAutoresizingMaskIntoConstraints = NO;

        _placeholder = [NSImageView imageViewWithImage:SVPlaylistSymbol(@"music.note.list", symbolSize, NSFontWeightRegular, nil)];
        _placeholder.contentTintColor = [NSColor tertiaryLabelColor];
        _placeholder.translatesAutoresizingMaskIntoConstraints = NO;

        _imageView = [[NSImageView alloc] initWithFrame:NSZeroRect];
        _imageView.imageScaling = NSImageScaleProportionallyUpOrDown;
        _imageView.translatesAutoresizingMaskIntoConstraints = NO;

        [self addSubview:_plate];
        [_plate addSubview:_placeholder];
        [_plate addSubview:_imageView];
        [NSLayoutConstraint activateConstraints:@[
            [_plate.leadingAnchor constraintEqualToAnchor:self.leadingAnchor],
            [_plate.trailingAnchor constraintEqualToAnchor:self.trailingAnchor],
            [_plate.topAnchor constraintEqualToAnchor:self.topAnchor],
            [_plate.bottomAnchor constraintEqualToAnchor:self.bottomAnchor],
            [_placeholder.centerXAnchor constraintEqualToAnchor:_plate.centerXAnchor],
            [_placeholder.centerYAnchor constraintEqualToAnchor:_plate.centerYAnchor],
            [_imageView.leadingAnchor constraintEqualToAnchor:_plate.leadingAnchor],
            [_imageView.trailingAnchor constraintEqualToAnchor:_plate.trailingAnchor],
            [_imageView.topAnchor constraintEqualToAnchor:_plate.topAnchor],
            [_imageView.bottomAnchor constraintEqualToAnchor:_plate.bottomAnchor],
        ]];
        if (shadow) {
            self.layer.shadowColor = [NSColor blackColor].CGColor;
            self.layer.shadowOpacity = 0.28f;
            self.layer.shadowRadius = 14;
            self.layer.shadowOffset = CGSizeMake(0, -5);
        }
    }
    return self;
}

- (void)layout {
    [super layout];
    if (_shadow) {
        CGPathRef path = CGPathCreateWithRoundedRect(self.bounds, _radius, _radius, nullptr);
        self.layer.shadowPath = path;
        CGPathRelease(path);
    }
}

- (NSImage *)image { return _imageView.image; }
- (void)setImage:(NSImage *)image {
    _imageView.image = image;
    _placeholder.hidden = image != nil;
}
@end

@implementation SVPlaylistPlayButton {
    NSTrackingArea *_tracking;
    BOOL _hovered;
}
- (instancetype)initWithFrame:(NSRect)frame {
    if ((self = [super initWithFrame:frame])) {
        self.bordered = NO;
        self.title = @"";
        self.buttonType = NSButtonTypeMomentaryChange;
        self.translatesAutoresizingMaskIntoConstraints = NO;
        self.toolTip = @"Play";
        self.accessibilityLabel = @"Play";
    }
    return self;
}
- (void)updateTrackingAreas {
    [super updateTrackingAreas];
    if (_tracking) [self removeTrackingArea:_tracking];
    _tracking = [[NSTrackingArea alloc] initWithRect:self.bounds
                                             options:NSTrackingMouseEnteredAndExited | NSTrackingActiveInActiveApp | NSTrackingInVisibleRect
                                               owner:self userInfo:nil];
    [self addTrackingArea:_tracking];
}
- (void)mouseEntered:(NSEvent *)event { _hovered = YES; self.needsDisplay = YES; }
- (void)mouseExited:(NSEvent *)event  { _hovered = NO;  self.needsDisplay = YES; }
- (void)drawRect:(NSRect)dirtyRect {
    NSColor *fill = [NSColor controlAccentColor];
    if (!self.enabled) fill = [fill colorWithAlphaComponent:0.35];
    else if (self.cell.isHighlighted) fill = [fill shadowWithLevel:0.18] ?: fill;
    else if (_hovered) fill = [fill highlightWithLevel:0.12] ?: fill;
    [fill setFill];
    [[NSBezierPath bezierPathWithOvalInRect:NSInsetRect(self.bounds, 0.5, 0.5)] fill];

    NSImage *glyph = SVPlaylistSymbol(@"play.fill", 19, NSFontWeightSemibold, nil);
    if (!glyph) return;
    NSSize gs = glyph.size;
    NSRect gr = NSMakeRect(NSMidX(self.bounds) - gs.width / 2 + 1.5,   // optical centre of a triangle
                           NSMidY(self.bounds) - gs.height / 2, gs.width, gs.height);
    NSColor *tint = [NSColor colorWithWhite:1 alpha:self.enabled ? 1 : 0.7];
    NSImage *tinted = [NSImage imageWithSize:gs flipped:NO drawingHandler:^BOOL(NSRect dst) {
        [glyph drawInRect:dst];
        [tint set];
        NSRectFillUsingOperation(dst, NSCompositingOperationSourceAtop);
        return YES;
    }];
    [tinted drawInRect:gr];
}
@end

@implementation SVPlaylistIconButton {
    NSTrackingArea *_tracking;
}
+ (instancetype)buttonWithSymbol:(NSString *)symbol label:(NSString *)label target:(id)target action:(SEL)action {
    SVPlaylistIconButton *b = [[self alloc] initWithFrame:NSZeroRect];
    b.bordered = NO;
    b.buttonType = NSButtonTypeMomentaryChange;
    b.image = SVPlaylistSymbol(symbol, 20, NSFontWeightRegular, label);
    b.imagePosition = NSImageOnly;
    b.contentTintColor = [NSColor secondaryLabelColor];
    b.target = target;
    b.action = action;
    b.toolTip = label;
    b.accessibilityLabel = label;
    b.translatesAutoresizingMaskIntoConstraints = NO;
    return b;
}
- (void)updateTrackingAreas {
    [super updateTrackingAreas];
    if (_tracking) [self removeTrackingArea:_tracking];
    _tracking = [[NSTrackingArea alloc] initWithRect:self.bounds
                                             options:NSTrackingMouseEnteredAndExited | NSTrackingActiveInActiveApp | NSTrackingInVisibleRect
                                               owner:self userInfo:nil];
    [self addTrackingArea:_tracking];
}
- (void)mouseEntered:(NSEvent *)event { if (self.enabled) self.contentTintColor = [NSColor labelColor]; }
- (void)mouseExited:(NSEvent *)event  { self.contentTintColor = [NSColor secondaryLabelColor]; }
@end

@implementation SVPlaylistIndexCell {
    NSImageView *_speaker;
}
- (instancetype)initWithFrame:(NSRect)frame {
    if ((self = [super initWithFrame:frame])) {
        NSTextField *label = [NSTextField labelWithString:@""];
        label.font = [NSFont monospacedDigitSystemFontOfSize:13 weight:NSFontWeightRegular];
        label.textColor = [NSColor secondaryLabelColor];
        label.alignment = NSTextAlignmentRight;
        label.translatesAutoresizingMaskIntoConstraints = NO;
        self.textField = label;

        _playButton = [[NSButton alloc] initWithFrame:NSZeroRect];
        _playButton.bordered = NO;
        _playButton.buttonType = NSButtonTypeMomentaryChange;
        _playButton.image = SVPlaylistSymbol(@"play.fill", 12, NSFontWeightRegular, @"Play");
        _playButton.imagePosition = NSImageOnly;
        _playButton.contentTintColor = [NSColor labelColor];
        _playButton.toolTip = @"Play";
        _playButton.translatesAutoresizingMaskIntoConstraints = NO;

        _speaker = [NSImageView imageViewWithImage:SVPlaylistSymbol(@"speaker.wave.2.fill", 13, NSFontWeightRegular, @"Playing")];
        _speaker.contentTintColor = [NSColor controlAccentColor];
        _speaker.translatesAutoresizingMaskIntoConstraints = NO;

        for (NSView *v in @[label, _playButton, _speaker]) [self addSubview:v];
        [NSLayoutConstraint activateConstraints:@[
            [label.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:2],
            [label.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:-6],
            [label.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
            [_playButton.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:-4],
            [_playButton.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
            [_playButton.widthAnchor constraintEqualToConstant:24],
            [_playButton.heightAnchor constraintEqualToConstant:24],
            [_speaker.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:-6],
            [_speaker.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
        ]];
        [self updateState];
    }
    return self;
}
- (void)setRowHovered:(BOOL)rowHovered { if (_rowHovered != rowHovered) { _rowHovered = rowHovered; [self updateState]; } }
- (void)setPlaying:(BOOL)playing { if (_playing != playing) { _playing = playing; [self updateState]; } }
- (void)updateState {
    self.textField.hidden = _rowHovered || _playing;
    _playButton.hidden = !_rowHovered;
    _speaker.hidden = !_playing || _rowHovered;
}
- (void)setBackgroundStyle:(NSBackgroundStyle)style {
    [super setBackgroundStyle:style];
    const BOOL emphasized = style == NSBackgroundStyleEmphasized;
    _speaker.contentTintColor = emphasized ? [NSColor alternateSelectedControlTextColor] : [NSColor controlAccentColor];
    _playButton.contentTintColor = emphasized ? [NSColor alternateSelectedControlTextColor] : [NSColor labelColor];
}
@end

@implementation SVPlaylistTrackCell
- (instancetype)initWithFrame:(NSRect)frame {
    if ((self = [super initWithFrame:frame])) {
        _thumb = [[SVPlaylistCoverView alloc] initWithCornerRadius:4 symbolSize:14 shadow:NO];

        NSTextField *title = [NSTextField labelWithString:@""];
        title.font = [NSFont systemFontOfSize:13 weight:NSFontWeightMedium];
        title.lineBreakMode = NSLineBreakByTruncatingTail;
        title.translatesAutoresizingMaskIntoConstraints = NO;
        [title setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];
        self.textField = title;

        _artistField = [NSTextField labelWithString:@""];
        _artistField.font = [NSFont systemFontOfSize:12];
        _artistField.textColor = [NSColor secondaryLabelColor];
        _artistField.lineBreakMode = NSLineBreakByTruncatingTail;
        _artistField.translatesAutoresizingMaskIntoConstraints = NO;
        [_artistField setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];

        for (NSView *v in @[_thumb, title, _artistField]) [self addSubview:v];
        [NSLayoutConstraint activateConstraints:@[
            [_thumb.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:2],
            [_thumb.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
            [_thumb.widthAnchor constraintEqualToConstant:kSVPlaylistThumbSize],
            [_thumb.heightAnchor constraintEqualToConstant:kSVPlaylistThumbSize],
            [title.leadingAnchor constraintEqualToAnchor:_thumb.trailingAnchor constant:12],
            [title.trailingAnchor constraintLessThanOrEqualToAnchor:self.trailingAnchor constant:-4],
            [title.bottomAnchor constraintEqualToAnchor:self.centerYAnchor constant:1],
            [_artistField.leadingAnchor constraintEqualToAnchor:title.leadingAnchor],
            [_artistField.trailingAnchor constraintLessThanOrEqualToAnchor:self.trailingAnchor constant:-4],
            [_artistField.topAnchor constraintEqualToAnchor:self.centerYAnchor constant:2],
        ]];
        [self updateTitleColor];
    }
    return self;
}
- (void)setPlaying:(BOOL)playing { _playing = playing; [self updateTitleColor]; }
- (void)setBackgroundStyle:(NSBackgroundStyle)style {
    [super setBackgroundStyle:style];
    [self updateTitleColor];
}
- (void)updateTitleColor {
    if (self.backgroundStyle == NSBackgroundStyleEmphasized) {
        self.textField.textColor = [NSColor alternateSelectedControlTextColor];
        _artistField.textColor = [[NSColor alternateSelectedControlTextColor] colorWithAlphaComponent:0.75];
    } else {
        self.textField.textColor = _playing ? [NSColor controlAccentColor] : [NSColor labelColor];
        _artistField.textColor = [NSColor secondaryLabelColor];
    }
}
@end

static const NSInteger kSVRatingStars = 5;
static const CGFloat kSVRatingStarPoints = 10.0;
static const CGFloat kSVRatingStarSlot = 14.0;   // per-star click/draw slot

@implementation SVPlaylistRatingCell {
    NSArray<NSImageView *> *_stars;
    NSTrackingArea *_starTracking;
    NSInteger _hoverStar;   // 0: none; else 1-5 under the pointer (preview only, nothing is saved)
}
- (instancetype)initWithFrame:(NSRect)frame {
    if ((self = [super initWithFrame:frame])) {
        NSMutableArray<NSImageView *> *stars = [NSMutableArray array];
        for (NSInteger i = 0; i < kSVRatingStars; i++) {
            NSImageView *iv = [[NSImageView alloc] initWithFrame:NSZeroRect];
            iv.translatesAutoresizingMaskIntoConstraints = NO;
            iv.imageScaling = NSImageScaleNone;
            [self addSubview:iv];
            [NSLayoutConstraint activateConstraints:@[
                [iv.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:2 + i * kSVRatingStarSlot],
                [iv.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
                [iv.widthAnchor constraintEqualToConstant:kSVRatingStarSlot],
                [iv.heightAnchor constraintEqualToConstant:kSVRatingStarSlot],
            ]];
            [stars addObject:iv];
        }
        _stars = stars;
        [self updateStars];
    }
    return self;
}
- (void)setRating:(NSInteger)rating {
    _rating = MAX(0, MIN(kSVRatingStars, rating));
    [self updateStars];
}
- (void)setPlaying:(BOOL)playing { _playing = playing; [self updateStars]; }
- (void)setBackgroundStyle:(NSBackgroundStyle)style {
    [super setBackgroundStyle:style];
    [self updateStars];
}
- (void)updateStars {
    static NSImage *filled, *empty;
    if (!filled) {
        filled = SVPlaylistSymbol(@"star.fill", kSVRatingStarPoints, NSFontWeightRegular, nil);
        empty = SVPlaylistSymbol(@"star", kSVRatingStarPoints, NSFontWeightRegular, nil);
        [filled setTemplate:YES];   // (`template` is a C++ keyword)
        [empty setTemplate:YES];
    }
    const BOOL emphasized = self.backgroundStyle == NSBackgroundStyleEmphasized;
    NSColor *on = emphasized ? [NSColor alternateSelectedControlTextColor]
                             : (_playing ? [NSColor controlAccentColor] : [NSColor secondaryLabelColor]);
    NSColor *off = emphasized ? [[NSColor alternateSelectedControlTextColor] colorWithAlphaComponent:0.45]
                              : [NSColor tertiaryLabelColor];
    for (NSInteger i = 0; i < kSVRatingStars; i++) {
        NSImageView *iv = _stars[i];
        const BOOL hovering = _hoverStar > 0;
        const BOOL lit = i < (hovering ? _hoverStar : _rating);
        iv.image = lit ? filled : empty;
        // Same look as the PlayVanced bar: the preview fills in the accent colour at 75%.
        iv.contentTintColor = lit ? (hovering ? [(emphasized ? [NSColor alternateSelectedControlTextColor] : [NSColor controlAccentColor]) colorWithAlphaComponent:0.75] : on) : off;
    }
    self.toolTip = _rating > 0 ? [NSString stringWithFormat:@"Rating: %ld of 5", (long)_rating] : @"Not rated";
}
- (NSRect)starsRect { return NSMakeRect(2, 0, kSVRatingStars * kSVRatingStarSlot, NSHeight(self.bounds)); }
- (void)updateTrackingAreas {
    [super updateTrackingAreas];
    if (_starTracking) [self removeTrackingArea:_starTracking];
    _starTracking = [[NSTrackingArea alloc] initWithRect:[self starsRect]
        options:NSTrackingMouseEnteredAndExited | NSTrackingMouseMoved | NSTrackingActiveInKeyWindow
        owner:self userInfo:nil];
    [self addTrackingArea:_starTracking];
}
- (void)resetCursorRects { [self addCursorRect:[self starsRect] cursor:[NSCursor pointingHandCursor]]; }
- (void)setHoverStar:(NSInteger)star {
    if (star == _hoverStar) return;
    _hoverStar = star;
    [self updateStars];   // two image swaps; no table reload
}
- (void)updateHoverWithEvent:(NSEvent *)event {
    const CGFloat x = [self convertPoint:event.locationInWindow fromView:nil].x - 2;
    const NSInteger star = (x < 0 || x >= kSVRatingStars * kSVRatingStarSlot) ? 0 : (NSInteger)(x / kSVRatingStarSlot) + 1;
    [self setHoverStar:star];
}
- (void)mouseEntered:(NSEvent *)event { [self updateHoverWithEvent:event]; }
- (void)mouseMoved:(NSEvent *)event { [self updateHoverWithEvent:event]; }
- (void)mouseExited:(NSEvent *)event { [self setHoverStar:0]; }
- (void)prepareForReuse { [super prepareForReuse]; _hoverStar = 0; }   // rows are reused while scrolling
- (void)viewDidMoveToWindow { [super viewDidMoveToWindow]; if (!self.window) _hoverStar = 0; }
// Stars are one control: clicks land on the cell, not the image views.
- (NSView *)hitTest:(NSPoint)point { return [super hitTest:point] ? self : nil; }
- (BOOL)acceptsFirstMouse:(NSEvent *)event { return NO; }   // a click that activates the window never rates
- (BOOL)isStarClick:(NSEvent *)event {
    if (event.type != NSEventTypeLeftMouseDown) return NO;
    const CGFloat x = [self convertPoint:event.locationInWindow fromView:nil].x - 2;
    return x >= 0 && x < kSVRatingStars * kSVRatingStarSlot;
}
- (BOOL)validateProposedFirstResponder:(NSResponder *)responder forEvent:(NSEvent *)event {
    if ([self isStarClick:event]) return YES;
    return [super validateProposedFirstResponder:responder forEvent:event];
}
- (void)mouseDown:(NSEvent *)event {
    if (event.clickCount > 1) return;   // a double click must not set then clear
    const NSPoint p = [self convertPoint:event.locationInWindow fromView:nil];
    const CGFloat x = p.x - 2;
    if (x < 0 || x >= kSVRatingStars * kSVRatingStarSlot) { [super mouseDown:event]; return; }
    if (self.onClick) self.onClick(self, (NSInteger)(x / kSVRatingStarSlot) + 1);
    [self setHoverStar:0];   // show the result (also a cleared rating); the next move previews again
}
// Accessibility: one adjustable-ish element announcing the value.
- (BOOL)isAccessibilityElement { return YES; }
- (NSAccessibilityRole)accessibilityRole { return NSAccessibilityLevelIndicatorRole; }
- (NSString *)accessibilityLabel { return @"Rating"; }
- (id)accessibilityValue { return @(_rating); }
@end

@implementation SVPlaylistRowView
- (void)setHovered:(BOOL)hovered {
    if (_hovered == hovered) return;
    _hovered = hovered;
    self.needsDisplay = YES;
    for (NSView *v in self.subviews)
        if ([v isKindOfClass:[SVPlaylistIndexCell class]]) ((SVPlaylistIndexCell *)v).rowHovered = hovered;
}
- (void)drawBackgroundInRect:(NSRect)dirtyRect {
    [super drawBackgroundInRect:dirtyRect];
    if (!_hovered || self.selected) return;
    [[[NSColor labelColor] colorWithAlphaComponent:0.06] setFill];
    [[NSBezierPath bezierPathWithRoundedRect:NSInsetRect(self.bounds, 0, 1) xRadius:6 yRadius:6] fill];
}
- (void)drawSelectionInRect:(NSRect)dirtyRect {
    NSColor *c = self.emphasized ? [NSColor selectedContentBackgroundColor] : [NSColor unemphasizedSelectedContentBackgroundColor];
    [c setFill];
    NSRect r = self.bounds;
    const CGFloat top = self.previousRowSelected ? 0 : 1, bottom = self.nextRowSelected ? 0 : 1;
    r.origin.y += top;
    r.size.height -= top + bottom;
    [[NSBezierPath bezierPathWithRoundedRect:r xRadius:6 yRadius:6] fill];
    // Square off the edges shared with a selected neighbour (row views are flipped: y=0 is the top).
    if (self.previousRowSelected) NSRectFill(NSMakeRect(r.origin.x, r.origin.y, r.size.width, r.size.height / 2));
    if (self.nextRowSelected) NSRectFill(NSMakeRect(r.origin.x, NSMidY(r), r.size.width, r.size.height / 2));
}
@end

@implementation SVPlaylistTrackTable {
    NSTrackingArea *_hoverTracking;
}
- (instancetype)initWithFrame:(NSRect)frame {
    if ((self = [super initWithFrame:frame])) _hoveredRow = -1;
    return self;
}
- (void)keyDown:(NSEvent *)event {
    if (self.keyHandler && self.keyHandler(event)) return;
    [super keyDown:event];   // Space included: passed up to the shell / PlayVanced
}
// Let star clicks through to the rating cell instead of tracking them as row selection.
- (BOOL)validateProposedFirstResponder:(NSResponder *)responder forEvent:(NSEvent *)event {
    if ([responder isKindOfClass:[SVPlaylistRatingCell class]] && [(SVPlaylistRatingCell *)responder isStarClick:event]) return YES;
    return [super validateProposedFirstResponder:responder forEvent:event];
}
// ⌘ shortcuts reach views before the main menu: take ⌘A / ⌘Z / ⇧⌘Z only while focused.
- (BOOL)performKeyEquivalent:(NSEvent *)event {
    if ((event.modifierFlags & NSEventModifierFlagCommand) && self.window.firstResponder == self &&
        self.keyHandler && self.keyHandler(event))
        return YES;
    return [super performKeyEquivalent:event];
}
- (void)updateTrackingAreas {
    [super updateTrackingAreas];
    if (_hoverTracking) [self removeTrackingArea:_hoverTracking];
    _hoverTracking = [[NSTrackingArea alloc] initWithRect:NSZeroRect
                                                  options:NSTrackingMouseMoved | NSTrackingMouseEnteredAndExited |
                                                          NSTrackingActiveInActiveApp | NSTrackingInVisibleRect
                                                    owner:self userInfo:nil];
    [self addTrackingArea:_hoverTracking];
}
- (void)setHovered:(NSInteger)row {
    if (row == _hoveredRow) return;
    NSInteger old = _hoveredRow;
    _hoveredRow = row;
    if (self.hoverHandler) self.hoverHandler(old, row);
}
- (void)hoverAtWindowPoint:(NSPoint)p {
    NSPoint local = [self convertPoint:p fromView:nil];
    [self setHovered:NSPointInRect(local, self.visibleRect) ? [self rowAtPoint:local] : -1];
}
- (void)mouseMoved:(NSEvent *)event   { [super mouseMoved:event]; [self hoverAtWindowPoint:event.locationInWindow]; }
- (void)mouseEntered:(NSEvent *)event { [super mouseEntered:event]; [self hoverAtWindowPoint:event.locationInWindow]; }
- (void)mouseExited:(NSEvent *)event  { [super mouseExited:event]; [self setHovered:-1]; }
- (void)updateHoverFromMouse {
    if (!self.window) { [self setHovered:-1]; return; }
    [self hoverAtWindowPoint:self.window.mouseLocationOutsideOfEventStream];
}
@end

NSPasteboardType const SVPlaylistRowsPasteboardType = @"com.foobar2000.simplaylist.rows";

@implementation SVPlaylistDragWriter
- (NSArray<NSPasteboardType> *)writableTypesForPasteboard:(NSPasteboard *)pasteboard {
    NSMutableArray<NSPasteboardType> *types = [NSMutableArray array];
    if (_fileURL) [types addObjectsFromArray:[_fileURL writableTypesForPasteboard:pasteboard]];
    if (_rowsData) [types addObject:SVPlaylistRowsPasteboardType];
    return types;
}
- (id)pasteboardPropertyListForType:(NSPasteboardType)type {
    if ([type isEqualToString:SVPlaylistRowsPasteboardType]) return _rowsData;
    return [_fileURL pasteboardPropertyListForType:type];
}
@end

@implementation SVPlaylistPassthroughLabel
- (NSView *)hitTest:(NSPoint)point { return nil; }
@end
