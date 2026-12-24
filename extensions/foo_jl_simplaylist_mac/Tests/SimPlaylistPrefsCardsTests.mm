//
//  SimPlaylistPrefsCardsTests.mm
//  foo_simplaylist_mac
//
//  The Preferences page's layout helpers (UI/SimPlaylistPrefsCards.h, p9-design P9-3), laid out on a flipped page with
//  no window. The constants are Waveform's (two columns: 660, three 978, four 1296). The column rule (P10-2, P10-D1): a
//  column more 16 pt past where it fits, one fewer once the page doesn't fit, at each threshold from each count, clamped,
//  NaN to two, and stable: the count it gives, given back, stays. A card's box goes in behind the controls laid out before
//  it and holds them. Each helper puts its control where the header says and advances as it says: heading 21, pop-up
//  30 (at x - 2, width + 4), checkbox 21 then its hint and the row gap, or 8 with no hint, subsection 26, text field 26;
//  the value label and the right button end at the row's right edge; the warning box holds its symbol and its text.
//  Controls take the target given at init and their actions. A help button sits 6 pt right of its anchor, narrowed to
//  its words first, centred on it and on nothing; its action makes one popover holding the given text, and the same
//  object comes back on a second click (isShown isn't checked: with no window the popover can't show). The popover
//  (P11-1): a selectable, non-editable TextKit 1 text view with no delegate (links open in the browser) and its own
//  layout manager (code as rounded chips), 340 wide at 14 pt insets, as tall as its text, the popover 368 wide;
//  VoiceOver reads its text. +attributedHelpText: formats core/simplaylist/HelpMarkup.h's markup: 12 pt labelColor text, 11 pt
//  monospaced code on quaternaryLabelColor, a bolder heading with a gap before it, items with a tab and wrapped lines at
//  18 pt (measured in the popover), a link's NSURL, a gap for an empty line, its string plainText's, an escaped text as
//  it is. Only NSApplication is started, as ViewFixtures.h's startAppKitWithNoWindow does. Run by Scripts/build.sh.
//
// TEST_DEPS: src/UI/SimPlaylistPrefsCards.mm
// TEST_FRAMEWORKS: AppKit

#import <AppKit/AppKit.h>
#import "../src/UI/SimPlaylistPrefsCards.h"
#include "simplaylist/HelpMarkup.h"
#include "../src/Core/CoreNames.h"
#import "TestHarness.h"

#include <cmath>

using namespace simplaylist::prefs_cards;

@interface PrefsCardsTestPage : NSView
@end

@implementation PrefsCardsTestPage
- (BOOL)isFlipped {
    return YES;
}
@end

// The page controller's stand-in: counts its actions.
@interface PrefsCardsTestTarget : NSObject <NSTextFieldDelegate>
@property (nonatomic) int checkboxCalls;
@property (nonatomic) int popupCalls;
@property (nonatomic) int buttonCalls;
@end

@implementation PrefsCardsTestTarget
- (void)checkboxChanged:(id)sender {
    _checkboxCalls++;
}
- (void)popupChanged:(id)sender {
    _popupCalls++;
}
- (void)buttonClicked:(id)sender {
    _buttonCalls++;
}
@end

namespace {

bool rectContains(NSRect outer, NSRect inner) {
    return NSMinX(inner) >= NSMinX(outer) - 0.001 && NSMinY(inner) >= NSMinY(outer) - 0.001 &&
           NSMaxX(inner) <= NSMaxX(outer) + 0.001 && NSMaxY(inner) <= NSMaxY(outer) + 0.001;
}

NSTextField *findLabel(NSView *view, NSString *text) {
    for (NSView *sub in view.subviews) {
        if ([sub isKindOfClass:[NSTextField class]] && [((NSTextField *)sub).stringValue isEqualToString:text]) {
            return (NSTextField *)sub;
        }
        if (NSTextField *found = findLabel(sub, text)) return found;
    }
    return nil;
}

// A (?) popover's text view holding that text (P11-1: the text as shown, its markup's markers gone).
NSTextView *findTextView(NSView *view, NSString *text) {
    for (NSView *sub in view.subviews) {
        if ([sub isKindOfClass:[NSTextView class]] && [((NSTextView *)sub).string isEqualToString:text]) {
            return (NSTextView *)sub;
        }
        if (NSTextView *found = findTextView(sub, text)) return found;
    }
    return nil;
}

// The height of a text laid out afresh at width, TextKit 1 with no padding.
CGFloat laidOutHeight(NSAttributedString *text, CGFloat width) {
    NSTextStorage *storage = [[NSTextStorage alloc] initWithAttributedString:text];
    NSLayoutManager *layout = [[NSLayoutManager alloc] init];
    NSTextContainer *container = [[NSTextContainer alloc] initWithSize:NSMakeSize(width, 100000)];
    container.lineFragmentPadding = 0;
    [layout addTextContainer:container];
    [storage addLayoutManager:layout];
    [layout ensureLayoutForTextContainer:container];
    return NSHeight([layout usedRectForTextContainer:container]);
}

NSString *ns(const std::string &text) {
    return [NSString stringWithUTF8String:text.c_str()];
}

// The attributes at the first character of part in text.
NSDictionary<NSAttributedStringKey, id> *attributesOf(NSAttributedString *text, NSString *part) {
    const NSRange range = [text.string rangeOfString:part];
    if (range.location == NSNotFound) return @{};
    return [text attributesAtIndex:range.location effectiveRange:nil];
}

// Whether part has the same attributes all along.
bool uniform(NSAttributedString *text, NSString *part) {
    const NSRange range = [text.string rangeOfString:part];
    if (range.location == NSNotFound) return false;
    NSRange effective = {};
    [text attributesAtIndex:range.location longestEffectiveRange:&effective inRange:range];
    return NSEqualRanges(effective, range);
}

bool isMonospaced(NSFont *font) {
    return font != nil && (font.fontDescriptor.symbolicTraits & NSFontDescriptorTraitMonoSpace) != 0;
}

PrefsCardsTestPage *newPage() {
    return [[PrefsCardsTestPage alloc] initWithFrame:NSMakeRect(0, 0, pageWidth(2), 800)];
}

}  // namespace

int main() {
    @autoreleasepool {
        [NSApplication sharedApplication];

        g_context = "constants";
        CHECK_DOUBLE_EQ(pageWidth(2), 660.0, "two columns: 660");
        CHECK_DOUBLE_EQ(pageWidth(3), 978.0, "three: 978");
        CHECK_DOUBLE_EQ(pageWidth(4), 1296.0, "four: 1296");
        CHECK_DOUBLE_EQ(kMargin + kColumnWidth + kColumnGap + kColumnWidth + kMargin, pageWidth(2), "the sum");
        CHECK_DOUBLE_EQ(kCardGap, 16.0, "card gap");
        CHECK_DOUBLE_EQ(kCardPad, 14.0, "card padding");
        CHECK_DOUBLE_EQ(kRowGap, 12.0, "row gap");
        CHECK_DOUBLE_EQ(kHintIndent, 20.0, "hint indent");

        // P10-2, P10-D1: a column more 16 pt past where it fits, one fewer as soon as the page doesn't fit.
        g_context = "the column rule";
        CHECK(kMinColumns == 2 && kMaxColumns == 4 && kColumnHysteresis == 16.0, "two to four, 16 pt");
        CHECK_EQ(columnsForWidth(993.99, 2), 2, "from 2: 993.99 stays 2");
        CHECK_EQ(columnsForWidth(994, 2), 3, "994 gives 3");
        CHECK_EQ(columnsForWidth(1311.99, 2), 3, "1311.99 gives 3");
        CHECK_EQ(columnsForWidth(1312, 2), 4, "1312 gives 4");
        CHECK_EQ(columnsForWidth(1296, 4), 4, "from 4: 1296 stays 4");
        CHECK_EQ(columnsForWidth(1295.99, 4), 3, "1295.99 gives 3");
        CHECK_EQ(columnsForWidth(978, 4), 3, "978 gives 3");
        CHECK_EQ(columnsForWidth(977.99, 4), 2, "977.99 gives 2");
        CHECK_EQ(columnsForWidth(1311, 3), 3, "from 3: 1311 stays 3");
        CHECK_EQ(columnsForWidth(978, 3), 3, "978 stays 3");
        CHECK_EQ(columnsForWidth(977.99, 3), 2, "977.99 gives 2");
        CHECK_EQ(columnsForWidth(1312, 3), 4, "1312 gives 4");
        CHECK_EQ(columnsForWidth(0, 3), 2, "0 gives 2");
        CHECK_EQ(columnsForWidth(5000, 2), 4, "5000 gives 4");
        CHECK_EQ(columnsForWidth(NAN, 4), 2, "NaN gives 2");
        CHECK_EQ(columnsForWidth(1000, 0), 3, "a current of 0 is taken as 2");
        CHECK_EQ(columnsForWidth(1000, 9), 3, "a current of 9 is taken as 4");
        CHECK_EQ(columnsForWidth(500, 9), 2, "and narrow, 2");
        static_assert(columnsForWidth(1100, 2) == 3, "constexpr");
        {
            bool idempotent = true, inRange = true, fits = true;
            for (int w = 600; w <= 1400; w++) {
                for (int current = 2; current <= 4; current++) {
                    const int n = columnsForWidth(w, current);
                    idempotent = idempotent && columnsForWidth(w, n) == n;
                    inRange = inRange && n >= 2 && n <= 4;
                    fits = fits && (n == 2 || pageWidth(n) <= w);
                }
            }
            CHECK(idempotent, "the count it gives, given back, stays: no flapping");
            CHECK(inRange, "always 2 to 4");
            CHECK(fits, "past two, the page always fits");
        }

        PrefsCardsTestTarget *target = [[PrefsCardsTestTarget alloc] init];
        const CGFloat cardX = kMargin;
        const CGFloat x = cardX + kCardPad;
        const CGFloat w = kColumnWidth - 2 * kCardPad;

        g_context = "a card";
        {
            PrefsCardsTestPage *page = newPage();
            SimPlaylistPrefsCards *cards = [[SimPlaylistPrefsCards alloc] initWithPage:page target:target];
            CHECK(cards.page == page, "the page");
            CHECK(cards.target == target, "the target");

            const CGFloat top = 42;
            CGFloat y = [cards addCardTitle:@"Grouping" x:x y:top + kCardPad];
            NSTextField *title = findLabel(page, @"GROUPING");
            CHECK(title != nil, "the title in capitals");
            CHECK_DOUBLE_EQ(y, top + kCardPad + title.frame.size.height + 10, "the title advances its height + 10");
            CHECK(std::fabs([[title.attributedStringValue attribute:NSKernAttributeName atIndex:0
                                                     effectiveRange:nullptr] doubleValue] - 0.6) < 0.001,
                  "kern 0.6");

            const CGFloat headingY = y;
            y = [cards addHeading:@"Preset" x:x y:y width:w];
            CHECK_DOUBLE_EQ(y, headingY + 21, "a heading advances 21");
            NSTextField *heading = findLabel(page, @"Preset");
            CHECK(heading != nil && NSEqualRects(heading.frame, NSMakeRect(x, headingY, w, 17)), "13 pt, 17 high");
            CHECK(heading.font.pointSize == 13, "13 pt");

            const CGFloat popupY = y;
            NSPopUpButton *popup = [cards addPopup:@[@"One", @"Two"] action:@selector(popupChanged:) x:x y:&y width:w];
            CHECK_DOUBLE_EQ(y, popupY + 30, "a pop-up advances 30");
            CHECK(NSEqualRects(popup.frame, NSMakeRect(x - 2, popupY, w + 4, 26)), "at x - 2, width + 4, 26 high");
            CHECK_EQ(popup.numberOfItems, 2, "its items");
            CHECK(popup.target == target && popup.action == @selector(popupChanged:), "the target's action");

            const CGFloat checkboxY = y;
            NSButton *checkbox = [cards addCheckbox:@"Glass background"
                                               hint:@"A translucent panel background."
                                                  x:x
                                                  y:&y
                                              width:w
                                             action:@selector(checkboxChanged:)];
            NSTextField *hint = findLabel(page, @"A translucent panel background.");
            CHECK(hint != nil, "its hint");
            CHECK(NSEqualRects(checkbox.frame, NSMakeRect(x, checkboxY, w, 18)), "18 high");
            CHECK(NSMinX(hint.frame) == x + kHintIndent && NSMinY(hint.frame) == checkboxY + 21, "the hint indented, under it");
            CHECK(NSHeight(hint.frame) >= 14, "a hint line is 14 or more");
            CHECK_DOUBLE_EQ(y, checkboxY + 21 + NSHeight(hint.frame) + kRowGap, "then the row gap");
            CHECK(checkbox.target == target && checkbox.action == @selector(checkboxChanged:), "the action given");
            [checkbox performClick:nil];
            CHECK_EQ(target.checkboxCalls, 1, "a click reaches the target");

            const CGFloat bottom = y - kRowGap;
            const NSUInteger before = page.subviews.count;
            const CGFloat end = [cards closeCardAtX:cardX top:top bottom:bottom width:kColumnWidth];
            CHECK_EQ(page.subviews.count, before + 1, "one box");
            NSBox *box = (NSBox *)page.subviews.firstObject;
            CHECK([box isKindOfClass:[NSBox class]], "the box goes in behind everything laid out before it");
            CHECK(NSEqualRects(box.frame, NSMakeRect(cardX, top, kColumnWidth, bottom + kCardPad - top)), "its frame");
            CHECK_DOUBLE_EQ(end, NSMaxY(box.frame), "returns its bottom");
            CHECK(box.boxType == NSBoxCustom && box.titlePosition == NSNoTitle, "custom, no title");
            CHECK(box.cornerRadius == 8 && box.borderWidth == 1, "radius 8, border 1");
            for (NSView *sub in page.subviews) {
                if (sub == box) continue;
                CHECK(rectContains(box.frame, sub.frame), "the card holds each control laid out before it");
            }
        }

        g_context = "a checkbox with no hint";
        {
            PrefsCardsTestPage *page = newPage();
            SimPlaylistPrefsCards *cards = [[SimPlaylistPrefsCards alloc] initWithPage:page target:target];
            CGFloat y = 100;
            [cards addCheckbox:@"Highlight now playing row" hint:nil x:x y:&y width:w action:@selector(checkboxChanged:)];
            CHECK_DOUBLE_EQ(y, 129.0, "21, then 8 instead of a hint row");
            CHECK_EQ(page.subviews.count, 1, "no hint label");
        }

        g_context = "SimPlaylist's own helpers";
        {
            PrefsCardsTestPage *page = newPage();
            SimPlaylistPrefsCards *cards = [[SimPlaylistPrefsCards alloc] initWithPage:page target:target];

            CGFloat y = 50;
            y = [cards addSubsection:@"Group headers" x:x y:y width:w];
            CHECK_DOUBLE_EQ(y, 76.0, "a subsection advances 4 + 22");
            NSTextField *subsection = findLabel(page, @"Group headers");
            CHECK(subsection != nil && NSMinY(subsection.frame) == 54, "4 pt below y");
            CHECK(subsection.font.pointSize == 12, "12 pt");

            const CGFloat fieldY = y;
            NSTextField *field = [cards addTextField:@"" placeholder:@"[Disc %discnumber%]" x:x y:&y width:w];
            CHECK_DOUBLE_EQ(y, fieldY + 26, "a text field advances 26");
            CHECK(NSEqualRects(field.frame, NSMakeRect(x, fieldY, w, 22)), "22 high");
            CHECK([field.placeholderString isEqualToString:@"[Disc %discnumber%]"], "its placeholder");
            CHECK(field.editable, "editable");
            CHECK(field.delegate == target, "its delegate the target");

            NSTextField *value = [cards addValueLabel:@"64 px" x:x y:y width:w];
            CHECK(NSEqualRects(value.frame, NSMakeRect(x + w - 60, y, 60, 17)), "60 wide at the row's right end");
            CHECK(value.alignment == NSTextAlignmentRight, "right-aligned");

            NSButton *button = [cards addRightButton:@"Copy Line" action:@selector(buttonClicked:) x:x y:y width:w];
            CHECK(std::fabs(NSMaxX(button.frame) - (x + w)) < 0.001, "the button's right edge at the row's");
            CHECK(NSMinY(button.frame) == y, "its top at y");
            CHECK(button.frame.size.width >= [button.cell cellSize].width - 0.001, "wide enough for its title");
            CHECK(button.frame.size.width < w, "sized to fit, not the row");
            CHECK(button.target == target && button.action == @selector(buttonClicked:), "the target's action");
        }

        g_context = "a help button";
        {
            PrefsCardsTestPage *page = newPage();
            SimPlaylistPrefsCards *cards = [[SimPlaylistPrefsCards alloc] initWithPage:page target:target];
            const CGFloat headingY = 60;
            [cards addHeading:@"Group header pattern" x:x y:headingY width:w];
            NSTextField *heading = findLabel(page, @"Group header pattern");
            NSString *helpText = @"Patterns use foobar2000's title formatting.";
            NSButton *help = [cards addHelpButtonAfter:heading text:helpText topic:@"Pattern syntax"];

            CHECK(help.superview == page, "beside its anchor");
            CHECK(NSWidth(heading.frame) < w, "the full-width heading narrowed to its words");
            CHECK(NSWidth(heading.frame) >= [heading.cell cellSize].width - 1, "but not cut");
            CHECK(std::fabs(NSMinX(help.frame) - (NSMaxX(heading.frame) + 6)) < 0.001, "6 pt right of its anchor");
            CHECK(!NSIntersectsRect(help.frame, heading.frame), "on nothing");
            CHECK(std::fabs(NSMidY(help.frame) - NSMidY(heading.frame)) < 0.001, "centred on it");
            CHECK(NSWidth(help.frame) == 21 && NSHeight(help.frame) == 21, "21 x 21");
            CHECK(help.bezelStyle == NSBezelStyleHelpButton, "the help bezel");
            CHECK([help.accessibilityLabel isEqualToString:@"Help: Pattern syntax"], "its accessibility label");
            CHECK(help.target == (id)[SimPlaylistPrefsCards class], "its target outlives the helper");

            CHECK([NSApp sendAction:help.action to:help.target from:help], "its action runs");
            NSPopover *popover = [SimPlaylistPrefsCards helpPopoverForButton:help];
            CHECK(popover != nil, "and makes its popover");
            CHECK(popover.behavior == NSPopoverBehaviorTransient, "transient");
            NSTextView *shown = findTextView(popover.contentViewController.view, helpText);
            CHECK(shown != nil, "holding the text given, in a text view");
            NSFont *shownFont = shown.textStorage.length ? [shown.textStorage attribute:NSFontAttributeName
                                                                                atIndex:0
                                                                         effectiveRange:nil]
                                                         : nil;
            CHECK(shown != nil && shownFont.pointSize == 12 && NSWidth(shown.frame) == 340, "12 pt, 340 wide");
            CHECK(shown != nil && NSMinX(shown.frame) == 14 && NSMinY(shown.frame) == 14, "14 pt insets");
            CHECK(NSWidth(popover.contentViewController.view.frame) == 368, "the popover keeps its width, 340 and the insets");
            CHECK(shown != nil && NSHeight(shown.frame) >= laidOutHeight(shown.textStorage, 340) &&
                      NSHeight(shown.frame) < laidOutHeight(shown.textStorage, 340) + 1,
                  "as tall as its text, laid out at its width");
            CHECK(shown != nil && NSHeight(popover.contentViewController.view.frame) == NSHeight(shown.frame) + 28,
                  "the popover fits its text and the insets");
            CHECK(shown != nil && shown.selectable && !shown.editable && !shown.drawsBackground,
                  "selectable, not editable, no background of its own");
            CHECK(shown != nil && shown.delegate == nil && shown.textLayoutManager == nil,
                  "no delegate, TextKit 1: a click on a link opens it in the default browser");
            CHECK(shown != nil && shown.textContainer.lineFragmentPadding == 0 && NSEqualSizes(shown.textContainerInset, NSZeroSize),
                  "no padding: the text starts at the inset");
            CHECK(shown != nil && [shown.accessibilityRole isEqualToString:NSAccessibilityTextAreaRole] &&
                      [shown.accessibilityValue isEqual:helpText],
                  "VoiceOver reads the text");
            // A long text of several paragraphs, as the group pattern's (?) has: its last line still fits.
            NSMutableString *longText = [NSMutableString string];
            NSMutableString *longShownText = [NSMutableString string];
            for (int i = 0; i < 6; i++) {
                if (i) [longText appendString:@"\n\n"];
                if (i) [longShownText appendString:@"\n"];
                NSString *paragraph = @"Neighbouring tracks that give the same text here stay in one group, even when "
                                      @"their header text differs; the playlist's order still matters.";
                [longText appendString:paragraph];
                [longShownText appendString:paragraph];
            }
            NSButton *longHelp = [cards addHelpButtonAfter:heading text:longText topic:@"Long"];
            NSTextView *longShown =
                findTextView([SimPlaylistPrefsCards helpPopoverForButton:longHelp].contentViewController.view, longShownText);
            CHECK(longShown != nil && NSHeight(longShown.frame) >= laidOutHeight(longShown.textStorage, 340),
                  "a long text's last line fits too, its empty lines shown as gaps");
            CHECK(longShown != nil && NSMaxY(longShown.frame) + 14 <= NSHeight(longShown.superview.frame) + 0.001,
                  "inside the popover with its inset");
            CHECK([NSApp sendAction:help.action to:help.target from:help], "a second click");
            CHECK([SimPlaylistPrefsCards helpPopoverForButton:help] == popover, "the same popover comes back");

            CGFloat checkboxY = 120;
            NSButton *checkbox = [cards addCheckbox:@"Keep playback in its playlist"
                                               hint:nil
                                                  x:x
                                                  y:&checkboxY
                                              width:w
                                             action:@selector(checkboxChanged:)];
            NSButton *other = [cards addHelpButtonAfter:checkbox
                                                   text:@"Another text"
                                                  topic:@"Keep playback in its playlist"];
            CHECK([SimPlaylistPrefsCards helpPopoverForButton:other] != popover, "each button its own popover");
            CHECK(findTextView([SimPlaylistPrefsCards helpPopoverForButton:other].contentViewController.view,
                               @"Another text") != nil,
                  "with its own text");
        }

        g_context = "a (?) text formatted (P11-1)";
        {
            namespace help_markup = simplaylist::help_markup;
            NSString *wiki = @"https://wiki.hydrogenaudio.org/index.php?title=Foobar2000:Title_Formatting_Reference";
            NSString *markup = [NSString
                stringWithFormat:@"Patterns use `%%artist%%` and more.\n\n# Optional parts\nA paragraph.\n- an item long enough to "
                                 @"wrap onto a second line in a popover 340 points wide, so its hanging indent shows\n"
                                 @"- a second item\n1. a step\n\n[Title Formatting Reference (foobar2000 wiki)](%@)",
                                 wiki];
            NSAttributedString *text = [SimPlaylistPrefsCards attributedHelpText:markup];
            CHECK([text.string isEqualToString:ns(help_markup::plainText(markup.UTF8String))], "its string is plainText's");
            CHECK([text isEqualToAttributedString:[SimPlaylistPrefsCards attributedHelpText:markup]],
                  "the same text gives the same result");

            NSDictionary *plain = attributesOf(text, @"Patterns use ");
            NSFont *body = plain[NSFontAttributeName];
            CHECK(body.pointSize == 12 && !isMonospaced(body), "text: 12 pt, proportional");
            CHECK([plain[NSForegroundColorAttributeName] isEqual:NSColor.labelColor], "in labelColor");
            CHECK(plain[NSBackgroundColorAttributeName] == nil && plain[NSLinkAttributeName] == nil, "no tint, no link");
            CHECK(((NSParagraphStyle *)plain[NSParagraphStyleAttributeName]).paragraphSpacingBefore == 0,
                  "no gap before the first line");

            NSDictionary *code = attributesOf(text, @"%artist%");
            CHECK(uniform(text, @"%artist%"), "code: one run");
            CHECK(isMonospaced(code[NSFontAttributeName]) && ((NSFont *)code[NSFontAttributeName]).pointSize == 11,
                  "11 pt monospaced");
            CHECK([code[NSBackgroundColorAttributeName] isEqual:NSColor.quaternaryLabelColor], "on a subtle tint");
            CHECK([code[NSForegroundColorAttributeName] isEqual:NSColor.labelColor], "in labelColor");
            CHECK(attributesOf(text, @" and more.")[NSBackgroundColorAttributeName] == nil, "the tint ends with the code");

            NSDictionary *heading = attributesOf(text, @"Optional parts");
            NSFont *headingFont = heading[NSFontAttributeName];
            NSFontManager *fonts = [NSFontManager sharedFontManager];
            CHECK(headingFont.pointSize == 12 && [fonts weightOfFont:headingFont] > [fonts weightOfFont:body],
                  "a heading: 12 pt, bolder than the text");
            NSParagraphStyle *headingStyle = heading[NSParagraphStyleAttributeName];
            CHECK(headingStyle.paragraphSpacingBefore > ((NSParagraphStyle *)attributesOf(
                                                             text, @"A paragraph.")[NSParagraphStyleAttributeName])
                                                            .paragraphSpacingBefore,
                  "a gap before the heading, none between it and its text");
            CHECK(((NSParagraphStyle *)attributesOf(text, @"Title Formatting")[NSParagraphStyleAttributeName])
                          .paragraphSpacingBefore > 0,
                  "a gap where the source has an empty line");

            NSString *bullet = ns(help_markup::kBullet);
            NSRange first = [text.string rangeOfString:[bullet stringByAppendingString:@"\tan item"]];
            NSRange step = [text.string rangeOfString:@"1.\ta step"];
            CHECK(first.location != NSNotFound && step.location != NSNotFound,
                  "a bullet and a step: the marker, a tab, the text");
            for (NSString *item : @[ [bullet stringByAppendingString:@"\tan item"],
                                     [bullet stringByAppendingString:@"\ta second"], @"1.\ta step" ]) {
                NSParagraphStyle *style = attributesOf(text, item)[NSParagraphStyleAttributeName];
                CHECK(style.headIndent == 18 && style.firstLineHeadIndent == 0 && style.tabStops.count == 1 &&
                          style.tabStops.firstObject.location == 18,
                      "an item's tab and its wrapped lines at 18 pt");
            }
            NSRange newline = [text.string rangeOfString:@"\n" options:0 range:NSMakeRange(0, text.length)];
            CHECK(newline.location != NSNotFound &&
                      [[text attribute:NSParagraphStyleAttributeName atIndex:newline.location effectiveRange:nil]
                          isEqual:plain[NSParagraphStyleAttributeName]],
                  "a line break carries its own line's paragraph style");

            NSDictionary *link = attributesOf(text, @"Title Formatting Reference (foobar2000 wiki)");
            CHECK(uniform(text, @"Title Formatting Reference (foobar2000 wiki)"), "a link: one run, its label");
            CHECK([link[NSLinkAttributeName] isEqual:[NSURL URLWithString:wiki]], "its address, an NSURL");
            CHECK([text.string hasSuffix:@"Title Formatting Reference (foobar2000 wiki)"], "no markup left");

            // In the popover: the item's text and its wrapped line both start at the indent.
            PrefsCardsTestPage *page = newPage();
            SimPlaylistPrefsCards *cards = [[SimPlaylistPrefsCards alloc] initWithPage:page target:target];
            [cards addHeading:@"Group header pattern" x:x y:60 width:w];
            NSButton *help = [cards addHelpButtonAfter:findLabel(page, @"Group header pattern") text:markup topic:@"Pattern syntax"];
            NSTextView *view = findTextView([SimPlaylistPrefsCards helpPopoverForButton:help].contentViewController.view,
                                            text.string);
            CHECK(view != nil && [view.textStorage isEqualToAttributedString:text], "the popover shows the formatted text");
            CHECK(view != nil && [view.layoutManager isKindOfClass:NSClassFromString(@"SimPlaylistHelpLayoutManager")],
                  "its own layout manager, which draws code as rounded chips");
            if (view != nil && first.location != NSNotFound) {
                NSLayoutManager *layout = view.layoutManager;
                const NSUInteger textStart = [layout glyphIndexForCharacterAtIndex:first.location + 2];
                const NSUInteger markerGlyph = [layout glyphIndexForCharacterAtIndex:first.location];
                const NSRange paragraph = [text.string paragraphRangeForRange:first];
                const NSUInteger lastGlyph = [layout glyphIndexForCharacterAtIndex:NSMaxRange(paragraph) - 2];
                NSRange lastLine = {};
                [layout lineFragmentRectForGlyphAtIndex:lastGlyph effectiveRange:&lastLine];
                CHECK([layout locationForGlyphAtIndex:markerGlyph].x < 1, "the bullet at the left edge");
                CHECK(std::fabs([layout locationForGlyphAtIndex:textStart].x - 18) < 0.5, "the item's text at 18 pt");
                CHECK(lastLine.location > textStart && std::fabs([layout locationForGlyphAtIndex:lastLine.location].x - 18) < 0.5,
                      "its wrapped line at 18 pt too, under the text");
            }

            // A text escaped for the markup (help_markup::escape) shows as it is: no code, no link.
            const std::string odd = "/Users/a`b`/[x](https://e.org)/c\\d";
            NSAttributedString *escaped = [SimPlaylistPrefsCards attributedHelpText:ns(help_markup::escape(odd))];
            __block bool marked = false;
            [escaped enumerateAttributesInRange:NSMakeRange(0, escaped.length)
                                        options:0
                                     usingBlock:^(NSDictionary *attributes, NSRange range, BOOL *stop) {
                                         marked = marked || attributes[NSLinkAttributeName] != nil ||
                                                  attributes[NSBackgroundColorAttributeName] != nil;
                                     }];
            CHECK([escaped.string isEqualToString:ns(odd)] && !marked, "an escaped text shows as it is");
            CHECK([SimPlaylistPrefsCards attributedHelpText:@""].length == 0, "no text, nothing");
        }

        g_context = "a help button after a checkbox";
        {
            PrefsCardsTestPage *page = newPage();
            SimPlaylistPrefsCards *cards = [[SimPlaylistPrefsCards alloc] initWithPage:page target:target];
            CGFloat y = 200;
            NSButton *checkbox = [cards addCheckbox:@"Keep playback in its playlist"
                                               hint:@"Prevents library browsing from changing what plays next"
                                                  x:x
                                                  y:&y
                                              width:w
                                             action:@selector(checkboxChanged:)];
            NSButton *help = [cards addHelpButtonAfter:checkbox text:@"Text" topic:@"Keep playback in its playlist"];
            CHECK(NSWidth(checkbox.frame) < w, "narrowed to its title");
            CHECK(NSWidth(checkbox.frame) >= [checkbox.cell cellSize].width - 1, "but not cut");
            CHECK(!NSIntersectsRect(help.frame, checkbox.frame), "the button on nothing");
            CHECK(NSMaxX(help.frame) <= x + w, "inside the card's width");
        }
    }

    TEST_MAIN_END();
}
