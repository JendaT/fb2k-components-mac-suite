//
//  SimPlaylistRoleBand.mm
//  foo_simplaylist_mac
//
//  See SimPlaylistRoleBand.h.
//

#import "SimPlaylistRoleBand.h"
#import "PreferencesMenu.h"
#include "../../../../shared/mac/Bridge.h"
#include "../../../../shared/mac/Services.h"
#include "simplaylist/RoleBandPlan.h"

using jl::cg, jl::rect, jl::size;

// The column header's background, its top highlight and its bottom line, then the text from the left, up to the button.
void SimPlaylistDrawBand(const jl::simplaylist::RoleBandPlan &plan, NSRect bounds, fb2k_ui::AccentMode accent, BOOL glass) {
    NSColor *background = glass ? fb2k_ui::headerBackgroundColorForGlass(accent) : fb2k_ui::headerBackgroundColor(accent);
    if (background) {
        [background setFill];
        NSRectFill(bounds);
    }
    NSColor *highlight = glass ? fb2k_ui::headerTopHighlightColorForGlass(accent) : fb2k_ui::headerTopHighlightColor(accent);
    if (highlight) {
        [highlight setFill];
        NSRectFill(NSMakeRect(0, 0, NSWidth(bounds), 1));
    }
    [fb2k_ui::headerBottomBorderColor() setFill];
    NSRectFill(cg(plan.bottomLine));

    if (plan.text.empty()) return;
    NSMutableParagraphStyle *style = [[NSMutableParagraphStyle alloc] init];
    style.lineBreakMode = NSLineBreakByTruncatingTail;
    [jl::ns(plan.text) drawInRect:cg(plan.textBox)
                   withAttributes:@{
                       NSFontAttributeName: jl::font(plan.font),
                       NSForegroundColorAttributeName: fb2k_ui::textColor(),
                       NSParagraphStyleAttributeName: style,
                   }];
}

@implementation SimPlaylistRoleBand {
    NSButton *_button;
    std::shared_ptr<jl::TextMeasurer> _measurer;
    void (^_buttonAction)(void);
}

- (instancetype)initWithFrame:(NSRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        _text = @"";
        _measurer = jl::makeTextMeasurer();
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

- (void)placeButton {
    if (_button.hidden) return;
    [_button sizeToFit];
    _button.frame = cg(jl::simplaylist::roleBandButton(size(self.bounds.size), size(_button.frame.size)));
}

- (void)drawRect:(NSRect)dirtyRect {
    SimPlaylistDrawBand(jl::simplaylist::roleBandPlan(size(self.bounds.size), _headerSize, jl::str(_text),
                                                      _button.hidden ? std::nullopt : std::optional(rect(_button.frame)), *_measurer),
                        self.bounds, _accentMode, _glassBackground);
}

@end

void SimPlaylistLayoutPanelStack(NSView *root, SimPlaylistRoleBand *band, NSView *header, NSScrollView *scrollView,
                                 BOOL headerShown, CGFloat headerHeight, CGFloat topInset) {
    const NSSize whole = root.bounds.size;
    const jl::simplaylist::StackFrames frames = jl::simplaylist::stackFrames(size(whole), band != nil, headerShown, headerHeight, topInset);
    // The root isn't flipped.
    const auto up = [&](const jl::Rect &r) { return NSMakeRect(r.x, whole.height - r.bottom(), r.w, r.h); };
    band.frame = up(frames.band);
    header.frame = up(frames.header);
    header.hidden = !headerShown;
    scrollView.frame = up(frames.list);
}
