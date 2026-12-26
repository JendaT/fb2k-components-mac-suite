//
//  AlbumArtResultsBar.mm
//  foo_jl_album_art_mac
//

#import "AlbumArtResultsBar.h"
#import "AlbumArtRowView.h"
#import "KeyboardFocus.h"
#include "Bridge.h"

using namespace jl::album_art;

@interface AlbumArtBarButton : NSButton
@end

@implementation AlbumArtBarButton
- (BOOL)acceptsFirstResponder { return AlbumArtFocusIsFromKeyboard(); }
- (BOOL)canBecomeKeyView { return self.enabled && !self.hiddenOrHasHiddenAncestor; }  // also without "Keyboard navigation" in the system's settings

- (BOOL)becomeFirstResponder {
    const BOOL became = [super becomeFirstResponder];
    if (became) [self scrollRectToVisible:self.bounds];
    return became;
}

- (void)keyDown:(NSEvent *)event {
    const auto key = jl::key(event);
    if (key && (key->key == jl::Key::Return || key->key == jl::Key::Space)) {
        if (!key->repeat) [self performClick:nil];
        return;
    }
    [super keyDown:event];
}
@end

// A small picture with the name of its type under it
@interface AlbumArtThumbnailButton : AlbumArtBarButton
- (void)show:(const FooterPlan::Thumbnail &)thumbnail height:(CGFloat)height;
@end

@implementation AlbumArtThumbnailButton {
    FooterPlan::Thumbnail _thumbnail;  // in this view
    BOOL _lit;
    NSTrackingArea *_tracking;
}

- (instancetype)initWithFrame:(NSRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        self.bordered = NO;
        self.title = @"";
        self.buttonType = NSButtonTypeMomentaryChange;
    }
    return self;
}

- (void)show:(const FooterPlan::Thumbnail &)thumbnail height:(CGFloat)height {
    const jl::Rect wide = thumbnail.label ? thumbnail.label->box : thumbnail.box;
    self.frame = NSMakeRect(wide.x, 0, wide.w, height);
    _thumbnail = thumbnail;
    _thumbnail.box.x -= wide.x;
    _thumbnail.fitted.x -= wide.x;
    if (_thumbnail.label) _thumbnail.label->box.x -= wide.x;
    self.accessibilityLabel = jl::ns(thumbnail.spoken);
    self.toolTip = self.accessibilityLabel;
    [self setNeedsDisplay:YES];
}

- (void)updateTrackingAreas {
    [super updateTrackingAreas];
    if (_tracking) [self removeTrackingArea:_tracking];
    _tracking = [[NSTrackingArea alloc] initWithRect:NSZeroRect
                                             options:NSTrackingMouseEnteredAndExited | NSTrackingActiveInKeyWindow | NSTrackingInVisibleRect
                                               owner:self
                                            userInfo:nil];
    [self addTrackingArea:_tracking];
}

- (void)mouseEntered:(NSEvent *)event { [self setLit:YES]; }
- (void)mouseExited:(NSEvent *)event { [self setLit:NO]; }
- (void)setLit:(BOOL)lit {
    _lit = lit;
    [self setNeedsDisplay:YES];
}

- (NSRect)focusRingMaskBounds { return jl::cg(_thumbnail.box); }
- (void)drawFocusRingMask { NSRectFill(jl::cg(_thumbnail.box)); }

- (void)drawRect:(NSRect)dirtyRect {
    const NSRect box = jl::cg(_thumbnail.box);
    [[NSColor colorWithWhite:0 alpha:FooterModel::kThumbnailShade] setFill];
    NSRectFillUsingOperation(box, NSCompositingOperationSourceOver);
    if (!_thumbnail.fitted.empty()) {
        [(__bridge NSImage *)_thumbnail.picture.get() drawInRect:jl::cg(_thumbnail.fitted)
                                                        fromRect:NSZeroRect
                                                       operation:NSCompositingOperationSourceOver
                                                        fraction:1.0
                                                  respectFlipped:YES
                                                           hints:nil];
    }
    if (_lit || self.cell.isHighlighted) {
        [[NSColor.systemBlueColor colorWithAlphaComponent:FooterModel::kLitOpacity] setFill];
        NSRectFillUsingOperation(box, NSCompositingOperationSourceOver);
        [NSColor.systemBlueColor setStroke];
        NSBezierPath *border = [NSBezierPath bezierPathWithRect:NSInsetRect(box, FooterModel::kLitInset, FooterModel::kLitInset)];
        border.lineWidth = FooterModel::kLitBorder;
        [border stroke];
    }
    if (const auto &label = _thumbnail.label) {
        NSMutableParagraphStyle *centred = [[NSMutableParagraphStyle alloc] init];
        centred.alignment = NSTextAlignmentCenter;
        [jl::ns(label->text) drawInRect:jl::cg(label->box)
                         withAttributes:@{
                             NSFontAttributeName : [NSFont systemFontOfSize:label->size],
                             NSForegroundColorAttributeName : jl::colour(jl::Paint{label->role}, nil),
                             NSParagraphStyleAttributeName : centred
                         }];
    }
}

@end

@interface AlbumArtRowContent : NSView
@end
@implementation AlbumArtRowContent
- (BOOL)isFlipped { return YES; }
@end

@implementation AlbumArtResultsBar {
    NSTextField *_message;
    AlbumArtBarButton *_cancel, *_close;
    AlbumArtRowView *_strip;
    NSMutableArray<AlbumArtThumbnailButton *> *_thumbnails;
}

- (instancetype)initWithFrame:(NSRect)frame {
    self = [super initWithFrame:frame];
    if (!self) return nil;
    self.clipsToBounds = YES;
    self.accessibilityElement = YES;
    self.accessibilityRole = NSAccessibilityGroupRole;
    self.accessibilityLabel = @"Cover Search";
    _thumbnails = [NSMutableArray array];

    _message = [NSTextField wrappingLabelWithString:@""];
    _message.selectable = NO;
    _message.alignment = NSTextAlignmentCenter;
    _message.cell.truncatesLastVisibleLine = YES;

    _strip = [[AlbumArtRowView alloc] initWithFrame:NSZeroRect];
    _strip.documentView = [[AlbumArtRowContent alloc] initWithFrame:NSZeroRect];

    _cancel = [AlbumArtBarButton buttonWithTitle:jl::ns(kFooterCancel) target:self action:@selector(closeClicked:)];
    _cancel.controlSize = NSControlSizeSmall;
    _cancel.font = [NSFont systemFontOfSize:[NSFont systemFontSizeForControlSize:NSControlSizeSmall]];

    NSImage *cross = [[NSImage imageWithSystemSymbolName:@"xmark" accessibilityDescription:nil]
        imageWithSymbolConfiguration:[NSImageSymbolConfiguration configurationWithPointSize:9 weight:NSFontWeightSemibold]];
    _close = [AlbumArtBarButton buttonWithImage:cross target:self action:@selector(closeClicked:)];
    _close.bordered = NO;
    _close.contentTintColor = NSColor.secondaryLabelColor;
    _close.accessibilityLabel = jl::ns(kFooterClose);
    _close.toolTip = _close.accessibilityLabel;

    for (NSView *view in @[ _message, _strip, _cancel, _close ]) {  // the order of the Tab key
        view.hidden = YES;
        [self addSubview:view];
    }
    return self;
}

- (BOOL)isFlipped { return YES; }

- (void)show:(const FooterPlan &)plan {
    const auto place = [](NSView *view, const jl::Rect &rect) {
        view.hidden = rect.empty();
        if (!rect.empty()) view.frame = jl::cg(rect);
    };
    _message.hidden = !plan.message;
    if (const auto &message = plan.message) {
        _message.stringValue = jl::ns(message->text);
        _message.font = [NSFont systemFontOfSize:message->size];
        _message.textColor = jl::colour(jl::Paint{message->role}, nil);
        _message.maximumNumberOfLines = message->most;
        _message.frame = NSInsetRect(jl::cg(message->box), -2, 0);  // a label keeps so much free at its sides
    }
    place(_cancel, plan.cancel);
    place(_close, plan.close);
    place(_strip, plan.strip);

    NSView *row = _strip.documentView;
    while (_thumbnails.count > plan.thumbnails.size()) {
        [_thumbnails.lastObject removeFromSuperview];
        [_thumbnails removeLastObject];
    }
    NSClipView *clip = _strip.contentView;
    if (plan.strip.empty()) {
        [clip scrollToPoint:NSZeroPoint];  // the next search begins at its first picture
        return;
    }
    row.frameSize = NSMakeSize(plan.row, plan.strip.h);
    for (NSUInteger i = 0; i < plan.thumbnails.size(); i++) {
        if (i == _thumbnails.count) {
            AlbumArtThumbnailButton *button = [[AlbumArtThumbnailButton alloc] initWithFrame:NSZeroRect];
            button.target = self;
            button.action = @selector(thumbnailClicked:);
            button.tag = (NSInteger)i;
            [row addSubview:button];
            [_thumbnails addObject:button];
        }
        [_thumbnails[i] show:plan.thumbnails[i] height:plan.strip.h];
    }
    // Where it was, as far as that is still there
    [clip scrollToPoint:[clip constrainBoundsRect:clip.bounds].origin];
}

- (BOOL)hasFocus {
    NSResponder *focused = self.window.firstResponder;
    return [focused isKindOfClass:NSView.class] && [(NSView *)focused isDescendantOf:self];
}

- (void)drawRect:(NSRect)dirtyRect {
    [[NSColor.controlBackgroundColor blendedColorWithFraction:FooterModel::kShade ofColor:NSColor.blackColor] setFill];
    NSRectFill(self.bounds);
    [[NSColor.labelColor colorWithAlphaComponent:FooterModel::kLineOpacity] setFill];
    NSRectFillUsingOperation(NSMakeRect(0, 0, NSWidth(self.bounds), 1), NSCompositingOperationSourceOver);
}

- (void)closeClicked:(id)sender {
    if (self.onClose) self.onClose();
}

- (void)thumbnailClicked:(NSButton *)sender {
    if (self.onPick) self.onPick(sender.tag);
}

// The arrow keys go along the row.
- (void)keyDown:(NSEvent *)event {
    const auto key = jl::key(event);
    const int by = !key || key->modifiers ? 0 : key->key == jl::Key::Left ? -1 : key->key == jl::Key::Right ? 1 : 0;
    const NSUInteger at = [_thumbnails indexOfObjectIdenticalTo:(id)self.window.firstResponder];
    if (by == 0 || at == NSNotFound) {
        [super keyDown:event];
        return;
    }
    const NSInteger to = (NSInteger)at + by;
    if (to >= 0 && to < (NSInteger)_thumbnails.count) [self.window makeFirstResponder:_thumbnails[(NSUInteger)to]];
}

@end
