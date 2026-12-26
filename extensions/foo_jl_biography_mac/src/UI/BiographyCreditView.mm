//
//  BiographyCreditView.mm
//  foo_jl_biography_mac
//
//  Whose a text or a picture is, with links
//

#import "BiographyCreditView.h"
#import "Bridge.h"

static NSString *const kTextsLink = @"texts";

@implementation BiographyCreditView {
    std::vector<jl::biography::LinkRun> _runs;
    NSDictionary *_attributes;
    NSUInteger _pressed;                                           // the character
}

- (instancetype)initWithFrame:(NSRect)frameRect {
    self = [super initWithFrame:frameRect];
    if (self) {
        NSTextContainer *container = self.layoutManager.textContainers.firstObject;
        container.lineFragmentPadding = 0;
        _pressed = NSNotFound;
        self.editable = NO;
        self.selectable = YES;                                     // else links have no hand
        self.drawsBackground = NO;
        self.textContainerInset = NSZeroSize;
        self.horizontallyResizable = NO;
        self.verticallyResizable = NO;
        container.widthTracksTextView = NO;
        container.heightTracksTextView = NO;
    }
    return self;
}

- (BOOL)acceptsFirstResponder {
    return NO;
}

- (NSMenu *)menuForEvent:(NSEvent *)event {
    return nil;
}

- (void)rightMouseDown:(NSEvent *)event {
    [self.nextResponder rightMouseDown:event];                     // NSTextView would select a word
}

- (void)setTextColor:(NSColor *)plain linkColor:(NSColor *)link size:(CGFloat)size alignment:(NSTextAlignment)alignment {
    NSMutableParagraphStyle *style = [[NSMutableParagraphStyle alloc] init];
    style.alignment = alignment;
    _attributes = @{NSFontAttributeName: [NSFont systemFontOfSize:size], NSForegroundColorAttributeName: plain, NSParagraphStyleAttributeName: style};
    self.linkTextAttributes = @{NSForegroundColorAttributeName: link, NSUnderlineStyleAttributeName: @(NSUnderlineStyleSingle),
                                NSCursorAttributeName: NSCursor.pointingHandCursor};
    [self writeRuns];
}

- (void)showRuns:(const std::vector<jl::biography::LinkRun> &)runs {
    if (runs == _runs) return;
    _runs = runs;
    [self writeRuns];
}

- (void)writeRuns {
    NSMutableAttributedString *all = [[NSMutableAttributedString alloc] init];
    for (const auto &run : _runs) {
        NSMutableDictionary *attributes = [_attributes mutableCopy];
        NSURL *url = run.url.empty() ? nil : [NSURL URLWithString:jl::ns(run.url)];
        if (run.opensTexts) attributes[NSLinkAttributeName] = kTextsLink;
        else if (url) attributes[NSLinkAttributeName] = url;
        [all appendAttributedString:[[NSAttributedString alloc] initWithString:jl::ns(run.text) attributes:attributes]];
    }
    [self.textStorage setAttributedString:all];
}

- (NSSize)sizeForWidth:(CGFloat)width {
    self.textContainer.containerSize = NSMakeSize(width, CGFLOAT_MAX);
    [self.layoutManager ensureLayoutForTextContainer:self.textContainer];
    const NSRect used = [self.layoutManager usedRectForTextContainer:self.textContainer];
    return NSMakeSize(width, ceil(used.size.height));
}

#pragma mark - Links

- (NSUInteger)linkAt:(NSEvent *)event {
    const NSPoint at = [self convertPoint:event.locationInWindow fromView:nil];
    if (self.textStorage.length == 0) return NSNotFound;
    const NSUInteger glyph = [self.layoutManager glyphIndexForPoint:at inTextContainer:self.textContainer];
    const NSRect place = [self.layoutManager boundingRectForGlyphRange:NSMakeRange(glyph, 1) inTextContainer:self.textContainer];
    if (!NSPointInRect(at, place)) return NSNotFound;
    const NSUInteger character = [self.layoutManager characterIndexForGlyphAtIndex:glyph];
    return [self.textStorage attribute:NSLinkAttributeName atIndex:character effectiveRange:nil] ? character : NSNotFound;
}

// Not NSTextView's own, which waits for the mouse in a loop and selects text.
- (void)mouseDown:(NSEvent *)event {
    _pressed = [self linkAt:event];
}

- (void)mouseUp:(NSEvent *)event {
    const NSUInteger pressed = std::exchange(_pressed, NSNotFound), released = [self linkAt:event];
    if (pressed == NSNotFound || released == NSNotFound) return;
    id link = [self.textStorage attribute:NSLinkAttributeName atIndex:released effectiveRange:nil];
    if ([link isEqual:[self.textStorage attribute:NSLinkAttributeName atIndex:pressed effectiveRange:nil]]) [self clickedOnLink:link atIndex:released];
}

/// VoiceOver comes here too.
- (void)clickedOnLink:(id)link atIndex:(NSUInteger)index {
    if ([link isKindOfClass:NSURL.class]) [NSWorkspace.sharedWorkspace openURL:link];
    else if (self.onTexts) self.onTexts();
}

@end
