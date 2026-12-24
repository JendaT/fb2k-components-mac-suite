//
//  JLFileInfoView.mm
//  foo_simplaylist_mac
//

#import "JLFileInfoView.h"

#import "../../../../shared/UIStyles.h"

#include <algorithm>
#include <string>

NSAttributedStringKey const JLFileInfoWholeValueAttribute = @"JLFileInfoWholeValue";

namespace {

using simplaylist::fileinfo::FileInfoView;
using simplaylist::fileinfo::Row;
using simplaylist::fileinfo::Section;

constexpr CGFloat kSidePad = 10;
constexpr CGFloat kButtonSide = 22;
constexpr CGFloat kButtonGap = 4;
constexpr CGFloat kNameMin = 48;
constexpr CGFloat kNameMax = 160;
constexpr CGFloat kNameGap = 12;
// A value's own line break, and the break between several values: a line separator keeps the line in the row's
// paragraph, so it starts under the value column (headIndent) rather than at the name's.
NSString *const kLineSeparator = @"\u2028";

NSString *stringOf(const std::string &text) {
    return [[NSString alloc] initWithBytes:text.data() length:text.size() encoding:NSUTF8StringEncoding] ?: @"";
}

fb2k_ui::SizeVariant variantOf(NSInteger size) {
    return static_cast<fb2k_ui::SizeVariant>(std::clamp<NSInteger>(size, 0, 2));
}

// A value as one line run: line breaks as line separators, a tab as a space so it can't jump past the tab stop.
NSString *shownText(NSString *value) {
    NSString *text = [value stringByReplacingOccurrencesOfString:@"\r\n" withString:kLineSeparator];
    text = [text stringByReplacingOccurrencesOfString:@"\n" withString:kLineSeparator];
    text = [text stringByReplacingOccurrencesOfString:@"\r" withString:kLineSeparator];
    return [text stringByReplacingOccurrencesOfString:@"\t" withString:@" "];
}

NSButton *symbolButton(NSString *symbol, NSString *label) {
    NSImage *image = [NSImage imageWithSystemSymbolName:symbol accessibilityDescription:label];
    NSButton *button = [NSButton buttonWithImage:image ?: [[NSImage alloc] init] target:nil action:nil];
    button.bordered = NO;
    button.imagePosition = NSImageOnly;
    button.imageScaling = NSImageScaleProportionallyDown;
    button.contentTintColor = fb2k_ui::secondaryTextColor();
    button.toolTip = label;
    button.accessibilityLabel = label;
    return button;
}

}  // namespace

@implementation JLFileInfoTextView

- (NSString *)copyTextForSelection {
    NSMutableString *out = [NSMutableString string];
    NSTextStorage *storage = self.textStorage;
    NSString *whole = storage.string;
    bool first = true;
    for (NSValue *value in self.selectedRanges) {
        const NSRange range = NSIntersectionRange(value.rangeValue, NSMakeRange(0, whole.length));
        if (range.length == 0) continue;
        if (!first) [out appendString:@"\n"];
        first = false;
        __block id lastWhole = nil;
        [storage enumerateAttribute:JLFileInfoWholeValueAttribute
                            inRange:range
                            options:0
                         usingBlock:^(id attribute, NSRange run, BOOL *stop) {
                             if ([attribute isKindOfClass:[NSString class]]) {
                                 // A cut value, whole, once however much of it the selection takes.
                                 if (attribute != lastWhole) [out appendString:attribute];
                                 lastWhole = attribute;
                                 return;
                             }
                             lastWhole = nil;
                             [out appendString:[[whole substringWithRange:run] stringByReplacingOccurrencesOfString:kLineSeparator
                                                                                                         withString:@"\n"]];
                         }];
    }
    return out;
}

- (void)copy:(id)sender {
    NSString *text = [self copyTextForSelection];
    if (text.length == 0) return;
    NSPasteboard *pasteboard = [NSPasteboard generalPasteboard];
    [pasteboard clearContents];
    [pasteboard setString:text forType:NSPasteboardTypeString];
}

- (void)copyAllAction:(id)sender {
    if (self.onCopyAll) self.onCopyAll();
}

- (void)copyPathAction:(id)sender {
    if (self.onCopyPath) self.onCopyPath();
}

- (void)showInFinderAction:(id)sender {
    if (self.onShowInFinder && self.showInFinderEnabled) self.onShowInFinder();
}

- (NSMenu *)contextMenu {
    NSMenu *menu = [[NSMenu alloc] initWithTitle:@"File Info"];
    menu.autoenablesItems = NO;
    NSMenuItem *copy = [menu addItemWithTitle:@"Copy" action:@selector(copy:) keyEquivalent:@""];
    copy.target = self;
    copy.enabled = self.selectedRange.length > 0;
    if (self.onCopyAll) {
        [menu addItemWithTitle:@"Copy All" action:@selector(copyAllAction:) keyEquivalent:@""].target = self;
    }
    if (self.onCopyPath) {
        [menu addItemWithTitle:@"Copy Path" action:@selector(copyPathAction:) keyEquivalent:@""].target = self;
    }
    if (self.onShowInFinder) {
        [menu addItem:[NSMenuItem separatorItem]];
        NSMenuItem *finder = [menu addItemWithTitle:@"Show in Finder" action:@selector(showInFinderAction:) keyEquivalent:@""];
        finder.target = self;
        finder.enabled = self.showInFinderEnabled;
    }
    return menu;
}

- (NSMenu *)menuForEvent:(NSEvent *)event {
    return [self contextMenu];
}

@end

@implementation JLFileInfoView {
    NSView *_bar;
    NSBox *_separator;
    NSVisualEffectView *_glass;
    BOOL _empty;
}

- (instancetype)initWithFrame:(NSRect)frameRect {
    self = [super initWithFrame:frameRect];
    if (self) {
        for (NSLayoutConstraintOrientation axis : {NSLayoutConstraintOrientationHorizontal,
                                                   NSLayoutConstraintOrientationVertical}) {
            [self setContentHuggingPriority:1 forOrientation:axis];
            [self setContentCompressionResistancePriority:1 forOrientation:axis];
        }
        _sizeVariant = 1;
        _fill = YES;
        _showsTopRow = YES;
        [self buildParts];
        [self showEmptyText:@(simplaylist::fileinfo::kEmptyText)];
    }
    return self;
}

- (BOOL)isFlipped {
    return YES;
}

- (NSSize)intrinsicContentSize {
    return NSMakeSize(NSViewNoIntrinsicMetric, NSViewNoIntrinsicMetric);
}

- (void)buildParts {
    _bar = [[NSView alloc] initWithFrame:NSZeroRect];
    [self addSubview:_bar];

    _captionLabel = [NSTextField labelWithString:@""];
    _captionLabel.textColor = fb2k_ui::secondaryTextColor();
    _captionLabel.lineBreakMode = NSLineBreakByTruncatingTail;
    _captionLabel.font = fb2k_ui::headerFont(variantOf(_sizeVariant));
    [_bar addSubview:_captionLabel];

    _clipboardButton = symbolButton(@"doc.on.doc", @"Copy All");
    _clipboardButton.target = self;
    _clipboardButton.action = @selector(copyAllClicked:);
    [_bar addSubview:_clipboardButton];

    _finderButton = symbolButton(@"folder", @"Show in Finder");
    _finderButton.target = self;
    _finderButton.action = @selector(finderClicked:);
    _finderButton.enabled = NO;
    [_bar addSubview:_finderButton];

    _separator = [[NSBox alloc] initWithFrame:NSZeroRect];
    _separator.boxType = NSBoxSeparator;
    [self addSubview:_separator];

    _textView = [[JLFileInfoTextView alloc] initWithFrame:NSMakeRect(0, 0, 200, 100)];
    _textView.editable = NO;
    _textView.selectable = YES;
    _textView.richText = NO;
    _textView.drawsBackground = NO;
    _textView.backgroundColor = [NSColor clearColor];
    _textView.textContainerInset = NSMakeSize(kSidePad - 5, 8);
    _textView.autoresizingMask = NSViewWidthSizable;
    _textView.horizontallyResizable = NO;
    _textView.verticallyResizable = YES;
    _textView.textContainer.widthTracksTextView = YES;
    _textView.textContainer.containerSize = NSMakeSize(FLT_MAX, FLT_MAX);
    __weak JLFileInfoView *weakSelf = self;
    _textView.onCopyAll = ^{
        JLFileInfoView *view = weakSelf;
        if (view.onCopyAll) view.onCopyAll();
    };
    _textView.onCopyPath = ^{
        JLFileInfoView *view = weakSelf;
        if (view.onCopyPath) view.onCopyPath();
    };
    _textView.onShowInFinder = ^{
        JLFileInfoView *view = weakSelf;
        if (view.onShowInFinder) view.onShowInFinder();
    };

    _scrollView = [[NSScrollView alloc] initWithFrame:NSZeroRect];
    _scrollView.documentView = _textView;
    _scrollView.hasVerticalScroller = YES;
    _scrollView.hasHorizontalScroller = NO;
    _scrollView.autohidesScrollers = YES;
    _scrollView.drawsBackground = NO;
    _scrollView.backgroundColor = [NSColor clearColor];
    _scrollView.borderType = NSNoBorder;
    [self addSubview:_scrollView];

    _emptyLabel = [NSTextField labelWithString:@""];
    _emptyLabel.textColor = fb2k_ui::secondaryTextColor();
    _emptyLabel.alignment = NSTextAlignmentCenter;
    _emptyLabel.font = [NSFont systemFontOfSize:13];
    _emptyLabel.lineBreakMode = NSLineBreakByWordWrapping;
    _emptyLabel.maximumNumberOfLines = 0;
    [self addSubview:_emptyLabel];
}

- (void)copyAllClicked:(id)sender {
    if (self.onCopyAll) self.onCopyAll();
}

- (void)finderClicked:(id)sender {
    if (self.onShowInFinder) self.onShowInFinder();
}

- (void)resizeSubviewsWithOldSize:(NSSize)oldSize {
    [self layoutParts];
}

- (void)layoutParts {
    const NSRect bounds = self.bounds;
    const CGFloat width = NSWidth(bounds);
    const bool bar = !_empty && _showsTopRow;
    const CGFloat barHeight = bar ? fb2k_ui::headerHeight(variantOf(_sizeVariant)) : 0;
    _glass.frame = bounds;
    _bar.frame = NSMakeRect(0, 0, width, barHeight);
    CGFloat right = width - kSidePad + 3;
    for (NSButton *button in @[_clipboardButton, _finderButton]) {
        button.frame = NSMakeRect(right - kButtonSide, (barHeight - kButtonSide) / 2, kButtonSide, kButtonSide);
        right -= kButtonSide + kButtonGap;
    }
    const CGFloat captionHeight = std::ceil(_captionLabel.intrinsicContentSize.height);
    _captionLabel.frame = NSMakeRect(kSidePad, (barHeight - captionHeight) / 2, std::max<CGFloat>(0, right - kSidePad),
                                     captionHeight);
    _separator.frame = NSMakeRect(0, barHeight, width, bar ? 1 : 0);
    const CGFloat top = bar ? barHeight + 1 : 0;
    _scrollView.frame = NSMakeRect(0, top, width, std::max<CGFloat>(0, NSHeight(bounds) - top));
    const CGFloat labelWidth = std::max<CGFloat>(0, width - 2 * kSidePad);
    const NSSize label = [_emptyLabel.cell cellSizeForBounds:NSMakeRect(0, 0, labelWidth, CGFLOAT_MAX)];
    _emptyLabel.frame = NSMakeRect(kSidePad, std::max<CGFloat>(0, (NSHeight(bounds) - label.height) / 2), labelWidth,
                                   std::ceil(label.height));
}

- (void)setShowsTopRow:(BOOL)showsTopRow {
    if (showsTopRow == _showsTopRow) return;
    _showsTopRow = showsTopRow;
    _bar.hidden = _empty || !showsTopRow;
    _separator.hidden = _bar.hidden;
    [self layoutParts];
}

- (void)setFill:(BOOL)fill {
    if (fill == _fill) return;
    _fill = fill;
    [self setNeedsDisplay:YES];
}

- (void)setOwnBlur:(BOOL)ownBlur {
    if (ownBlur == _ownBlur) return;
    _ownBlur = ownBlur;
    if (ownBlur) {
        // The shared helper, so the material and blending match SimPlaylist's glass mode.
        _glass = (NSVisualEffectView *)fb2k_ui::createGlassContainer(self.bounds);
        _glass.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
        [self addSubview:_glass positioned:NSWindowBelow relativeTo:nil];
    } else {
        [_glass removeFromSuperview];
        _glass = nil;
    }
}

- (void)drawRect:(NSRect)dirtyRect {
    if (_fill) {
        [fb2k_ui::backgroundColor() setFill];
        NSRectFill(dirtyRect);
    }
}

- (BOOL)isShowing {
    return self.window != nil && !self.isHiddenOrHasHiddenAncestor;
}

- (void)viewDidMoveToWindow {
    [super viewDidMoveToWindow];
    if (self.onVisibilityChanged) self.onVisibilityChanged();
}

- (void)viewDidHide {
    [super viewDidHide];
    if (self.onVisibilityChanged) self.onVisibilityChanged();
}

- (void)viewDidUnhide {
    [super viewDidUnhide];
    if (self.onVisibilityChanged) self.onVisibilityChanged();
}

- (void)setCaption:(NSString *)caption {
    _captionLabel.stringValue = caption ?: @"";
}

- (void)showEmptyText:(NSString *)text {
    _empty = YES;
    _emptyLabel.stringValue = text;
    _emptyLabel.hidden = NO;
    _bar.hidden = YES;
    _separator.hidden = YES;
    _scrollView.hidden = YES;
    [_textView.textStorage setAttributedString:[[NSAttributedString alloc] initWithString:@""]];
    _textView.showInFinderEnabled = NO;
    _finderButton.enabled = NO;
    [self layoutParts];
}

- (void)showInfo:(const FileInfoView &)info {
    if (!info.emptyText.empty()) {
        [self setCaption:@""];
        [self showEmptyText:stringOf(info.emptyText)];
        return;
    }
    _empty = NO;
    _emptyLabel.hidden = YES;
    _bar.hidden = !_showsTopRow;
    _separator.hidden = !_showsTopRow;
    _scrollView.hidden = NO;
    _captionLabel.font = fb2k_ui::headerFont(variantOf(_sizeVariant));
    [self setCaption:stringOf(info.caption)];
    const bool finder = !info.finderPath.empty();
    _finderButton.enabled = finder;
    _textView.showInFinderEnabled = finder;
    _clipboardButton.enabled = !info.sections.empty();
    [_textView.textStorage setAttributedString:[JLFileInfoView attributedTextFor:info sizeVariant:_sizeVariant]];
    [_textView setSelectedRange:NSMakeRange(0, 0)];
    [_textView scrollRangeToVisible:NSMakeRange(0, 0)];
    [self layoutParts];
}

+ (NSAttributedString *)attributedTextFor:(const FileInfoView &)info sizeVariant:(NSInteger)sizeVariant {
    const fb2k_ui::SizeVariant variant = variantOf(sizeVariant);
    NSFont *rowFont = fb2k_ui::rowFont(variant);
    NSFont *titleFont = [NSFont systemFontOfSize:fb2k_ui::headerFontSize(variant) weight:NSFontWeightSemibold];
    NSColor *nameColor = fb2k_ui::secondaryTextColor();
    NSColor *valueColor = fb2k_ui::textColor();

    // The name column: the widest name, within limits, so values line up through every section.
    CGFloat widest = kNameMin;
    NSDictionary *nameMeasure = @{NSFontAttributeName : rowFont};
    for (const Section &section : info.sections) {
        for (const Row &row : section.rows) {
            widest = std::max(widest, std::ceil([stringOf(row.name) sizeWithAttributes:nameMeasure].width));
        }
    }
    const CGFloat column = std::min(widest, kNameMax) + kNameGap;

    NSMutableParagraphStyle *rowStyle = [[NSMutableParagraphStyle alloc] init];
    rowStyle.tabStops = @[[[NSTextTab alloc] initWithTextAlignment:NSTextAlignmentLeft location:column options:@{}]];
    rowStyle.defaultTabInterval = column;
    rowStyle.headIndent = column;
    rowStyle.paragraphSpacing = 3;
    rowStyle.lineBreakMode = NSLineBreakByWordWrapping;

    NSMutableAttributedString *text = [[NSMutableAttributedString alloc] init];
    NSDictionary *nameAttributes = @{NSFontAttributeName : rowFont, NSForegroundColorAttributeName : nameColor,
                                     NSParagraphStyleAttributeName : rowStyle};
    NSDictionary *valueAttributes = @{NSFontAttributeName : rowFont, NSForegroundColorAttributeName : valueColor,
                                      NSParagraphStyleAttributeName : rowStyle};
    NSDictionary *moreAttributes = @{NSFontAttributeName : rowFont, NSForegroundColorAttributeName : nameColor,
                                     NSParagraphStyleAttributeName : rowStyle};

    if (!info.notice.empty()) {
        NSMutableParagraphStyle *noticeStyle = [[NSMutableParagraphStyle alloc] init];
        noticeStyle.paragraphSpacing = 6;
        NSFont *italic = [[NSFontManager sharedFontManager] convertFont:rowFont toHaveTrait:NSItalicFontMask];
        [text appendAttributedString:[[NSAttributedString alloc]
                                         initWithString:[stringOf(info.notice) stringByAppendingString:@"\n"]
                                             attributes:@{NSFontAttributeName : italic ?: rowFont,
                                                          NSForegroundColorAttributeName : nameColor,
                                                          NSParagraphStyleAttributeName : noticeStyle}]];
    }
    for (size_t s = 0; s < info.sections.size(); s++) {
        const Section &section = info.sections[s];
        NSMutableParagraphStyle *titleStyle = [[NSMutableParagraphStyle alloc] init];
        titleStyle.paragraphSpacingBefore = text.length > 0 ? 10 : 0;
        titleStyle.paragraphSpacing = 4;
        [text appendAttributedString:[[NSAttributedString alloc]
                                         initWithString:[stringOf(section.title) stringByAppendingString:@"\n"]
                                             attributes:@{NSFontAttributeName : titleFont,
                                                          NSForegroundColorAttributeName : valueColor,
                                                          NSParagraphStyleAttributeName : titleStyle}]];
        for (const Row &row : section.rows) {
            [text appendAttributedString:[[NSAttributedString alloc]
                                             initWithString:[stringOf(row.name) stringByAppendingString:@"\t"]
                                                 attributes:nameAttributes]];
            for (size_t v = 0; v < row.values.size(); v++) {
                if (v > 0) {
                    [text appendAttributedString:[[NSAttributedString alloc] initWithString:kLineSeparator
                                                                                 attributes:valueAttributes]];
                }
                const simplaylist::fileinfo::ShownValue shown = simplaylist::fileinfo::shownValue(row.values[v]);
                const NSUInteger start = text.length;
                [text appendAttributedString:[[NSAttributedString alloc] initWithString:shownText(stringOf(shown.text))
                                                                             attributes:valueAttributes]];
                if (shown.more > 0) {
                    NSString *more = [@" " stringByAppendingString:stringOf(simplaylist::fileinfo::moreText(shown.more))];
                    [text appendAttributedString:[[NSAttributedString alloc] initWithString:more attributes:moreAttributes]];
                    // Copy puts the whole value in place of what shows, the more text included.
                    [text addAttribute:JLFileInfoWholeValueAttribute
                                 value:stringOf(row.values[v])
                                 range:NSMakeRange(start, text.length - start)];
                }
            }
            [text appendAttributedString:[[NSAttributedString alloc] initWithString:@"\n" attributes:valueAttributes]];
        }
    }
    // No trailing line break: the last row ends the text.
    if (text.length > 0 && [text.string hasSuffix:@"\n"]) [text deleteCharactersInRange:NSMakeRange(text.length - 1, 1)];
    return text;
}

@end
