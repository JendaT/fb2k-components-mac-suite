//
//  JLFileInfoView.mm
//  foo_simplaylist_mac
//

#import "JLFileInfoView.h"

#import "../../../../shared/UIStyles.h"

#include "Bridge.h"
#include "Services.h"
#include "simplaylist/FileInfoText.h"

#include <string>
#include <vector>

namespace {

namespace fi = simplaylist::fileinfo;
using fi::FileInfoView;

jl::TextMeasurer &measurer() {
    static const auto *made = new std::shared_ptr<jl::TextMeasurer>(jl::makeTextMeasurer());
    return **made;
}

NSParagraphStyle *paragraphStyle(const fi::ParagraphLook &look) {
    NSMutableParagraphStyle *style = [[NSMutableParagraphStyle alloc] init];
    style.paragraphSpacingBefore = look.before;
    style.paragraphSpacing = look.after;
    if (look.indent > 0) {
        style.tabStops = @[[[NSTextTab alloc] initWithTextAlignment:NSTextAlignmentLeft location:look.indent options:@{}]];
        style.defaultTabInterval = look.indent;
        style.headIndent = look.indent;
    }
    return style;
}

NSAttributedString *attributed(const fi::FileInfoText &text, jl::ui::SizeVariant size) {
    NSMutableAttributedString *out = [[NSMutableAttributedString alloc] initWithString:jl::ns(text.text)];
    [out beginEditing];
    NSParagraphStyle *style = nil;
    const fi::ParagraphLook *look = nullptr;
    for (const fi::TextRun &run : text.runs) {
        if (!look || !(*look == run.paragraph)) style = paragraphStyle(run.paragraph);
        look = &run.paragraph;
        [out setAttributes:@{NSFontAttributeName : jl::font(fi::fontOf(run.kind, size)),
                             NSForegroundColorAttributeName : jl::colour({fi::colourOf(run.kind)}, nil),
                             NSParagraphStyleAttributeName : style}
                     range:NSMakeRange(run.range.at, run.range.length)];
    }
    [out endEditing];
    return out;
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

@interface JLFileInfoTextView ()
- (void)setText:(fi::FileInfoText)text size:(jl::ui::SizeVariant)size;
@end

@implementation JLFileInfoTextView {
    fi::FileInfoText _text;
}

- (void)setText:(fi::FileInfoText)text size:(jl::ui::SizeVariant)size {
    _text = std::move(text);
    [self.textStorage setAttributedString:attributed(_text, size)];
}

- (NSString *)copyTextForSelection {
    std::vector<fi::TextRange> selected;
    for (NSValue *value in self.selectedRanges) selected.push_back({value.rangeValue.location, value.rangeValue.length});
    return jl::ns(_text.copied(selected));
}

- (void)copy:(id)sender {
    NSString *text = [self copyTextForSelection];
    if (text.length == 0) return;
    NSPasteboard *pasteboard = [NSPasteboard generalPasteboard];
    [pasteboard clearContents];
    [pasteboard setString:text forType:NSPasteboardTypeString];
}

- (void)perform:(fi::Action)action {
    switch (action) {
        case fi::Action::Copy:
            [self copy:nil];
            break;
        case fi::Action::CopyAll:
            if (self.onCopyAll) self.onCopyAll();
            break;
        case fi::Action::CopyPath:
            if (self.onCopyPath) self.onCopyPath();
            break;
        case fi::Action::ShowFile:
            if (self.onShowInFinder && self.showInFinderEnabled) self.onShowInFinder();
            break;
    }
}

- (NSMenu *)contextMenu {
    __weak JLFileInfoTextView *weakSelf = self;
    NSMenu *menu = jl::menu(fi::contextMenu(self.selectedRange.length > 0, self.showInFinderEnabled),
                            [weakSelf](int id) { [weakSelf perform:static_cast<fi::Action>(id)]; });
    menu.title = @"File Info";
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
    fi::PartsShown _shown;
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
        [self showInfo:FileInfoView{.emptyText = fi::kEmptyText}];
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
    _captionLabel.font = jl::font(fi::captionFont(fi::sizeVariantOf(_sizeVariant)));
    [_bar addSubview:_captionLabel];

    _clipboardButton = symbolButton(@"doc.on.doc", @(fi::kCopyAllTitle));
    _clipboardButton.target = self;
    _clipboardButton.action = @selector(copyAllClicked:);
    [_bar addSubview:_clipboardButton];

    _finderButton = symbolButton(@"folder", @(fi::kShowInFinderTitle));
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
    _textView.textContainerInset = NSMakeSize(fi::kSidePad - _textView.textContainer.lineFragmentPadding, fi::kTextTopPad);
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
    _emptyLabel.font = jl::font(fi::emptyTextFont());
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
    const NSSize size = self.bounds.size;
    const NSSize empty = [_emptyLabel.cell cellSizeForBounds:NSMakeRect(0, 0, fi::emptyTextWidth(size.width), CGFLOAT_MAX)];
    const fi::PartPlaces at = fi::placeParts(jl::size(size), fi::sizeVariantOf(_sizeVariant), _shown.topRow,
                                             _captionLabel.intrinsicContentSize.height, empty.height);
    _glass.frame = self.bounds;
    _bar.frame = jl::cg(at.topRow);
    _clipboardButton.frame = jl::cg(at.copyAll);
    _finderButton.frame = jl::cg(at.showFile);
    _captionLabel.frame = jl::cg(at.caption);
    _separator.frame = jl::cg(at.separator);
    _scrollView.frame = jl::cg(at.text);
    _emptyLabel.frame = jl::cg(at.emptyText);
}

- (void)setShowsTopRow:(BOOL)showsTopRow {
    if (showsTopRow == _showsTopRow) return;
    _showsTopRow = showsTopRow;
    _shown.topRow = _shown.text && showsTopRow;
    _bar.hidden = _separator.hidden = !_shown.topRow;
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

- (void)showInfo:(const FileInfoView &)info {
    const jl::ui::SizeVariant size = fi::sizeVariantOf(_sizeVariant);
    _shown = fi::partsShown(info, _showsTopRow);
    _bar.hidden = _separator.hidden = !_shown.topRow;
    _scrollView.hidden = !_shown.text;
    _emptyLabel.hidden = !_shown.emptyText;
    _clipboardButton.enabled = _shown.copyAll;
    _finderButton.enabled = _shown.showFile;
    _textView.showInFinderEnabled = _shown.showFile;
    if (_shown.text) _captionLabel.font = jl::font(fi::captionFont(size));
    [self setCaption:jl::ns(info.caption)];
    if (_shown.emptyText) _emptyLabel.stringValue = jl::ns(info.emptyText);
    [_textView setText:fi::fileInfoText(info, size, measurer()) size:size];
    if (_shown.text) {
        [_textView setSelectedRange:NSMakeRange(0, 0)];
        [_textView scrollRangeToVisible:NSMakeRange(0, 0)];
    }
    [self layoutParts];
}

+ (NSAttributedString *)attributedTextFor:(const FileInfoView &)info sizeVariant:(NSInteger)sizeVariant {
    const jl::ui::SizeVariant size = fi::sizeVariantOf(sizeVariant);
    return attributed(fi::fileInfoText(info, size, measurer()), size);
}

@end
