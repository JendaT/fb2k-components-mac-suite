//
//  BiographyContentView.mm
//  foo_jl_biography_mac
//
//  Main content view displaying biography
//

#import "BiographyContentView.h"
#import "../Core/ArtistImage.h"
#import "ArtistGalleryView.h"
#import "BiographyCreditView.h"
#import "Bridge.h"
#import <QuartzCore/QuartzCore.h>
#include "biography/BiographyText.h"
#include "biography/CreditText.h"
#include "biography/PanelLayout.h"

@interface BiographyContentView () <NSTextViewDelegate, ArtistGalleryViewDelegate>

// Artist image gallery (at top)
@property (nonatomic, strong, readwrite) ArtistGalleryView *galleryView;

// Main text view for scrollable biography content
@property (nonatomic, strong) NSScrollView *scrollView;
@property (nonatomic, strong) NSTextView *textView;

// Fixed bottom bar
@property (nonatomic, strong) NSView *bottomBar;
@property (nonatomic, strong) BiographyCreditView *creditView;
@property (nonatomic, strong) NSScrollView *tagsScrollView;
@property (nonatomic, strong) NSStackView *tagsStack;

@end

@implementation BiographyContentView {
    std::string _name, _text;                                      // of the article that is shown
    std::vector<jl::MenuItem> _texts;
    std::string _sourcePage;
}

- (instancetype)initWithFrame:(NSRect)frameRect {
    self = [super initWithFrame:frameRect];
    if (self) {
        [self setupUI];
    }
    return self;
}

- (void)setupUI {
    [self setContentHuggingPriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];
    [self setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];

    // 1. Create bottom bar FIRST (will be at bottom)
    [self createBottomBar];

    // 2. Create gallery view (at top)
    [self createGalleryView];

    // 3. Create scroll view with text view
    [self createScrollView];

}

- (void)createGalleryView {
    self.galleryView = [[ArtistGalleryView alloc] initWithFrame:NSZeroRect];
    self.galleryView.delegate = self;
    self.galleryView.hidden = YES;  // Hidden until images are loaded
    [self addSubview:self.galleryView];
}

- (void)createBottomBar {
    self.bottomBar = [[NSView alloc] initWithFrame:NSZeroRect];

    self.creditView = [[BiographyCreditView alloc] initWithFrame:NSZeroRect];
    [self.creditView setTextColor:NSColor.tertiaryLabelColor linkColor:NSColor.secondaryLabelColor size:10 alignment:NSTextAlignmentLeft];
    self.creditView.hidden = YES;
    __weak typeof(self) weakSelf = self;
    self.creditView.onTexts = ^{ [weakSelf openTextMenu]; };

    // Tags stack inside a horizontal scroll view
    self.tagsStack = [[NSStackView alloc] init];
    self.tagsStack.orientation = NSUserInterfaceLayoutOrientationHorizontal;
    self.tagsStack.spacing = 6;

    self.tagsScrollView = [[NSScrollView alloc] initWithFrame:NSZeroRect];
    self.tagsScrollView.documentView = self.tagsStack;
    self.tagsScrollView.hasHorizontalScroller = NO;  // Hide scroller but allow scrolling
    self.tagsScrollView.hasVerticalScroller = NO;
    self.tagsScrollView.horizontalScrollElasticity = NSScrollElasticityAllowed;
    self.tagsScrollView.drawsBackground = NO;
    self.tagsScrollView.backgroundColor = [NSColor clearColor];
    self.tagsScrollView.hidden = YES;

    [self.bottomBar addSubview:self.creditView];
    [self.bottomBar addSubview:self.tagsScrollView];
    [self addSubview:self.bottomBar];
}

- (void)createScrollView {
    // Create text view
    self.textView = [[NSTextView alloc] initWithFrame:NSZeroRect];
    self.textView.editable = NO;
    self.textView.selectable = YES;
    self.textView.backgroundColor = [NSColor clearColor];
    self.textView.drawsBackground = NO;
    self.textView.textColor = [NSColor secondaryLabelColor];
    self.textView.font = [NSFont systemFontOfSize:13];
    self.textView.delegate = self;
    self.textView.textContainerInset = NSMakeSize(12, 12);
    self.textView.autoresizingMask = NSViewWidthSizable;
    [self.textView.textContainer setWidthTracksTextView:YES];
    [self.textView.textContainer setContainerSize:NSMakeSize(FLT_MAX, FLT_MAX)];
    self.textView.horizontallyResizable = NO;
    self.textView.verticallyResizable = YES;

    // Create scroll view
    self.scrollView = [[NSScrollView alloc] initWithFrame:NSZeroRect];
    self.scrollView.documentView = self.textView;
    self.scrollView.hasVerticalScroller = YES;
    self.scrollView.hasHorizontalScroller = NO;
    self.scrollView.autohidesScrollers = YES;
    self.scrollView.drawsBackground = NO;
    self.scrollView.backgroundColor = [NSColor clearColor];

    [self addSubview:self.scrollView];
}

#pragma mark - Layout

- (void)layout {
    [super layout];

    CGFloat galleryHeight = self.galleryView.hidden ? 0 : self.galleryView.galleryHeight;
    std::optional<double> credit;
    if (!self.creditView.hidden) credit = [self.creditView sizeForWidth:jl::biography::creditWidth(self.bounds.size.width)].height;
    const auto layout = jl::biography::panelLayout(jl::size(self.bounds.size), credit, !self.tagsScrollView.hidden, galleryHeight);

    self.bottomBar.frame = jl::cg(layout.bottomBar);
    [self layoutBottomBar:credit];
    self.galleryView.frame = jl::cg(layout.gallery);
    self.scrollView.frame = jl::cg(layout.text);

    // Update text view width
    NSSize containerSize = self.textView.textContainer.containerSize;
    containerSize.width = layout.lineWidth;
    self.textView.textContainer.containerSize = containerSize;
    [self.textView.layoutManager ensureLayoutForTextContainer:self.textView.textContainer];
    [self.textView sizeToFit];
}

- (void)layoutBottomBar:(std::optional<double>)credit {
    const auto layout = jl::biography::bottomBarLayout(jl::size(self.bottomBar.bounds.size), credit, !self.tagsScrollView.hidden);
    if (layout.credit) self.creditView.frame = jl::cg(*layout.credit);
    if (layout.tags) {
        self.tagsScrollView.frame = jl::cg(*layout.tags);
        // Size the tags stack to fit its content
        [self.tagsStack setFrameSize:NSMakeSize(self.tagsStack.fittingSize.width, jl::biography::kTagRowHeight)];
    }
}

#pragma mark - Scroll

- (void)scrollToBeginning {
    // Use NSTextView's built-in method to scroll to beginning
    [self.textView scrollToBeginningOfDocument:nil];
}

#pragma mark - Content

- (void)updateWithPage:(const jl::biography::ArtistPage &)page calendar:(const jl::LocalCalendar &)calendar {
    NSMutableAttributedString *content = [[NSMutableAttributedString alloc] init];
    for (const auto &run : jl::biography::articleText(page, calendar)) {
        NSMutableDictionary *attributes = [NSMutableDictionary dictionary];
        if (run.font) {
            attributes[NSFontAttributeName] = jl::font(*run.font);
            attributes[NSForegroundColorAttributeName] = jl::colour({run.colour}, nil);
        }
        if (run.action != jl::biography::kNoAction) attributes[NSLinkAttributeName] = @(run.action).stringValue;
        [content appendAttributedString:[[NSAttributedString alloc] initWithString:jl::ns(run.text) attributes:attributes]];
    }
    // Set only if it changes, for the sake of what is selected.
    if (![self.textView.string isEqualToString:content.string]) [self.textView.textStorage setAttributedString:content];

    const auto credit = jl::biography::pageCredit(page);
    [self.creditView showRuns:credit];
    self.creditView.hidden = credit.empty();
    _texts = jl::biography::textMenu(page);
    _sourcePage = page.texts.empty() ? std::string() : jl::biography::webUrl(page.texts.front().credit.pageUrl);

    [self updateTags:jl::ns(page.tags)];
    [self updateImages:page];

    // Force layout
    [self setNeedsLayout:YES];
    [self layoutSubtreeIfNeeded];

    const std::string text = page.texts.empty() ? std::string() : page.texts.front().text;
    if (page.who.name == _name && text == _text) return;
    _name = page.who.name;
    _text = text;
    // PERF-11: Force synchronous text layout then scroll once
    [self.textView.layoutManager ensureLayoutForTextContainer:self.textView.textContainer];
    [self scrollToBeginning];
}

- (void)updateImages:(const jl::biography::ArtistPage &)page {
    if (page.images.empty()) {
        if (!page.imagesPending) [self.galleryView clear];
        else if (!self.galleryView.isLoading) self.galleryView.isLoading = YES;
        self.galleryView.hidden = !page.imagesPending;
        return;
    }
    NSMutableArray<ArtistImage *> *images = [NSMutableArray arrayWithCapacity:page.images.size()];
    for (const auto &image : page.images) [images addObject:[[ArtistImage alloc] initWithCore:image]];
    if (self.galleryView.isLoading || ![self.galleryView.images isEqualToArray:images]) self.galleryView.images = images;
    self.galleryView.hidden = NO;
}

- (void)updateTags:(NSArray<NSString *> *)tags {
    // Clear existing
    for (NSView *v in [self.tagsStack.arrangedSubviews copy]) {
        [self.tagsStack removeArrangedSubview:v];
        [v removeFromSuperview];
    }

    if (tags.count == 0) {
        self.tagsScrollView.hidden = YES;
        return;
    }

    // Show more tags since they're scrollable now
    NSUInteger max = MIN(tags.count, jl::biography::kMaxTags);
    for (NSUInteger i = 0; i < max; i++) {
        NSTextField *tag = [NSTextField labelWithString:tags[i]];
        tag.font = [NSFont systemFontOfSize:11];
        tag.textColor = [NSColor secondaryLabelColor];
        tag.backgroundColor = [NSColor quaternaryLabelColor];
        tag.drawsBackground = YES;
        tag.wantsLayer = YES;
        tag.layer.cornerRadius = 4;
        tag.alignment = NSTextAlignmentCenter;
        [self.tagsStack addArrangedSubview:tag];
    }
    self.tagsScrollView.hidden = NO;
}

- (void)openTextMenu {
    __weak typeof(self) weakSelf = self;
    NSMenu *menu = jl::menu(_texts, [weakSelf](int chosen) { [weakSelf pickText:chosen]; });
    [menu popUpMenuPositioningItem:nil atLocation:NSMakePoint(NSMinX(self.creditView.frame), NSMaxY(self.creditView.frame)) inView:self.bottomBar];
}

- (void)pickText:(int)chosen {
    if (chosen == jl::biography::kOpenSourcePage) {
        [NSWorkspace.sharedWorkspace openURL:[NSURL URLWithString:jl::ns(_sourcePage)]];
    } else if ([self.delegate respondsToSelector:@selector(contentView:didPickTextOf:)]) {
        [self.delegate contentView:self didPickTextOf:static_cast<jl::biography::BiographySource>(chosen)];
    }
}

#pragma mark - NSTextViewDelegate

- (BOOL)textView:(NSTextView *)textView clickedOnLink:(id)link atIndex:(NSUInteger)index {
    const int action = [link intValue];
    if (action == jl::biography::kChooseArtist) {
        if ([self.delegate respondsToSelector:@selector(contentViewWantsChooser:)]) [self.delegate contentViewWantsChooser:self];
    } else if (action >= 0 && [self.delegate respondsToSelector:@selector(contentView:didPickSimilarAtIndex:)]) {
        [self.delegate contentView:self didPickSimilarAtIndex:static_cast<NSUInteger>(action)];
    }
    return YES;
}

- (NSMenu *)textView:(NSTextView *)textView menu:(NSMenu *)itsOwn forEvent:(NSEvent *)event atIndex:(NSUInteger)index {
    if (![self.delegate respondsToSelector:@selector(menuOfContentView:)]) return itsOwn;
    NSMenu *menu = [self.delegate menuOfContentView:self];
    if (textView.selectedRange.length > 0) {
        NSMenuItem *copy = [[NSMenuItem alloc] initWithTitle:@"Copy" action:@selector(copy:) keyEquivalent:@""];
        copy.target = textView;
        [menu insertItem:copy atIndex:0];
        [menu insertItem:NSMenuItem.separatorItem atIndex:1];
    }
    return menu;
}

#pragma mark - ArtistGalleryViewDelegate

- (void)galleryView:(ArtistGalleryView *)view didSelectImageAtIndex:(NSUInteger)index {
    NSLog(@"[Gallery/ContentView] didSelectImageAtIndex:%lu, delegate: %@", (unsigned long)index, self.delegate);
    if ([self.delegate respondsToSelector:@selector(contentView:didSelectGalleryImageAtIndex:)]) {
        [self.delegate contentView:self didSelectGalleryImageAtIndex:index];
    }
}

- (NSMenu *)galleryView:(ArtistGalleryView *)view menuForImageAtIndex:(NSUInteger)index {
    return [self.delegate respondsToSelector:@selector(contentView:menuForImageAtIndex:)] ? [self.delegate contentView:self menuForImageAtIndex:index] : nil;
}

- (NSSize)intrinsicContentSize {
    return NSMakeSize(-1, -1);
}

@end
