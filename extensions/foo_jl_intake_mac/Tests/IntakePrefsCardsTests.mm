//
//  IntakePrefsCardsTests.mm
//  foo_jl_intake_mac
//
//  The preferences page's cards (UI/IntakePrefsCards.h), laid out with no
//  window. The box's style (custom, radius 8, 1 pt separatorColor border,
//  labelColor at 0.035, no content margins). A card's height is its content
//  plus 14 pt above and below, its content 14 pt in from the box's outer
//  edge; a 7-line hint makes it taller, and a hint whose text grows makes it
//  taller when measured again (same views). No content goes past 302 pt
//  (620 for the wide card); the wide card at 302 and back re-measures with
//  the same views, its hints wrapping at the new width. The share links
//  hint at 274 pt measures more than one line and the card holds them all;
//  over wrap widths within a few points of a text's one-line width (the old
//  page's clipping bug: wrap width taken from the frame, 4 pt wider than the
//  alignment rect), every hint draws all its lines, at 10 and 11 pt, indented
//  or not. A card label's wrap width is its preferredMaxLayoutWidth and its
//  width constraint; its text, font and wrap width changes reach the nearest
//  IntakePrefsReflowing ancestor, measuring does not. A value row wraps its
//  value beside its label and grows with it (no row squeezes a taller view
//  to a shorter one's height). The helpers' fonts,
//  colours, indents and gaps; the column counts at the coordinator's pane
//  widths less a legacy scroller. A label that hides when empty: hidden and
//  shown with its text (each way of setting one), the card measured without
//  it and with it, hiding and showing reaching the page. The bun hint's paths
//  with word joiners never break inside a path at any width from 160 to
//  330 pt (the plain text does, after a "/", at 274), and the plain text
//  comes back without them. A disclosure closed takes no more room than its
//  row, opened the card grows by its views; opening, closing and clicking its
//  triangle or title reach the page. Only NSApplication is started.
//
// TEST_DEPS: src/UI/IntakePrefsCards.mm src/Core/IntakePrefsLayout.mm
// TEST_FRAMEWORKS: AppKit

#import <AppKit/AppKit.h>

#import "../src/UI/IntakePrefsCards.h"
#include "TestHarness.h"

#include <cmath>
#include <initializer_list>
#include <string>
#include <utility>
#include <vector>

using namespace intake::prefs_layout;

// A page stand-in: flipped, and counts the reflow calls.
@interface CardsTestPage : NSView <IntakePrefsReflowing>
@property (nonatomic) int calls;
@property (nonatomic, weak) NSTextField *lastLabel;
@end

@implementation CardsTestPage
- (BOOL)isFlipped {
    return YES;
}
- (void)prefsCardLabelDidChange:(nullable NSTextField *)label {
    _calls++;
    _lastLabel = label;
}
@end

@interface CardsTestTarget : NSObject
@property (nonatomic) int clicks;
@end

@implementation CardsTestTarget
- (void)toggled:(id)sender {
    _clicks++;
}
@end

namespace {

NSString *const kRejectHint = @"Lists the albums and asks for an optional reason. Off: Reject runs at once, without a "
                              @"reason.";
NSString *const kShareHint = @"Symlinks to the music share, one per line. Spell each link as foobar2000's items do, "
                             @"letter case included. Their rows match the share's releases while the link points at "
                             @"a mounted share.";
NSString *const kColoursHint = @"Row backgrounds, with opacity. Icons that take a colour use it at full opacity; on a "
                               @"tint of 60% opacity or more they use the text colour. No tint: normal background, "
                               @"normal icon colour.";
NSString *const kScanHint = @"Runs intake scan on an income folder 60 s after new files stop arriving there. Folders "
                            @"on this Mac are also scanned once at startup.";
NSString *const kSevenLines = @"line 1\nline 2\nline 3\nline 4\nline 5\nline 6\nline 7";

const CGFloat kTol = 0.5;

// A view with a fixed height and no intrinsic width.
NSView *fixedView(CGFloat height) {
    NSView *view = [[NSView alloc] initWithFrame:NSZeroRect];
    view.translatesAutoresizingMaskIntoConstraints = NO;
    [view.heightAnchor constraintEqualToConstant:height].active = YES;
    return view;
}

NSTextField *field() {
    NSTextField *f = [[NSTextField alloc] initWithFrame:NSZeroRect];
    f.font = [NSFont systemFontOfSize:11];
    f.placeholderString = @"/synthetic/path";
    return f;
}

// The height a label's cell needs to draw all its text at its frame's width.
CGFloat neededHeight(NSTextField *label) {
    return [label.cell cellSizeForBounds:NSMakeRect(0, 0, NSWidth(label.frame), 100000)].height;
}

// `view`'s frame in the box's (unflipped) coordinates.
NSRect inBox(NSBox *box, NSView *view) {
    return [box convertRect:view.frame fromView:view.superview];
}

// Measures, lays the box out, returns the height.
CGFloat measureAndLayOut(IntakePrefsCard *card) {
    const CGFloat height = [card measure];
    [card.box layoutSubtreeIfNeeded];
    return height;
}

void forEachDescendant(NSView *view, void (^block)(NSView *)) {
    for (NSView *sub in view.subviews) {
        block(sub);
        forEachDescendant(sub, block);
    }
}

// Every view inside the box horizontally, and every arranged view's
// alignment rect inside the stack's content width.
int widthViolations(IntakePrefsCard *card) {
    __block int bad = 0;
    NSBox *box = card.box;
    forEachDescendant(box.contentView, ^(NSView *view) {
        if (view.isHidden) return;
        const NSRect r = inBox(box, view);
        if (NSMinX(r) < -kTol || NSMaxX(r) > NSWidth(box.frame) + kTol) bad++;
    });
    for (NSView *view in card.stack.arrangedSubviews) {
        const NSRect a = [view alignmentRectForFrame:view.frame];
        if (NSMinX(a) < -kTol || NSMaxX(a) > card.contentWidth + kTol) bad++;
    }
    return bad;
}

// Every card label in the card draws all its lines.
int clippedLabels(IntakePrefsCard *card) {
    __block int bad = 0;
    forEachDescendant(card.box.contentView, ^(NSView *view) {
        if (![view isKindOfClass:[IntakePrefsCardLabel class]]) return;
        NSTextField *label = (NSTextField *)view;
        if (NSHeight(label.frame) + kTol < neededHeight(label)) bad++;
    });
    return bad;
}

// The content's padding: the stack 14 in from the box's left and top, and at
// least 14 above its bottom.
void checkPadding(IntakePrefsCard *card, const char *what) {
    const NSRect s = inBox(card.box, card.stack);
    const CGFloat height = NSHeight(card.box.frame);
    CHECK_FLOAT_EQ(NSMinX(s), kCardPad, (std::string(what) + ": content 14 from the left").c_str());
    CHECK_FLOAT_EQ(height - NSMaxY(s), kCardPad, (std::string(what) + ": content 14 from the top").c_str());
    CHECK(NSMinY(s) >= kCardPad - kTol, (std::string(what) + ": content at least 14 from the bottom").c_str());
    CHECK_FLOAT_EQ(NSWidth(s), card.contentWidth, (std::string(what) + ": content as wide as the card's").c_str());
}

void testBoxStyle() {
    g_context = "box style";
    IntakePrefsCard *card = [[IntakePrefsCard alloc] initWithWidth:kColumnWidth];
    NSBox *box = card.box;
    CHECK(box.boxType == NSBoxCustom, "custom box");
    CHECK(box.titlePosition == NSNoTitle, "no title");
    CHECK_FLOAT_EQ(box.cornerRadius, 8, "radius 8");
    CHECK_FLOAT_EQ(box.borderWidth, 1, "1 pt border");
    CHECK([box.borderColor isEqual:[NSColor separatorColor]], "separatorColor border");
    CHECK([box.fillColor isEqual:[[NSColor labelColor] colorWithAlphaComponent:0.035]], "labelColor at 0.035");
    CHECK(NSEqualSizes(box.contentViewMargins, NSZeroSize), "no content margins");
    CHECK(!card.stack.translatesAutoresizingMaskIntoConstraints, "the stack uses constraints");
    CHECK(card.stack.orientation == NSUserInterfaceLayoutOrientationVertical, "vertical stack");
    CHECK_FLOAT_EQ(card.width, 302, "card width");
    CHECK_FLOAT_EQ(card.contentWidth, 274, "content width");
    CHECK_FLOAT_EQ(NSWidth(box.frame), 302, "box width");
    CHECK_FLOAT_EQ(NSHeight(box.frame), 28, "an empty card is its padding");
    CHECK_FLOAT_EQ([card measure], 28, "measured empty");
}

void testHeightIsContentPlusPadding() {
    g_context = "height = content + padding";
    IntakePrefsCard *card = [[IntakePrefsCard alloc] initWithWidth:kColumnWidth];
    NSView *block = fixedView(40);
    [card addView:block indent:0 fullWidth:YES gap:0];
    CHECK_FLOAT_EQ(measureAndLayOut(card), 68, "40 + 2 * 14");
    CHECK_FLOAT_EQ(NSHeight(card.box.frame), 68, "the box's height");
    CHECK_FLOAT_EQ(NSWidth(card.box.frame), 302, "the box's width");
    checkPadding(card, "one block");
    const NSRect b = inBox(card.box, block);
    CHECK_FLOAT_EQ(NSMinX(b), 14, "the block 14 from the left");
    CHECK_FLOAT_EQ(NSMinY(b), 14, "the block 14 from the bottom");
    CHECK_FLOAT_EQ(NSWidth(b), 274, "the block full width");

    // Two blocks and a gap: 40 + 10 + 25 + 28.
    IntakePrefsCard *two = [[IntakePrefsCard alloc] initWithWidth:kColumnWidth];
    [two addView:fixedView(40) indent:0 fullWidth:YES gap:10];
    [two addView:fixedView(25) indent:0 fullWidth:YES gap:0];
    CHECK_FLOAT_EQ(measureAndLayOut(two), 103, "40 + 10 + 25 + 2 * 14");
    checkPadding(two, "two blocks");

    // Every helper: the stack's fitting height plus the padding.
    CardsTestTarget *target = [[CardsTestTarget alloc] init];
    IntakePrefsCard *mixed = [[IntakePrefsCard alloc] initWithWidth:kColumnWidth];
    [mixed addTitle:@"Command-line tool"];
    [mixed addHeading:@"CLI path" trailingView:[NSButton buttonWithTitle:@"Browse…" target:nil action:nil]];
    [mixed addView:field() indent:0 fullWidth:YES gap:4];
    [mixed addHint:kScanHint];
    [mixed addRowGap];
    [mixed addSubsection:@"Logging"];
    [mixed addHeading:@"Log level"];
    [mixed addCheckbox:@"Ask before Reject" hint:kRejectHint target:target action:@selector(toggled:)];
    [mixed addCheckbox:@"No hint" hint:nil target:target action:@selector(toggled:)];
    [mixed addRowWithLeading:@[ [IntakePrefsCard smallLabel:@"State:"] ] trailing:@[] alignment:NSLayoutAttributeFirstBaseline];
    const CGFloat height = measureAndLayOut(mixed);
    CHECK_FLOAT_EQ(height, std::ceil(mixed.stack.fittingSize.height) + 28, "fitting height + 2 * 14");
    CHECK(height > 200, "the mixed card has its content's height");
    checkPadding(mixed, "mixed");
    CHECK_EQ(clippedLabels(mixed), 0, "every hint draws all its lines");
    CHECK_EQ(widthViolations(mixed), 0, "nothing past the content width");
    CHECK(!mixed.stack.hasAmbiguousLayout, "the stack's layout is not ambiguous");
}

void testSevenLineHint() {
    g_context = "7-line hint";
    IntakePrefsCard *one = [[IntakePrefsCard alloc] initWithWidth:kColumnWidth];
    [one addHeading:@"Folders"];
    IntakePrefsCardLabel *hint = [one addHint:@"One line."];
    const CGFloat oneHeight = measureAndLayOut(one);

    IntakePrefsCard *seven = [[IntakePrefsCard alloc] initWithWidth:kColumnWidth];
    [seven addHeading:@"Folders"];
    IntakePrefsCardLabel *sevenHint = [seven addHint:kSevenLines];
    const CGFloat sevenHeight = measureAndLayOut(seven);

    const CGFloat line = hint.intrinsicContentSize.height;
    CHECK(line > 10, "a line of an 11 pt hint is over 10 pt");
    CHECK(sevenHeight >= oneHeight + 6 * line - kTol, "six more lines make the card six lines taller");
    CHECK_FLOAT_EQ(sevenHeight, std::ceil(seven.stack.fittingSize.height) + 28, "content + padding");
    CHECK(NSHeight(sevenHint.frame) + kTol >= neededHeight(sevenHint), "all seven lines drawn");
    checkPadding(seven, "seven lines");

    // The same card measured again after its hint grew: taller, same views.
    NSArray<NSView *> *views = [one.stack.arrangedSubviews copy];
    NSBox *box = one.box;
    hint.stringValue = kSevenLines;
    CHECK_FLOAT_EQ(measureAndLayOut(one), sevenHeight, "re-measured as tall as the 7-line card");
    CHECK(one.box == box, "the same box");
    CHECK([one.stack.arrangedSubviews isEqualToArray:views], "the same views");
    CHECK(NSHeight(hint.frame) + kTol >= neededHeight(hint), "all seven lines drawn after the change");
    hint.stringValue = @"One line.";
    CHECK_FLOAT_EQ(measureAndLayOut(one), oneHeight, "and back");
}

void testWidthLimits() {
    g_context = "302 pt";
    CardsTestTarget *target = [[CardsTestTarget alloc] init];
    NSString *longText = [@"" stringByPaddingToLength:200 withString:@"/synthetic/long/path " startingAtIndex:0];
    IntakePrefsCard *card = [[IntakePrefsCard alloc] initWithWidth:kColumnWidth];
    [card addTitle:@"A card title"];
    NSButton *browse = [NSButton buttonWithTitle:@"Browse…" target:nil action:nil];
    NSTextField *heading = [card addHeading:longText trailingView:browse];
    [card addView:field() indent:0 fullWidth:YES gap:4];
    NSTextField *small = [IntakePrefsCard smallLabel:longText];
    small.lineBreakMode = NSLineBreakByTruncatingMiddle;
    [card addView:small indent:0 fullWidth:NO gap:4];
    [card addCheckbox:longText hint:longText target:target action:@selector(toggled:)];
    [card addSubsection:longText];
    [card addHint:longText];
    measureAndLayOut(card);
    CHECK_FLOAT_EQ(NSWidth(card.box.frame), 302, "the box is 302 wide");
    CHECK_EQ(widthViolations(card), 0, "nothing past 302, nothing past the content");
    CHECK_EQ(clippedLabels(card), 0, "every hint draws all its lines");
    // Browse… right-aligned on the heading's row, the heading cut before it.
    NSStackView *row = (NSStackView *)browse.superview;
    const NSRect buttonRect = [browse alignmentRectForFrame:[row convertRect:browse.frame toView:card.stack]];
    const NSRect headingRect = [heading alignmentRectForFrame:[row convertRect:heading.frame toView:card.stack]];
    CHECK_FLOAT_EQ(NSMaxX(buttonRect), 274, "Browse… at the content's right edge");
    CHECK(NSMaxX(headingRect) <= NSMinX(buttonRect) + kTol, "the heading ends before Browse…");
    CHECK_FLOAT_EQ(NSMinX(headingRect), 0, "the heading at the left edge");

    g_context = "wide card";
    IntakePrefsCard *wide = [[IntakePrefsCard alloc] initWithWidth:wideCardWidth(2)];
    CHECK_FLOAT_EQ(wide.contentWidth, 592, "620 - 2 * 14");
    [wide addTitle:@"Income folders"];
    NSButton *scan = [wide addCheckbox:@"Scan income folders automatically" hint:nil target:target action:nil];
    IntakePrefsCardLabel *scanHint = [wide addHint:kScanHint indent:kHintIndent];
    [wide addRowGap];
    NSView *table = fixedView(112);
    [wide addView:table indent:0 fullWidth:YES gap:4];
    IntakePrefsCardLabel *note = [wide addHint:longText];
    const CGFloat wideHeight = measureAndLayOut(wide);
    CHECK_FLOAT_EQ(NSWidth(wide.box.frame), 620, "the wide box is 620 wide");
    CHECK_FLOAT_EQ(note.wrapWidth, 592, "its note wraps at 592");
    CHECK_FLOAT_EQ(scanHint.wrapWidth, 572, "an indented hint at 592 - 20");
    CHECK_FLOAT_EQ(NSWidth(table.frame), 592, "the table full width");
    CHECK_EQ(widthViolations(wide), 0, "nothing past 620");
    CHECK_EQ(clippedLabels(wide), 0, "every hint draws all its lines at 620");

    NSArray<NSView *> *views = [wide.stack.arrangedSubviews copy];
    [wide setWidth:kColumnWidth];
    CHECK_FLOAT_EQ(NSWidth(wide.box.frame), 302, "the box takes 302 at once");
    CHECK_FLOAT_EQ(wide.contentWidth, 274, "content 274");
    CHECK_FLOAT_EQ(note.wrapWidth, 274, "the note wraps at 274");
    CHECK_FLOAT_EQ(scanHint.wrapWidth, 254, "the indented hint at 254");
    const CGFloat narrowHeight = measureAndLayOut(wide);
    CHECK(narrowHeight > wideHeight, "narrower, so taller");
    CHECK_FLOAT_EQ(NSWidth(table.frame), 274, "the table follows");
    CHECK_FLOAT_EQ(NSWidth(wide.box.frame), 302, "302 wide after measuring");
    CHECK_EQ(widthViolations(wide), 0, "nothing past 302");
    CHECK_EQ(clippedLabels(wide), 0, "every hint draws all its lines at 302");
    checkPadding(wide, "wide card at 302");
    CHECK([wide.stack.arrangedSubviews isEqualToArray:views], "the same views at 302");
    CHECK(scan.superview == wide.stack, "the checkbox still in its card");

    [wide setWidth:wideCardWidth(2)];
    CHECK_FLOAT_EQ(measureAndLayOut(wide), wideHeight, "back at 620, as tall as before");
    CHECK_FLOAT_EQ(NSWidth(table.frame), 592, "the table back at 592");
    CHECK([wide.stack.arrangedSubviews isEqualToArray:views], "the same views at 620");
}

void testShareLinksHint() {
    g_context = "share links hint";
    IntakePrefsCard *card = [[IntakePrefsCard alloc] initWithWidth:kColumnWidth];
    [card addTitle:@"Share links"];
    [card addView:fixedView(78) indent:0 fullWidth:YES gap:4];
    IntakePrefsCardLabel *hint = [card addHint:kShareHint];
    const CGFloat lineHeight = [IntakePrefsCardLabel labelWithText:@"x" wrapWidth:274].intrinsicContentSize.height;

    for (CGFloat size : {11.0, 10.0}) {
        g_context = "share links hint at " + std::to_string((int)size) + " pt";
        hint.font = [NSFont systemFontOfSize:size];
        const CGFloat height = measureAndLayOut(card);
        CHECK_FLOAT_EQ(hint.wrapWidth, 274, "wraps at 274");
        CHECK_FLOAT_EQ(NSWidth([hint alignmentRectForFrame:hint.frame]), 274, "drawn at 274");
        CHECK(hint.intrinsicContentSize.height > lineHeight * (size == 11 ? 1.5 : 1.3), "more than one line");
        CHECK(NSHeight(hint.frame) + kTol >= neededHeight(hint), "all its lines drawn");
        CHECK(inBox(card.box, hint).origin.y >= kCardPad - kTol, "inside the card, above the bottom padding");
        CHECK_FLOAT_EQ(height, std::ceil(card.stack.fittingSize.height) + 28, "the card includes all its lines");
        checkPadding(card, "share links");
    }
}

// The old page's bug, at every wrap width near a text's one-line width: a
// label wrapping at w must draw all its lines in the frame it gets.
void testWrapWidthSweep() {
    int bad = 0, cards = 0;
    for (NSString *text in @[ kRejectHint, kColoursHint, kScanHint ]) {
        for (CGFloat size : {11.0, 10.0}) {
            for (CGFloat indent : {0.0, (CGFloat)kHintIndent}) {
                IntakePrefsCardLabel *probe = [IntakePrefsCardLabel labelWithText:text wrapWidth:100000];
                probe.font = [NSFont systemFontOfSize:size];
                // Around the text's one-line width (where the old page cut a
                // line off), and around the card's own content width.
                const CGFloat oneLine = std::ceil(probe.intrinsicContentSize.width);
                for (CGFloat centre : {oneLine, (CGFloat)kInnerWidth - indent}) {
                    for (CGFloat w = centre - 6; w <= centre + 6; w += 0.5) {
                        IntakePrefsCard *card = [[IntakePrefsCard alloc] initWithWidth:w + indent + 2 * kCardPad];
                        IntakePrefsCardLabel *hint = [card addHint:text indent:indent];
                        hint.font = [NSFont systemFontOfSize:size];
                        measureAndLayOut(card);
                        cards++;
                        if (std::fabs(NSWidth([hint alignmentRectForFrame:hint.frame]) - w) > kTol) bad++;
                        if (NSHeight(hint.frame) + kTol < neededHeight(hint)) bad++;
                        if (std::fabs(hint.intrinsicContentSize.height - neededHeight(hint)) > kTol) bad++;
                    }
                }
            }
        }
    }
    g_context = "wrap width sweep (" + std::to_string(cards) + " cards)";
    CHECK(cards > 500, "swept");
    CHECK_EQ(bad, 0, "hints measured at one width and drawn at another");
}

void testCardLabel() {
    g_context = "card label";
    IntakePrefsCardLabel *label = [IntakePrefsCardLabel labelWithText:kRejectHint wrapWidth:200];
    CHECK_FLOAT_EQ(label.preferredMaxLayoutWidth, 200, "wrap width is preferredMaxLayoutWidth");
    CHECK(!label.translatesAutoresizingMaskIntoConstraints, "constraints");
    CHECK_FLOAT_EQ(label.font.pointSize, 11, "11 pt");
    CHECK([label.textColor isEqual:[NSColor secondaryLabelColor]], "secondaryLabelColor");
    auto widthConstraints = [](NSView *view) {
        int count = 0;
        CGFloat constant = -1;
        for (NSLayoutConstraint *c in view.constraints) {
            if (c.active && c.firstItem == view && c.firstAttribute == NSLayoutAttributeWidth && c.secondItem == nil) {
                count++;
                constant = c.constant;
            }
        }
        return std::make_pair(count, constant);
    };
    auto w = widthConstraints(label);
    CHECK_EQ(w.first, 1, "one width constraint");
    CHECK_FLOAT_EQ(w.second, 200, "at the wrap width");
    label.preferredMaxLayoutWidth = 230;
    w = widthConstraints(label);
    CHECK_FLOAT_EQ(label.wrapWidth, 230, "setting preferredMaxLayoutWidth sets the wrap width");
    CHECK_EQ(w.first, 1, "still one width constraint");
    CHECK_FLOAT_EQ(w.second, 230, "following it");
    label.wrapWidth = 0;
    CHECK_EQ(widthConstraints(label).first, 0, "0 removes the width constraint");
    label.wrapWidth = 180;
    w = widthConstraints(label);
    CHECK_EQ(w.first, 1, "and a new wrap width brings one back");
    CHECK_FLOAT_EQ(w.second, 180, "at 180");
}

void testReflow() {
    g_context = "reflow";
    CardsTestPage *page = [[CardsTestPage alloc] initWithFrame:NSMakeRect(0, 0, 660, 600)];
    IntakePrefsCard *card = [[IntakePrefsCard alloc] initWithWidth:kColumnWidth];
    IntakePrefsCardLabel *hint = [card addHint:@"Before."];
    IntakePrefsCardLabel *indented = [card addHint:@"Indented." indent:kHintIndent];
    [page addSubview:card.box];
    measureAndLayOut(card);
    page.calls = 0;

    hint.stringValue = kRejectHint;
    CHECK(page.calls >= 1, "a text change reaches the page");
    CHECK(page.lastLabel == hint, "naming the label");
    int calls = page.calls;
    hint.attributedStringValue = [[NSAttributedString alloc] initWithString:kSevenLines];
    CHECK(page.calls > calls, "an attributed text change too");
    calls = page.calls;
    hint.font = [NSFont systemFontOfSize:10];
    CHECK(page.calls > calls, "a font change too");
    calls = page.calls;
    indented.wrapWidth = 200;
    CHECK(page.calls > calls, "a wrap width change too");
    CHECK(page.lastLabel == indented, "naming that label");

    calls = page.calls;
    measureAndLayOut(card);
    [card measure];
    CHECK_EQ(page.calls, calls, "measuring and laying out do not");

    [card setWidth:wideCardWidth(2)];
    CHECK(page.calls > calls, "a new card width does (its hints' wrap widths)");
    CHECK_FLOAT_EQ(indented.wrapWidth, 572, "the indented hint follows the card");

    // A label under no reflowing view: nothing to tell, nothing breaks.
    IntakePrefsCard *loose = [[IntakePrefsCard alloc] initWithWidth:kColumnWidth];
    IntakePrefsCardLabel *orphan = [loose addHint:@"Alone."];
    orphan.stringValue = kRejectHint;
    CHECK_FLOAT_EQ(orphan.wrapWidth, 274, "an orphan keeps its wrap width");
}

void testHelperStyles() {
    g_context = "helper styles";
    CardsTestTarget *target = [[CardsTestTarget alloc] init];
    IntakePrefsCard *card = [[IntakePrefsCard alloc] initWithWidth:kColumnWidth];
    NSTextField *title = [card addTitle:@"Row colours"];
    NSTextField *heading = [card addHeading:@"Log level"];
    NSButton *check = [card addCheckbox:@"Ask before Reject" hint:@"A hint." target:target action:@selector(toggled:)];
    NSTextField *checkHint = card.stack.arrangedSubviews.lastObject;
    NSButton *bare = [card addCheckbox:@"Bare" hint:nil target:target action:@selector(toggled:)];
    NSTextField *sub = [card addSubsection:@"Logging"];
    NSStackView *row = [card addRowWithLeading:@[ [IntakePrefsCard smallLabel:@"State:"] ]
                                      trailing:@[ [NSButton buttonWithTitle:@"Reset colours" target:nil action:nil] ]
                                     alignment:NSLayoutAttributeCenterY];
    measureAndLayOut(card);

    CHECK([title.stringValue isEqualToString:@"ROW COLOURS"], "title in capitals");
    NSDictionary *attributes = [title.attributedStringValue attributesAtIndex:0 effectiveRange:nil];
    CHECK_FLOAT_EQ([attributes[NSFontAttributeName] pointSize], 11, "title 11 pt");
    CHECK_FLOAT_EQ([attributes[NSKernAttributeName] doubleValue], 0.6, "title kern 0.6");
    CHECK([attributes[NSForegroundColorAttributeName] isEqual:[NSColor secondaryLabelColor]], "title secondary");
    CHECK_FLOAT_EQ([card.stack customSpacingAfterView:title], 10, "10 under the title");

    CHECK_FLOAT_EQ(heading.font.pointSize, 13, "heading 13 pt");
    CHECK_FLOAT_EQ([card.stack customSpacingAfterView:heading], 4, "4 under a heading");

    CHECK_FLOAT_EQ(check.font.pointSize, 13, "checkbox 13 pt");
    CHECK(check.target == target && check.action == @selector(toggled:), "checkbox target and action");
    [check performClick:nil];
    CHECK_EQ(target.clicks, 1, "a click reaches the target");
    CHECK_FLOAT_EQ([card.stack customSpacingAfterView:check], 3, "3 under a checkbox with a hint");
    CHECK([checkHint isKindOfClass:[IntakePrefsCardLabel class]], "its hint is a card label");
    CHECK_FLOAT_EQ(NSMinX([checkHint alignmentRectForFrame:checkHint.frame]), 20, "the hint 20 in");
    CHECK_FLOAT_EQ(((IntakePrefsCardLabel *)checkHint).wrapWidth, 254, "wrapping at 274 - 20");
    CHECK_FLOAT_EQ([card.stack customSpacingAfterView:checkHint], 12, "the row gap after it");
    CHECK(!checkHint.selectable, "a checkbox's hint not selectable");
    IntakePrefsCard *other = [[IntakePrefsCard alloc] initWithWidth:kColumnWidth];
    CHECK(![other addHint:@"A plain hint."].selectable, "a hint not selectable");
    CHECK_FLOAT_EQ([card.stack customSpacingAfterView:bare], 3 + 8 + 4, "a bare checkbox: 3 + 8, then 4 above a subsection");

    CHECK_FLOAT_EQ(sub.font.pointSize, 12, "subsection 12 pt");
    CHECK([sub.textColor isEqual:[NSColor labelColor]], "subsection labelColor");
    CHECK_FLOAT_EQ([card.stack customSpacingAfterView:sub], 6, "6 under a subsection");

    CHECK(row.orientation == NSUserInterfaceLayoutOrientationHorizontal, "a horizontal row");
    CHECK_FLOAT_EQ(NSWidth(row.frame), 274, "full width");
    CHECK_FLOAT_EQ([card.stack customSpacingAfterView:row], 4, "4 under a row");
    NSView *reset = [row viewsInGravity:NSStackViewGravityTrailing].firstObject;
    CHECK_FLOAT_EQ(NSMaxX([reset alignmentRectForFrame:reset.frame]), 274, "a trailing view right-aligned");

    CHECK_FLOAT_EQ([IntakePrefsCard smallLabel:@"x"].font.pointSize, 11, "small label 11 pt");
    CHECK_EQ(widthViolations(card), 0, "nothing past the content");
}

// A value row (the Status card's): the value wraps beside its label, and a
// value on several lines makes the row and the card taller, never cut to
// the label's height (rows used to hug their views at the views' own
// compression resistance, so the solver could squeeze the taller one).
void testValueRow() {
    g_context = "value row";
    IntakePrefsCard *card = [[IntakePrefsCard alloc] initWithWidth:kColumnWidth];
    [card addTitle:@"Status"];
    const CGFloat labelWidth = 62;
    IntakePrefsCardLabel *value = [card addValueRow:@"Last error:" labelWidth:labelWidth];
    IntakePrefsCardLabel *next = [card addValueRow:@"State:" labelWidth:labelWidth];
    next.stringValue = @"Running";
    NSStackView *row = (NSStackView *)value.superview;
    CHECK([row isKindOfClass:[NSStackView class]] && row.superview == card.stack, "in a row of the card");
    CHECK_FLOAT_EQ(value.wrapWidth, 274 - labelWidth - 8, "wraps at the content less the label and the spacing");
    CHECK([value.textColor isEqual:[NSColor labelColor]], "labelColor");
    CHECK(value.selectable, "selectable");
    CHECK_FLOAT_EQ(value.font.pointSize, 11, "11 pt");
    CHECK_FLOAT_EQ([card.stack customSpacingAfterView:row], 4, "4 under the row");
    value.stringValue = @"None";
    const CGFloat oneLine = measureAndLayOut(card);
    NSTextField *label = [row viewsInGravity:NSStackViewGravityLeading].firstObject;
    CHECK_FLOAT_EQ(NSWidth([label alignmentRectForFrame:label.frame]), labelWidth, "the label as wide as asked");
    CHECK_FLOAT_EQ(NSMinX([value alignmentRectForFrame:value.frame]), labelWidth + 8, "the value 8 right of it");
    CHECK_FLOAT_EQ(NSWidth([value alignmentRectForFrame:value.frame]), value.wrapWidth, "drawn at its wrap width");

    value.stringValue = kScanHint;
    const CGFloat severalLines = measureAndLayOut(card);
    CHECK(severalLines > oneLine + 20, "a value on several lines makes the card taller");
    CHECK(NSHeight(value.frame) + kTol >= neededHeight(value), "all its lines drawn");
    CHECK(NSHeight(row.frame) + kTol >= NSHeight(value.frame), "the row as tall as the value");
    CHECK_EQ(clippedLabels(card), 0, "no label cut off");
    CHECK_EQ(widthViolations(card), 0, "nothing past the content");
    CHECK(!card.stack.hasAmbiguousLayout, "not ambiguous");
    checkPadding(card, "value row");

    // A heading row: Browse… keeps its own height beside a shorter heading.
    IntakePrefsCard *paths = [[IntakePrefsCard alloc] initWithWidth:kColumnWidth];
    NSButton *browse = [NSButton buttonWithTitle:@"Browse…" target:nil action:nil];
    [paths addHeading:@"CLI path" trailingView:browse];
    measureAndLayOut(paths);
    CHECK(NSHeight(browse.frame) + kTol >= browse.intrinsicContentSize.height, "Browse… not squeezed");
    CHECK(NSHeight(browse.superview.frame) + kTol >= NSHeight(browse.frame), "its row as tall as it");
}


// hidesWhenEmpty: hidden while the text is empty, whichever way it is set;
// the card is measured without the label and with it; hiding and showing
// reach the page (a direct hidden change too).
void testHidesWhenEmpty() {
    g_context = "hides when empty";
    CardsTestPage *page = [[CardsTestPage alloc] initWithFrame:NSMakeRect(0, 0, 660, 600)];
    IntakePrefsCard *card = [[IntakePrefsCard alloc] initWithWidth:kColumnWidth];
    [card addTitle:@"Status"];
    [card addView:fixedView(22) indent:0 fullWidth:NO gap:4];  // the buttons' row
    IntakePrefsCardLabel *result = [card addHint:@""];
    IntakePrefsCardLabel *plain = [card addHint:@""];  // hidesWhenEmpty off
    [page addSubview:card.box];
    const CGFloat withEmpty = measureAndLayOut(card);
    CHECK(!result.isHidden && !plain.isHidden, "off by default: an empty label shows");

    result.hidesWhenEmpty = YES;
    CHECK(result.isHidden, "set on an empty label: hidden at once");
    const CGFloat without = measureAndLayOut(card);
    CHECK(without < withEmpty - 8, "the card measured without its line");
    page.calls = 0;

    result.stringValue = @"Running intake version…";
    CHECK(!result.isHidden, "a text shows it");
    CHECK(page.calls >= 1, "showing reaches the page");
    const CGFloat with = measureAndLayOut(card);
    CHECK_FLOAT_EQ(with, withEmpty, "the card measured with its line");
    CHECK_EQ(clippedLabels(card), 0, "drawn whole");

    int calls = page.calls;
    result.stringValue = @"";
    CHECK(result.isHidden, "an empty text hides it");
    CHECK(page.calls > calls, "hiding reaches the page");
    CHECK_FLOAT_EQ(measureAndLayOut(card), without, "measured without it again");

    result.attributedStringValue = [[NSAttributedString alloc] initWithString:@"Reload finished."];
    CHECK(!result.isHidden, "an attributed text shows it");
    result.attributedStringValue = [[NSAttributedString alloc] initWithString:@""];
    CHECK(result.isHidden, "an empty attributed text hides it");
    result.objectValue = @"Not running.";
    CHECK(!result.isHidden, "an object value shows it");
    result.objectValue = @"";
    CHECK(result.isHidden, "an empty one hides it");

    plain.stringValue = @"";
    CHECK(!plain.isHidden, "a label without hidesWhenEmpty stays");

    // A direct change reaches the page too; the same value does not.
    plain.stringValue = @"Shown.";
    measureAndLayOut(card);
    calls = page.calls;
    plain.hidden = YES;
    CHECK(page.calls == calls + 1, "hiding a label reaches the page once");
    plain.hidden = YES;
    CHECK(page.calls == calls + 1, "hiding it again does not");
    plain.hidden = NO;
    CHECK(page.calls == calls + 2, "showing it does");

    result.hidesWhenEmpty = NO;
    result.stringValue = @"";
    CHECK(result.isHidden, "turned off: left as it is");
}

void testDisclosure() {
    g_context = "disclosure";
    // The same card without the disclosure's views.
    IntakePrefsCard *bare = [[IntakePrefsCard alloc] initWithWidth:kColumnWidth];
    [bare addTitle:@"Tool"];
    [bare addDisclosure:@"Use another" open:NO];
    const CGFloat rowOnly = measureAndLayOut(bare);

    CardsTestPage *page = [[CardsTestPage alloc] initWithFrame:NSMakeRect(0, 0, 660, 600)];
    IntakePrefsCard *card = [[IntakePrefsCard alloc] initWithWidth:kColumnWidth];
    [card addTitle:@"Tool"];
    IntakePrefsDisclosure *part = [card addDisclosure:@"Use another" open:NO];
    NSButton *triangle = part.button;
    NSView *row = card.stack.arrangedSubviews.lastObject;
    NSButton *title = (NSButton *)((NSStackView *)row).views.lastObject;
    [card addHeading:@"Path" trailingView:[NSButton buttonWithTitle:@"Browse…" target:nil action:nil]];
    NSTextField *f = field();
    [card addView:f indent:0 fullWidth:YES gap:4];
    IntakePrefsCardLabel *hint = [card addHint:kRejectHint];
    [card endDisclosure];
    [page addSubview:card.box];

    CHECK(!part.isOpen && triangle.state == NSControlStateValueOff, "closed");
    CHECK(f.isHiddenOrHasHiddenAncestor && hint.isHidden, "its views are hidden");
    CHECK(!row.isHidden && !triangle.isHidden, "its row is not");
    CHECK_FLOAT_EQ(measureAndLayOut(card), rowOnly, "the card measured without them");
    CHECK([triangle.accessibilityLabel isEqualToString:@"Use another"], "the triangle has the title");

    page.calls = 0;
    part.open = YES;
    CHECK(page.calls >= 1, "opening reaches the page");
    CHECK(triangle.state == NSControlStateValueOn && !f.isHiddenOrHasHiddenAncestor && !hint.isHidden, "open: shown");
    const CGFloat open = measureAndLayOut(card);
    CHECK(open > rowOnly + 60, "the card measured with them");
    CHECK_EQ(clippedLabels(card), 0, "drawn whole");
    CHECK_EQ(widthViolations(card), 0, "nothing past the card");
    checkPadding(card, "open");

    int calls = page.calls;
    part.open = NO;
    CHECK(page.calls > calls, "closing reaches the page");
    CHECK_FLOAT_EQ(measureAndLayOut(card), rowOnly, "measured without them again");
    checkPadding(card, "closed");

    // A width change while closed: the views have the new width once open.
    [card setWidth:wideCardWidth(2)];
    measureAndLayOut(card);
    part.open = YES;
    measureAndLayOut(card);
    CHECK_FLOAT_EQ(NSWidth([f alignmentRectForFrame:f.frame]), card.contentWidth, "the field follows the card");
    CHECK_FLOAT_EQ(hint.wrapWidth, card.contentWidth, "the hint too");
    [card setWidth:kColumnWidth];
    CHECK_FLOAT_EQ(measureAndLayOut(card), open, "and back");

    // Clicks.
    calls = page.calls;
    [triangle performClick:nil];
    CHECK(!part.isOpen && triangle.state == NSControlStateValueOff && hint.isHidden, "the triangle closes it");
    CHECK(page.calls > calls, "and reaches the page");
    [title performClick:nil];
    CHECK(part.isOpen && triangle.state == NSControlStateValueOn && !hint.isHidden, "its title opens it");
    CHECK(!title.acceptsFirstResponder || title.refusesFirstResponder, "the title is no stop for Tab");

    // What comes after it is not part of it.
    IntakePrefsCardLabel *after = [card addHint:@"After."];
    part.open = NO;
    CHECK(!after.isHidden, "a later view stays");
    measureAndLayOut(card);
    CHECK(NSMaxY(inBox(card.box, after)) <= NSMinY(inBox(card.box, row)) + kTol, "under the row");

    // Open from the start.
    IntakePrefsCard *other = [[IntakePrefsCard alloc] initWithWidth:kColumnWidth];
    IntakePrefsDisclosure *shown = [other addDisclosure:@"Use another" open:YES];
    IntakePrefsCardLabel *inside = [other addHint:@"Inside."];
    CHECK(shown.isOpen && shown.button.state == NSControlStateValueOn && !inside.isHidden, "open from the start");
}

// Where `text` breaks into lines at `width` (11 pt, as a hint): each line's
// end, as a character index.
std::vector<NSUInteger> lineEnds(NSString *text, CGFloat width) {
    NSTextStorage *storage =
        [[NSTextStorage alloc] initWithString:text attributes:@{NSFontAttributeName : [NSFont systemFontOfSize:11]}];
    NSLayoutManager *layout = [[NSLayoutManager alloc] init];
    [storage addLayoutManager:layout];
    NSTextContainer *container = [[NSTextContainer alloc] initWithSize:NSMakeSize(width, 100000)];
    container.lineFragmentPadding = 0;
    [layout addTextContainer:container];
    [layout ensureLayoutForTextContainer:container];
    std::vector<NSUInteger> out;
    NSUInteger glyph = 0;
    while (glyph < layout.numberOfGlyphs) {
        NSRange line;
        [layout lineFragmentRectForGlyphAtIndex:glyph effectiveRange:&line];
        out.push_back(NSMaxRange([layout characterRangeForGlyphRange:line actualGlyphRange:nullptr]));
        glyph = NSMaxRange(line);
    }
    return out;
}

// The number of line breaks inside one of `paths` in `text` at `width`.
int breaksInsidePaths(NSString *text, NSArray<NSString *> *paths, CGFloat width) {
    int bad = 0;
    for (NSUInteger end : lineEnds(text, width)) {
        for (NSString *path in paths) {
            const NSRange r = [text rangeOfString:path];
            if (r.location != NSNotFound && end > r.location && end < NSMaxRange(r)) bad++;
        }
    }
    return bad;
}

void testUnbrokenPaths() {
    g_context = "unbroken paths";
    NSString *const hint = @"Empty: looks in ~/.bun/bin, /opt/homebrew/bin and /usr/local/bin.";
    NSArray<NSString *> *paths = @[ @"~/.bun/bin", @"/opt/homebrew/bin", @"/usr/local/bin" ];
    NSString *shown = IntakePrefsUnbrokenPaths(hint);
    NSMutableArray<NSString *> *shownPaths = [NSMutableArray array];
    for (NSString *path in paths) [shownPaths addObject:IntakePrefsUnbrokenPaths(path)];

    CHECK([shown isEqualToString:@"Empty: looks in ~/\u2060.bun/\u2060bin, /\u2060opt/\u2060homebrew/\u2060bin and "
                                 @"/\u2060usr/\u2060local/\u2060bin."],
          "a word joiner after each /");
    CHECK([IntakePrefsPlainText(shown) isEqualToString:hint], "the plain text back");
    CHECK([IntakePrefsPlainText(hint) isEqualToString:hint], "plain text unchanged");
    CHECK([IntakePrefsUnbrokenPaths(@"no paths here") isEqualToString:@"no paths here"], "no / no change");

    // The reported wrap: "...bin and /" then "usr/local/bin." at the hint's
    // 274 pt.
    CHECK(breaksInsidePaths(hint, paths, kInnerWidth) > 0, "the plain text breaks inside a path at 274");
    int bad = 0, swept = 0;
    std::string first;
    for (CGFloat width = 160; width <= 330; width += 1, swept++) {
        const int n = breaksInsidePaths(shown, shownPaths, width);
        if (n > 0 && bad == 0) first = " (first at " + std::to_string((int)width) + " pt)";
        bad += n;
    }
    CHECK(swept > 150, "swept");
    CHECK_EQ(bad, 0, ("with the joiners, no break inside a path" + first).c_str());

    // The label at its real wrap width: two lines, drawn whole.
    IntakePrefsCard *card = [[IntakePrefsCard alloc] initWithWidth:kColumnWidth];
    IntakePrefsCardLabel *label = [card addHint:shown];
    measureAndLayOut(card);
    CHECK(NSHeight(label.frame) > 20 && NSHeight(label.frame) < 40, "two lines at 274");
    CHECK_EQ(clippedLabels(card), 0, "drawn whole");
}

void testColumnsAtCoordinatorPanes() {
    g_context = "coordinator panes";
    const CGFloat scroller = IntakePrefsLegacyScrollerWidth();
    CHECK(scroller > 0 && scroller < 30, "a legacy scroller's width");
    for (int current = 1; current <= 3; current++) {
        CHECK_EQ(columnsForWidth(622.5 - scroller, current), 1, "pane 622.5: one column");
        CHECK_EQ(columnsForWidth(983.5 - scroller, current), 2, "pane 983.5: two");
        CHECK_EQ(columnsForWidth(1524.5 - scroller, current), 3, "pane 1524.5: three");
    }
}

}  // namespace

int main() {
    @autoreleasepool {
        [NSApplication sharedApplication];
        testBoxStyle();
        testHeightIsContentPlusPadding();
        testSevenLineHint();
        testWidthLimits();
        testShareLinksHint();
        testWrapWidthSweep();
        testCardLabel();
        testReflow();
        testHelperStyles();
        testValueRow();
        testColumnsAtCoordinatorPanes();
        testHidesWhenEmpty();
        testDisclosure();
        testUnbrokenPaths();
    }
    TEST_MAIN_END();
}
