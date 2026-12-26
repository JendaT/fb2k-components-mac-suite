//
//  ArtistChooser.mm
//  foo_jl_biography_mac
//
//  The popover in which the user says who an artist is
//

#import "ArtistChooser.h"
#import "Bridge.h"
#include "biography/BiographyText.h"

static const CGFloat kWidth = 300, kMargin = 14, kGap = 8, kNoteIndent = 20, kMostRowsHeight = 260;

@interface ArtistChooserRows : NSView
@end
@implementation ArtistChooserRows
- (BOOL)isFlipped { return YES; }
@end

@implementation ArtistChooserView {
    NSButton *_onlyAlbum;
    BOOL _isOnlyAlbum, _isShown;
}

- (BOOL)isFlipped {
    return YES;
}

static NSTextField *label(NSString *text, CGFloat size, NSFontWeight weight, NSColor *colour, CGFloat width) {
    NSTextField *made = [NSTextField wrappingLabelWithString:text];
    made.selectable = NO;
    made.font = [NSFont systemFontOfSize:size weight:weight];
    made.textColor = colour;
    [made setFrameSize:NSMakeSize(width, ceil([made.cell cellSizeForBounds:NSMakeRect(0, 0, width, CGFLOAT_MAX)].height))];
    return made;
}

- (void)showPage:(const jl::biography::ChooserPage &)page {
    if (!_isShown) _isOnlyAlbum = page.isOnlyAlbum;                // then what the user makes of it
    _isShown = YES;
    for (NSView *view in [self.subviews copy]) [view removeFromSuperview];
    _onlyAlbum = nil;

    const CGFloat width = kWidth - 2 * kMargin;
    __block CGFloat y = kMargin;
    void (^add)(NSView *) = ^(NSView *view) {
        [view setFrameOrigin:NSMakePoint(kMargin, y)];
        [self addSubview:view];
        y = NSMaxY(view.frame) + kGap;
    };
    add(label(jl::ns(page.title), 13, NSFontWeightSemibold, NSColor.labelColor, width));
    if (!page.message.empty()) add(label(jl::ns(page.message), 11, NSFontWeightRegular, NSColor.secondaryLabelColor, width));
    if (page.loading) {
        NSProgressIndicator *spinner = [[NSProgressIndicator alloc] initWithFrame:NSMakeRect(0, 0, 16, 16)];
        spinner.style = NSProgressIndicatorStyleSpinning;
        spinner.controlSize = NSControlSizeSmall;
        [spinner startAnimation:nil];
        add(spinner);
    }
    if (page.retry) {
        NSButton *retry = [NSButton buttonWithTitle:jl::ns(jl::biography::kTryAgain) target:self action:@selector(retry:)];
        [retry sizeToFit];
        add(retry);
    }
    if (!page.rows.empty()) add([self scrollerWith:[self rows:page.rows width:width] width:width]);
    if (!page.onlyAlbum.empty() && !page.rows.empty()) {
        _onlyAlbum = [NSButton checkboxWithTitle:jl::ns(page.onlyAlbum) target:self action:@selector(onlyAlbumChanged:)];
        _onlyAlbum.controlSize = NSControlSizeSmall;
        _onlyAlbum.font = [NSFont systemFontOfSize:11];
        _onlyAlbum.lineBreakMode = NSLineBreakByTruncatingTail;
        _onlyAlbum.toolTip = _onlyAlbum.title;
        _onlyAlbum.state = _isOnlyAlbum ? NSControlStateValueOn : NSControlStateValueOff;
        [_onlyAlbum sizeToFit];
        [_onlyAlbum setFrameSize:NSMakeSize(MIN(width, _onlyAlbum.frame.size.width), _onlyAlbum.frame.size.height)];
        add(_onlyAlbum);
    }
    [self setFrameSize:NSMakeSize(kWidth, y - kGap + kMargin)];
}

- (NSView *)rows:(const std::vector<jl::biography::ChooserRow> &)rows width:(CGFloat)width {
    ArtistChooserRows *all = [[ArtistChooserRows alloc] initWithFrame:NSZeroRect];
    CGFloat y = 0;
    for (std::size_t i = 0; i < rows.size(); ++i) {
        NSButton *button = [NSButton radioButtonWithTitle:jl::ns(rows[i].title) target:self action:@selector(picked:)];
        button.tag = static_cast<NSInteger>(i);
        button.state = rows[i].checked ? NSControlStateValueOn : NSControlStateValueOff;
        button.lineBreakMode = NSLineBreakByTruncatingTail;
        button.accessibilityLabel = jl::ns(rows[i].note.empty() ? rows[i].title : rows[i].title + ", " + rows[i].note);
        [button sizeToFit];
        button.frame = NSMakeRect(0, y, width, button.frame.size.height);
        [all addSubview:button];
        y = NSMaxY(button.frame);
        if (!rows[i].note.empty()) {
            NSTextField *note = label(jl::ns(rows[i].note), 11, NSFontWeightRegular, NSColor.secondaryLabelColor, width - kNoteIndent);
            [note setFrameOrigin:NSMakePoint(kNoteIndent, y)];
            [all addSubview:note];
            y = NSMaxY(note.frame);
        }
        y += 6;
    }
    [all setFrameSize:NSMakeSize(width, y)];
    return all;
}

- (NSView *)scrollerWith:(NSView *)rows width:(CGFloat)width {
    NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, 0, width, MIN(kMostRowsHeight, rows.frame.size.height))];
    scroll.drawsBackground = NO;
    scroll.hasVerticalScroller = YES;
    scroll.scrollerStyle = NSScrollerStyleOverlay;
    scroll.documentView = rows;
    return scroll;
}

- (void)picked:(NSButton *)sender {
    if (self.onChoice) self.onChoice(static_cast<NSUInteger>(sender.tag), _onlyAlbum && _isOnlyAlbum);
}

- (void)onlyAlbumChanged:(NSButton *)sender {
    _isOnlyAlbum = sender.state == NSControlStateValueOn;
}

- (void)retry:(id)sender {
    if (self.onRetry) self.onRetry();
}

@end

@interface ArtistChooser () <NSPopoverDelegate>
@end

@implementation ArtistChooser {
    NSPopover *_popover;
}

- (instancetype)init {
    self = [super init];
    if (self) _view = [[ArtistChooserView alloc] initWithFrame:NSZeroRect];
    return self;
}

- (void)showPage:(const jl::biography::ChooserPage &)page in:(NSView *)place {
    [self.view showPage:page];
    if (!_popover) {
        NSViewController *controller = [[NSViewController alloc] init];
        controller.view = self.view;
        _popover = [[NSPopover alloc] init];
        _popover.behavior = NSPopoverBehaviorTransient;
        _popover.contentViewController = controller;
        _popover.delegate = self;
    }
    _popover.contentSize = self.view.frame.size;
    if (_popover.shown || !place.window) return;                   // it can't open without a window
    const NSRect bounds = place.bounds;
    const NSRect top = NSMakeRect(NSMidX(bounds), NSMaxY(bounds) - MIN(40, bounds.size.height), 1, 1);
    [_popover showRelativeToRect:top ofView:place preferredEdge:NSRectEdgeMinY];
}

- (void)close {
    if (_popover.shown) [_popover close];
    else [self popoverDidClose:nil];
}

- (void)popoverDidClose:(NSNotification *)notification {
    if (self.onClose) self.onClose();
}

@end
