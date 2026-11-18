//
//  SimPlaylistPrefsCards.mm
//  foo_simplaylist_mac
//
//  See SimPlaylistPrefsCards.h.
//

#import "SimPlaylistPrefsCards.h"

#import <objc/runtime.h>

#include <algorithm>
#include <cmath>

using namespace simplaylist::prefs_cards;

namespace {

// Associated objects of a help button: its text, and its popover once made.
char kHelpTextKey;
char kHelpPopoverKey;

constexpr CGFloat kHelpButtonSide = 21.0;
constexpr CGFloat kHelpButtonGap = 6.0;
constexpr CGFloat kHelpTextWidth = 340.0;
constexpr CGFloat kHelpInset = 14.0;
constexpr CGFloat kWarningPad = 8.0;
constexpr CGFloat kWarningIconSide = 13.0;
constexpr CGFloat kValueLabelWidth = 60.0;

}  // namespace

// The warning box's content: flipped, so its icon and text lay out from the top.
@interface SimPlaylistPrefsWarningContent : NSView
@end

@implementation SimPlaylistPrefsWarningContent
- (BOOL)isFlipped {
    return YES;
}
@end

@implementation SimPlaylistPrefsCards {
    NSView *_page;
    __weak id _target;
}

- (instancetype)initWithPage:(NSView *)flippedPage target:(id)target {
    self = [super init];
    if (self) {
        _page = flippedPage;
        _target = target;
    }
    return self;
}

- (NSView *)page {
    return _page;
}

- (id)target {
    return _target;
}

#pragma mark - Copied from Waveform Seekbar's preferences

// A card's box goes in behind controls already laid out from `top` to `bottom`
- (CGFloat)closeCardAtX:(CGFloat)x top:(CGFloat)top bottom:(CGFloat)bottom width:(CGFloat)width {
    NSBox *box = [[NSBox alloc] initWithFrame:NSMakeRect(x, top, width, bottom + kCardPad - top)];
    box.boxType = NSBoxCustom;
    box.titlePosition = NSNoTitle;
    box.cornerRadius = 8.0;
    box.borderWidth = 1.0;
    box.borderColor = [NSColor separatorColor];
    box.fillColor = [[NSColor labelColor] colorWithAlphaComponent:0.035];
    [_page addSubview:box positioned:NSWindowBelow relativeTo:nil];
    return NSMaxY(box.frame);
}

- (CGFloat)addCardTitle:(NSString *)title x:(CGFloat)x y:(CGFloat)y {
    NSTextField *label = [NSTextField labelWithAttributedString:[[NSAttributedString alloc]
        initWithString:title.uppercaseString
            attributes:@{ NSFontAttributeName: [NSFont systemFontOfSize:11 weight:NSFontWeightMedium],
                          NSForegroundColorAttributeName: [NSColor secondaryLabelColor],
                          NSKernAttributeName: @0.6 }]];
    [label sizeToFit];
    label.frameOrigin = NSMakePoint(x, y);
    [_page addSubview:label];
    return y + label.frame.size.height + 10;
}

- (CGFloat)addHeading:(NSString *)text x:(CGFloat)x y:(CGFloat)y width:(CGFloat)width {
    NSTextField *label = [NSTextField labelWithString:text];
    label.font = [NSFont systemFontOfSize:13];
    label.frame = NSMakeRect(x, y, width, 17);
    [_page addSubview:label];
    return y + 21;
}

// One-line description, wrapped to the width; `lines` reserves height for
// text that changes
- (NSTextField *)addHint:(NSString *)text x:(CGFloat)x y:(CGFloat *)y width:(CGFloat)width lines:(int)lines {
    NSTextField *hint = [NSTextField wrappingLabelWithString:text];
    hint.font = [NSFont systemFontOfSize:11];
    hint.textColor = [NSColor secondaryLabelColor];
    hint.preferredMaxLayoutWidth = width;
    CGFloat height = [hint.cell cellSizeForBounds:NSMakeRect(0, 0, width, 1000)].height;
    height = std::max(height, (CGFloat)lines * 14.0);
    hint.frame = NSMakeRect(x, *y, width, height);
    [_page addSubview:hint];
    *y += height;
    return hint;
}

- (NSPopUpButton *)addPopup:(NSArray<NSString *> *)titles action:(SEL)action x:(CGFloat)x y:(CGFloat *)y width:(CGFloat)width {
    NSPopUpButton *popup = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(x - 2, *y, width + 4, 26) pullsDown:NO];
    [popup addItemsWithTitles:titles];
    popup.target = _target;
    popup.action = action;
    [_page addSubview:popup];
    *y += 30;
    return popup;
}

- (NSButton *)addCheckbox:(NSString *)title
                     hint:(NSString *)hint
                        x:(CGFloat)x
                        y:(CGFloat *)y
                    width:(CGFloat)width
                   action:(SEL)action {
    NSButton *box = [NSButton checkboxWithTitle:title target:_target action:action];
    box.font = [NSFont systemFontOfSize:13];
    box.frame = NSMakeRect(x, *y, width, 18);
    [_page addSubview:box];
    *y += 21;
    if (hint == nil) {
        *y += 8;
        return box;
    }
    [self addHint:hint x:x + kHintIndent y:y width:width - kHintIndent lines:1];
    *y += kRowGap;
    return box;
}

- (NSTextField *)addSmallLabel:(NSString *)text frame:(NSRect)frame {
    NSTextField *label = [NSTextField labelWithString:text];
    label.font = [NSFont systemFontOfSize:11];
    label.frame = frame;
    [_page addSubview:label];
    return label;
}

#pragma mark - SimPlaylist's own

- (CGFloat)addSubsection:(NSString *)text x:(CGFloat)x y:(CGFloat)y width:(CGFloat)width {
    NSTextField *label = [NSTextField labelWithString:text];
    label.font = [NSFont systemFontOfSize:12 weight:NSFontWeightSemibold];
    label.textColor = [NSColor labelColor];
    label.frame = NSMakeRect(x, y + 4, width, 16);
    [_page addSubview:label];
    return y + 4 + 22;
}

- (NSTextField *)addTextField:(NSString *)text
                  placeholder:(NSString *)placeholder
                            x:(CGFloat)x
                            y:(CGFloat *)y
                        width:(CGFloat)width {
    NSTextField *field = [[NSTextField alloc] initWithFrame:NSMakeRect(x, *y, width, 22)];
    field.stringValue = text;
    field.placeholderString = placeholder;
    id target = _target;
    if ([target conformsToProtocol:@protocol(NSTextFieldDelegate)]) field.delegate = target;
    [_page addSubview:field];
    *y += 26;
    return field;
}

- (NSTextField *)addValueLabel:(NSString *)text x:(CGFloat)x y:(CGFloat)y width:(CGFloat)width {
    NSTextField *label = [NSTextField labelWithString:text];
    label.font = [NSFont systemFontOfSize:13];
    label.textColor = [NSColor secondaryLabelColor];
    label.alignment = NSTextAlignmentRight;
    label.frame = NSMakeRect(x + width - kValueLabelWidth, y, kValueLabelWidth, 17);
    [_page addSubview:label];
    return label;
}

- (NSButton *)addRightButton:(NSString *)title action:(SEL)action x:(CGFloat)x y:(CGFloat)y width:(CGFloat)width {
    NSButton *button = [NSButton buttonWithTitle:title target:_target action:action];
    [button sizeToFit];
    const NSSize size = button.frame.size;
    button.frame = NSMakeRect(x + width - size.width, y, size.width, size.height);
    [_page addSubview:button];
    return button;
}

- (NSBox *)addWarningBox:(NSString *)text lead:(NSString *)lead x:(CGFloat)x y:(CGFloat *)y width:(CGFloat)width {
    const CGFloat textX = kWarningPad + kHintIndent;
    const CGFloat textWidth = std::max<CGFloat>(width - textX - kWarningPad, 1);

    NSMutableAttributedString *string = [[NSMutableAttributedString alloc] init];
    if (lead.length > 0) {
        [string appendAttributedString:[[NSAttributedString alloc]
            initWithString:[lead stringByAppendingString:@" "]
                attributes:@{ NSFontAttributeName: [NSFont systemFontOfSize:11 weight:NSFontWeightSemibold],
                              NSForegroundColorAttributeName: [NSColor labelColor] }]];
    }
    [string appendAttributedString:[[NSAttributedString alloc]
        initWithString:text
            attributes:@{ NSFontAttributeName: [NSFont systemFontOfSize:11],
                          NSForegroundColorAttributeName: [NSColor labelColor] }]];
    NSTextField *label = [NSTextField wrappingLabelWithString:@""];
    label.attributedStringValue = string;
    label.selectable = NO;
    label.preferredMaxLayoutWidth = textWidth;
    const CGFloat textHeight = std::ceil([label.cell cellSizeForBounds:NSMakeRect(0, 0, textWidth, 10000)].height);
    const CGFloat height = std::max(textHeight, kWarningIconSide) + 2 * kWarningPad;

    NSBox *box = [[NSBox alloc] initWithFrame:NSMakeRect(x, *y, width, height)];
    box.boxType = NSBoxCustom;
    box.titlePosition = NSNoTitle;
    box.cornerRadius = 6.0;
    box.borderWidth = 1.0;
    box.borderColor = [[NSColor systemOrangeColor] colorWithAlphaComponent:0.35];
    box.fillColor = [[NSColor systemOrangeColor] colorWithAlphaComponent:0.10];
    box.contentViewMargins = NSZeroSize;
    NSView *content = [[SimPlaylistPrefsWarningContent alloc] initWithFrame:NSMakeRect(0, 0, width, height)];
    box.contentView = content;

    NSImage *symbol = [NSImage imageWithSystemSymbolName:@"exclamationmark.triangle.fill"
                                accessibilityDescription:@"Warning"];
    NSImageView *icon = [NSImageView imageViewWithImage:symbol ?: [[NSImage alloc] init]];
    icon.symbolConfiguration = [NSImageSymbolConfiguration configurationWithPointSize:11 weight:NSFontWeightRegular];
    icon.contentTintColor = [NSColor systemOrangeColor];
    icon.imageScaling = NSImageScaleProportionallyDown;
    icon.frame = NSMakeRect(kWarningPad, kWarningPad, kWarningIconSide, kWarningIconSide);
    [content addSubview:icon];

    label.frame = NSMakeRect(textX, kWarningPad, textWidth, textHeight);
    [content addSubview:label];

    [_page addSubview:box];
    *y += height;
    return box;
}

- (NSButton *)addHelpButtonAfter:(NSView *)anchor text:(NSString *)text topic:(NSString *)topic {
    if ([anchor isKindOfClass:[NSControl class]]) {
        NSRect frame = anchor.frame;
        const CGFloat natural = std::ceil([((NSControl *)anchor).cell cellSize].width);
        if (natural > 0 && natural < frame.size.width) {
            frame.size.width = natural;
            anchor.frame = frame;
        }
    }
    const NSRect around = anchor.frame;
    NSButton *button = [[NSButton alloc]
        initWithFrame:NSMakeRect(NSMaxX(around) + kHelpButtonGap, NSMinY(around) + (NSHeight(around) - kHelpButtonSide) / 2,
                                 kHelpButtonSide, kHelpButtonSide)];
    button.bezelStyle = NSBezelStyleHelpButton;
    button.title = @"";
    button.target = [SimPlaylistPrefsCards class];
    button.action = @selector(helpButtonClicked:);
    button.accessibilityLabel = [@"Help: " stringByAppendingString:topic];
    objc_setAssociatedObject(button, &kHelpTextKey, text, OBJC_ASSOCIATION_COPY_NONATOMIC);
    [(anchor.superview ?: _page) addSubview:button];
    return button;
}

+ (NSPopover *)helpPopoverForButton:(NSButton *)button {
    NSPopover *popover = objc_getAssociatedObject(button, &kHelpPopoverKey);
    if (popover) return popover;

    NSString *text = objc_getAssociatedObject(button, &kHelpTextKey) ?: @"";
    NSFont *font = [NSFont systemFontOfSize:12];
    const NSRect textRect = [text boundingRectWithSize:NSMakeSize(kHelpTextWidth, CGFLOAT_MAX)
                                               options:NSStringDrawingUsesLineFragmentOrigin
                                            attributes:@{ NSFontAttributeName: font }];
    const CGFloat textHeight = std::ceil(textRect.size.height) + 4;

    NSView *content = [[NSView alloc]
        initWithFrame:NSMakeRect(0, 0, kHelpTextWidth + 2 * kHelpInset, textHeight + 2 * kHelpInset)];
    NSTextField *label = [NSTextField wrappingLabelWithString:text];
    label.font = font;
    label.frame = NSMakeRect(kHelpInset, kHelpInset, kHelpTextWidth, textHeight);
    [content addSubview:label];

    NSViewController *controller = [[NSViewController alloc] init];
    controller.view = content;
    popover = [[NSPopover alloc] init];
    popover.contentViewController = controller;
    popover.behavior = NSPopoverBehaviorTransient;
    objc_setAssociatedObject(button, &kHelpPopoverKey, popover, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    return popover;
}

// A help button's action: its popover under it, or closed when it shows. A button in no window (a page laid out
// offscreen) has nowhere to show it.
+ (void)helpButtonClicked:(NSButton *)sender {
    NSPopover *popover = [self helpPopoverForButton:sender];
    if (popover.shown) {
        [popover performClose:nil];
        return;
    }
    if (sender.window == nil) return;
    [popover showRelativeToRect:sender.bounds ofView:sender preferredEdge:NSRectEdgeMaxY];
}

@end
