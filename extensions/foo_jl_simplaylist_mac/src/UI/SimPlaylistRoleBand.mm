//
//  SimPlaylistRoleBand.mm
//  foo_simplaylist_mac
//
//  See SimPlaylistRoleBand.h.
//

#import "SimPlaylistRoleBand.h"
#import "PreferencesMenu.h"

// The text's inset from the left edge, and the button's from the right; the gap between the text's end and the button.
static const CGFloat kBandInset = 8;

@implementation SimPlaylistRoleBand {
    NSButton *_button;
    void (^_buttonAction)(void);
}

- (instancetype)initWithFrame:(NSRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        _text = @"";
        // Always at its root's top: a host's resize keeps it there and gives it the width (SimPlaylistLayoutPanelStack).
        self.autoresizingMask = NSViewWidthSizable | NSViewMinYMargin;
        _headerSize = fb2k_ui::SizeVariant::Normal;
        _accentMode = fb2k_ui::AccentMode::None;
        _button = [NSButton buttonWithTitle:@"" target:self action:@selector(buttonClicked:)];
        _button.bezelStyle = NSBezelStyleInline;
        _button.controlSize = NSControlSizeSmall;
        _button.font = [NSFont systemFontOfSize:[NSFont systemFontSizeForControlSize:NSControlSizeSmall]];
        _button.hidden = YES;
        [self addSubview:_button];
    }
    return self;
}

// As the column header: y grows downward.
- (BOOL)isFlipped {
    return YES;
}

- (NSButton *)button {
    return _button;
}

- (void)setText:(NSString *)text {
    NSString *next = text ? [text copy] : @"";
    if ([next isEqualToString:_text]) return;
    _text = next;
    [self setNeedsDisplay:YES];
}

- (void)setHeaderSize:(fb2k_ui::SizeVariant)headerSize {
    if (headerSize == _headerSize) return;
    _headerSize = headerSize;
    [self setNeedsDisplay:YES];
}

- (void)setAccentMode:(fb2k_ui::AccentMode)accentMode {
    if (accentMode == _accentMode) return;
    _accentMode = accentMode;
    [self setNeedsDisplay:YES];
}

- (void)setGlassBackground:(BOOL)glassBackground {
    if (glassBackground == _glassBackground) return;
    _glassBackground = glassBackground;
    [self setNeedsDisplay:YES];
}

- (NSString *)buttonToolTip {
    return _button.toolTip;
}

- (void)setButtonToolTip:(NSString *)toolTip {
    _button.toolTip = toolTip;
}

- (NSMenu *)menuForEvent:(NSEvent *)event {
    return self.onPreferences ? simplaylist::menuWithPreferences(self, event, self, @selector(preferencesChosen:)) : nil;
}

- (void)preferencesChosen:(id)sender {
    if (self.onPreferences) self.onPreferences();
}

- (void)setButtonTitle:(NSString *)title action:(void (^)(void))action {
    _button.toolTip = nil;
    if (title.length == 0) {
        _button.hidden = YES;
        _button.title = @"";
        _buttonAction = nil;
    } else {
        _button.title = title;
        _button.hidden = NO;
        _buttonAction = [action copy];
        [self placeButton];
    }
    [self setNeedsDisplay:YES];
}

- (void)buttonClicked:(id)sender {
    // Held for the call: the action may set another button, or none.
    void (^action)(void) = _buttonAction;
    if (action) action();
}

- (void)setFrameSize:(NSSize)newSize {
    [super setFrameSize:newSize];
    [self placeButton];
}

// At the right end, centred in the height.
- (void)placeButton {
    if (_button.hidden) return;
    [_button sizeToFit];
    NSRect frame = _button.frame;
    frame.origin.x = NSWidth(self.bounds) - kBandInset - NSWidth(frame);
    frame.origin.y = floor((NSHeight(self.bounds) - NSHeight(frame)) / 2);
    _button.frame = frame;
}

// The column header's background, its top highlight and its bottom line, then the text from the left, up to the button.
- (void)drawRect:(NSRect)dirtyRect {
    const NSRect bounds = self.bounds;
    NSColor *background = _glassBackground ? fb2k_ui::headerBackgroundColorForGlass(_accentMode)
                                           : fb2k_ui::headerBackgroundColor(_accentMode);
    if (background) {
        [background setFill];
        NSRectFill(bounds);
    }
    NSColor *highlight = _glassBackground ? fb2k_ui::headerTopHighlightColorForGlass(_accentMode)
                                          : fb2k_ui::headerTopHighlightColor(_accentMode);
    if (highlight) {
        [highlight setFill];
        NSRectFill(NSMakeRect(0, 0, NSWidth(bounds), 1));
    }
    [fb2k_ui::headerBottomBorderColor() setFill];
    NSRectFill(NSMakeRect(0, NSHeight(bounds) - 1, NSWidth(bounds), 1));

    if (_text.length == 0) return;
    NSMutableParagraphStyle *style = [[NSMutableParagraphStyle alloc] init];
    style.lineBreakMode = NSLineBreakByTruncatingTail;
    NSDictionary *attributes = @{
        NSFontAttributeName: [NSFont systemFontOfSize:fb2k_ui::headerFontSize(_headerSize) weight:NSFontWeightSemibold],
        NSForegroundColorAttributeName: fb2k_ui::textColor(),
        NSParagraphStyleAttributeName: style,
    };
    const CGFloat right = _button.hidden ? NSWidth(bounds) - kBandInset : NSMinX(_button.frame) - kBandInset;
    if (right <= kBandInset) return;
    const CGFloat textHeight = [_text sizeWithAttributes:attributes].height;
    const NSRect textRect = NSMakeRect(kBandInset, floor((NSHeight(bounds) - textHeight) / 2), right - kBandInset, textHeight);
    [_text drawInRect:textRect withAttributes:attributes];
}

@end

void SimPlaylistLayoutPanelStack(NSView *root, SimPlaylistRoleBand *band, NSView *header, NSScrollView *scrollView,
                                 BOOL headerShown, CGFloat headerHeight, CGFloat topInset) {
    const NSSize size = root.bounds.size;
    const CGFloat bandHeight = band ? headerHeight : 0;
    // Where the column header's top is: the root's, under the find bar when it's open, or the band's bottom.
    const CGFloat top = MAX(0, size.height - topInset);
    band.frame = NSMakeRect(0, top - bandHeight, size.width, bandHeight);
    const CGFloat headerTop = top - bandHeight;
    header.frame = NSMakeRect(0, headerTop - headerHeight, size.width, headerHeight);
    header.hidden = !headerShown;
    scrollView.frame = NSMakeRect(0, 0, size.width, headerShown ? headerTop - headerHeight : headerTop);
}
