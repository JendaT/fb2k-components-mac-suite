//
//  SimPlaylistPrefsCardsTests.mm
//  foo_simplaylist_mac
//
//  The Preferences page's layout helpers (UI/SimPlaylistPrefsCards.h, p9-design P9-3), laid out on a flipped page with
//  no window. The constants are Waveform's (two columns: 660). A card's box goes in behind the controls laid out before
//  it and holds them. Each helper puts its control where the header says and advances as it says: heading 21, pop-up
//  30 (at x - 2, width + 4), checkbox 21 then its hint and the row gap, or 8 with no hint, subsection 26, text field 26;
//  the value label and the right button end at the row's right edge; the warning box holds its symbol and its text.
//  Controls take the target given at init and their actions. A help button sits 6 pt right of its anchor, narrowed to
//  its words first, centred on it and on nothing; its action makes one popover holding the given text, and the same
//  object comes back on a second click (isShown isn't checked: with no window the popover can't show). Only
//  NSApplication is started, as ViewFixtures.h's startAppKitWithNoWindow does. Run by Scripts/build.sh.
//
// TEST_DEPS: src/UI/SimPlaylistPrefsCards.mm
// TEST_FRAMEWORKS: AppKit

#import <AppKit/AppKit.h>
#import "../src/UI/SimPlaylistPrefsCards.h"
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

NSImageView *findImageView(NSView *view) {
    for (NSView *sub in view.subviews) {
        if ([sub isKindOfClass:[NSImageView class]]) return (NSImageView *)sub;
        if (NSImageView *found = findImageView(sub)) return found;
    }
    return nil;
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
        CHECK_DOUBLE_EQ(kMargin + kColumnWidth + kColumnGap + kColumnWidth + kMargin, pageWidth(2), "the sum");
        CHECK_DOUBLE_EQ(kCardGap, 16.0, "card gap");
        CHECK_DOUBLE_EQ(kCardPad, 14.0, "card padding");
        CHECK_DOUBLE_EQ(kRowGap, 12.0, "row gap");
        CHECK_DOUBLE_EQ(kHintIndent, 20.0, "hint indent");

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

            const CGFloat warnY = 300;
            y = warnY;
            NSBox *warning = [cards addWarningBox:@"Give every track the same Album Artist."
                                             lead:@"The right fix is correct tags."
                                                x:x
                                                y:&y
                                            width:w];
            CHECK(warning.superview == page, "on the page");
            CHECK_DOUBLE_EQ(y, warnY + NSHeight(warning.frame), "advances its height");
            CHECK(NSMinX(warning.frame) == x && NSWidth(warning.frame) == w, "at x, the width given");
            CHECK(warning.boxType == NSBoxCustom && warning.cornerRadius == 6, "custom, radius 6");
            CHECK(std::fabs(warning.fillColor.alphaComponent - 0.10) < 0.001, "orange at 0.10 inside");
            CHECK(std::fabs(warning.borderColor.alphaComponent - 0.35) < 0.001, "and 0.35 for the border");
            NSTextField *text = findLabel(warning,
                                          @"The right fix is correct tags. Give every track the same Album Artist.");
            CHECK(text != nil, "the lead, then the text");
            NSImageView *icon = findImageView(warning);
            CHECK(icon != nil && icon.image != nil, "the warning symbol");
            CHECK(text != nil && icon != nil && NSMinX(text.frame) >= NSMaxX(icon.frame), "the text right of the symbol");
            CHECK(text != nil && rectContains(warning.contentView.bounds, text.frame), "the text inside the box");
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
            NSTextField *shown = findLabel(popover.contentViewController.view, helpText);
            CHECK(shown != nil, "holding the text given");
            CHECK(shown != nil && shown.font.pointSize == 12 && NSWidth(shown.frame) == 340, "12 pt, 340 wide");
            CHECK(shown != nil && NSMinX(shown.frame) == 14 && NSMinY(shown.frame) == 14, "14 pt insets");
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
            CHECK(findLabel([SimPlaylistPrefsCards helpPopoverForButton:other].contentViewController.view,
                            @"Another text") != nil,
                  "with its own text");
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
