//
//  IntakeSetupSheetTests.mm
//  foo_jl_intake_mac
//
//  The setup sheet's window (UI/IntakeSetupSheet.h), rendered offscreen
//  from models: every page at 560 x 440 with no label cut off, no two views
//  of a page overlapping and nothing outside the window; the header (title,
//  "Step n of m"); the footer per doc 04's footer table, the default button
//  (Return) and the Escape button; Escape on pages without a left button;
//  long paths truncating in their fields; the income table with 1 and 8
//  rows; the Rules page with 8 income rows and three E_EXISTS lines
//  scrolling inside its box; long error texts wrapping; the Tab order and
//  the accessibility labels; edits reported to the events (fields, the
//  table, + and −, Same as library) and left alone by later renders; and
//  every page of SetupSheetCases.h against the recorded one, which core's
//  IntakeSetupPagesTests compares its page plan with.
//
//  Compiled standalone under ASan+UBSan; see Scripts/run_tests.sh.
//
// TEST_DEPS: src/UI/IntakeSetupSheet.mm
// TEST_DEPS: ../../shared/mac/MacBridge.mm
// TEST_FRAMEWORKS: AppKit
//

#import <AppKit/AppKit.h>

#import "../src/UI/IntakeSetupSheet.h"
#include "../src/Core/IntakeNames.h"
#include "../../../core/intake/tests/RecordedCases.h"
#include "../../../core/intake/tests/SetupSheetCases.h"
#include "TestHarness.h"

#include <string>
#include <vector>

using namespace intake;

// What the sheet tells the flow.
@interface SheetTestDelegate : NSObject
@property (nonatomic) int continues;
@property (nonatomic) int backs;
@property (nonatomic) int closes;
@property (nonatomic) int checks;
@property (nonatomic) int creates;
@property (nonatomic) int builds;
@property (nonatomic) int specs;
- (std::shared_ptr<SetupSheetEvents>)events;
- (const SetupSpec &)spec;
- (const std::string &)journal;
- (const std::string &)rulesDir;
@end

@implementation SheetTestDelegate {
@public
    SetupSpec _spec;
    std::string _journal;
    std::string _rulesDir;
}
- (std::shared_ptr<SetupSheetEvents>)events {
    struct Events final : SetupSheetEvents {
        SheetTestDelegate *d;
        explicit Events(SheetTestDelegate *delegate) : d(delegate) {}
        void continuePressed() override { d.continues++; }
        void back() override { d.backs++; }
        void closePressed() override { d.closes++; }
        void checkAgain() override { d.checks++; }
        void createPressed() override { d.creates++; }
        void buildPressed() override { d.builds++; }
        void setSpec(const SetupSpec &spec) override {
            d.specs++;
            d->_spec = spec;
        }
        void setJournalPath(const std::string &path) override { d->_journal = path; }
        void setRulesDir(const std::string &path) override { d->_rulesDir = path; }
    };
    return std::make_shared<Events>(self);
}
- (const SetupSpec &)spec {
    return _spec;
}
- (const std::string &)journal {
    return _journal;
}
- (const std::string &)rulesDir {
    return _rulesDir;
}
@end

namespace {

const CGFloat kTol = 0.5;

NSString *JLIntakeSetupLabel(NSString *name) {
    return [@"Intake setup " stringByAppendingString:name];
}

const std::string kLibrary = "/Volumes/music/fixture-library/music.hq";
const std::string kRules = "/Volumes/music/fixture-library/music.meta/rules";
const std::string kLongPath =
    "/Volumes/music/fixture-library/a-share-with-a-rather-long-name/and-a-deeply-nested-folder/that-goes-on/"
    "and-on-for-a-while/music.hq";

CliVersionInfo setupCli() {
    CliVersionInfo info;
    info.cli = "0.6.0";
    info.hasCommands = true;
    info.commands = {"scan", "status", "income", "version", "init", "bootstrap", "doctor"};
    info.hasFeatures = true;
    info.features = {"bootstrap-safe"};
    return info;
}

SetupIncome income(int i) {
    SetupIncome in;
    in.name = "income-" + std::to_string(i);
    in.path = "/Users/x/Music/fixture-income/source-" + std::to_string(i);
    in.sourceType = i % 3 == 0 ? "soulseek" : "web";
    return in;
}

SetupModel model(SetupPage page, SetupMode mode = SetupMode::Full) {
    SetupModel m;
    m.mode = mode;
    m.page = page;
    m.cliInfo = setupCli();
    m.spec.income = {income(1)};
    m.spec.library = kLibrary;
    m.spec.journalPath = "/Volumes/music/fixture-library/music.meta/intake-journal.ndjson";
    m.rulesDir = kRules;
    m.initFound = {};
    return m;
}

// The dry run finished Ok for the model as it is.
void dryRunOk(SetupModel &m) {
    m.dryRun.resultKey = dryRunKey(m.spec, m.rulesDir);
    m.dryRun.resultOk = true;
    m.dryRun.result.rulesDir = m.rulesDir;
    m.dryRun.result.dryRun = true;
    m.dryRun.result.files = {m.rulesDir + "/income.yaml", m.rulesDir + "/structure.yaml", m.rulesDir + "/styles.yaml"};
}

JLIntakeSetupSheet *newSheet(SheetTestDelegate *delegate) {
    JLIntakeSetupSheet *sheet = [[JLIntakeSetupSheet alloc] initWithEvents:[delegate events]];
    sheet.clock = ^double {
        return 1000.0;
    };
    return sheet;
}

void layOut(JLIntakeSetupSheet *sheet) {
    [sheet.window.contentView layoutSubtreeIfNeeded];
}

void forEachShown(NSView *view, void (^block)(NSView *)) {
    for (NSView *sub in view.subviews) {
        if (sub.hidden) continue;
        block(sub);
        forEachShown(sub, block);
    }
}

bool insideClipView(NSView *view) {
    for (NSView *v = view.superview; v != nil; v = v.superview) {
        if ([v isKindOfClass:[NSClipView class]]) return true;
    }
    return false;
}

// A wrapping label draws all its lines; a one-line label its whole text
// (fields and labels that truncate on purpose aside).
int clippedLabels(NSView *root) {
    __block int bad = 0;
    forEachShown(root, ^(NSView *view) {
        if (![view isKindOfClass:[NSTextField class]]) return;
        NSTextField *label = (NSTextField *)view;
        if (label.editable || label.bezeled) return;
        if (label.lineBreakMode == NSLineBreakByWordWrapping || label.lineBreakMode == NSLineBreakByCharWrapping) {
            const CGFloat need =
                [label.cell cellSizeForBounds:NSMakeRect(0, 0, NSWidth(label.frame), 100000)].height;
            if (NSHeight(label.frame) + kTol < need) bad++;
        } else if (label.stringValue.length > 0) {
            if (NSWidth(label.frame) + kTol < std::ceil(label.intrinsicContentSize.width) - 1) bad++;
        }
    });
    return bad;
}

// Views outside the window's content (what a scroll view scrolls aside).
int viewsOutside(JLIntakeSetupSheet *sheet) {
    NSView *content = sheet.window.contentView;
    __block int bad = 0;
    forEachShown(content, ^(NSView *view) {
        if (insideClipView(view)) return;
        const NSRect r = [content convertRect:view.frame fromView:view.superview];
        if (NSMinX(r) < -kTol || NSMinY(r) < -kTol || NSMaxX(r) > NSWidth(content.bounds) + kTol ||
            NSMaxY(r) > NSHeight(content.bounds) + kTol) {
            bad++;
        }
    });
    return bad;
}

// Two shown views of one stack, or two of the window's frame views
// (header, page, footer), overlapping.
int pairwiseOverlaps(NSArray<NSView *> *views) {
    int bad = 0;
    {
        NSMutableArray<NSView *> *shown = [NSMutableArray array];
        for (NSView *v in views) {
            if (!v.hidden && NSWidth(v.frame) > 0 && NSHeight(v.frame) > 0) [shown addObject:v];
        }
        for (NSUInteger i = 0; i < shown.count; i++) {
            for (NSUInteger j = i + 1; j < shown.count; j++) {
                NSRect a = NSInsetRect(shown[i].frame, kTol, kTol);
                NSRect b = NSInsetRect(shown[j].frame, kTol, kTol);
                if (NSIntersectsRect(a, b)) bad++;
            }
        }
    }
    return bad;
}

int overlaps(JLIntakeSetupSheet *sheet) {
    __block int bad = pairwiseOverlaps(sheet.window.contentView.subviews);
    forEachShown(sheet.window.contentView, ^(NSView *view) {
        if ([view isKindOfClass:[NSStackView class]]) bad += pairwiseOverlaps(((NSStackView *)view).arrangedSubviews);
    });
    return bad;
}

int ambiguous(JLIntakeSetupSheet *sheet) {
    __block int bad = 0;
    forEachShown(sheet.window.contentView, ^(NSView *view) {
        // AppKit's own: the field editor's insides.
        for (NSView *v = view; v != nil; v = v.superview) {
            if ([v isKindOfClass:[NSTextView class]]) return;
        }
        if (!view.translatesAutoresizingMaskIntoConstraints && view.hasAmbiguousLayout) bad++;
    });
    return bad;
}

// Every shown control of the page and the footer carries a label starting
// "Intake setup" (a table's cells included).
int unlabelled(JLIntakeSetupSheet *sheet, std::string *first) {
    __block int bad = 0;
    __block std::string name;
    forEachShown(sheet.window.contentView, ^(NSView *view) {
        if (![view isKindOfClass:[NSControl class]]) return;
        NSControl *control = (NSControl *)view;
        if ([control isKindOfClass:[NSTextField class]] && !((NSTextField *)control).editable) return;  // labels
        if ([control isKindOfClass:[NSScroller class]]) return;
        // A finding's symbol: its state word for VoiceOver (checked apart).
        if ([control isKindOfClass:[NSImageView class]]) return;
        if (![control.accessibilityLabel hasPrefix:@"Intake setup"]) {
            if (bad++ == 0) name = std::string(NSStringFromClass(control.class).UTF8String) + " " +
                                   (control.accessibilityLabel ?: @"(none)").UTF8String;
        }
    });
    if (first) *first = name;
    return bad;
}

void checkFrame(JLIntakeSetupSheet *sheet, const std::string &what) {
    layOut(sheet);
    const NSSize size = sheet.window.contentView.frame.size;
    CHECK_FLOAT_EQ(size.width, 560, (what + ": 560 wide").c_str());
    CHECK_FLOAT_EQ(size.height, 440, (what + ": 440 high").c_str());
    CHECK_EQ(clippedLabels(sheet.window.contentView), 0, (what + ": no label cut off").c_str());
    CHECK_EQ(viewsOutside(sheet), 0, (what + ": nothing outside the window").c_str());
    CHECK_EQ(overlaps(sheet), 0, (what + ": no two views overlap").c_str());
    CHECK_EQ(ambiguous(sheet), 0, (what + ": no ambiguous layout").c_str());
    std::string first;
    CHECK_EQ(unlabelled(sheet, &first), 0, (what + ": every control labelled (" + first + ")").c_str());
    // The page area ends above the buttons.
    NSView *content = sheet.window.contentView;
    const NSRect page = [content convertRect:sheet.pageView.frame fromView:sheet.pageView.superview];
    const NSRect right = sheet.rightButton.frame;
    const NSRect left = sheet.leftButton.frame;
    const CGFloat buttonsTop = std::max(NSMaxY(right), NSMaxY(left));
    // Content view is not flipped: the page sits above the buttons.
    CHECK(NSMinY(page) >= buttonsTop - kTol, (what + ": the page above the footer").c_str());
}

struct FooterWant {
    NSString *left;   // nil: hidden
    bool back;
    NSString *right;  // nil: hidden
    bool rightEnabled;
};

void checkFooter(JLIntakeSetupSheet *sheet, const FooterWant &want, const std::string &what) {
    NSButton *left = sheet.leftButton;
    NSButton *back = sheet.backButton;
    NSButton *right = sheet.rightButton;
    if (want.left == nil) {
        CHECK(left.hidden, (what + ": no left button").c_str());
    } else {
        CHECK(!left.hidden, (what + ": a left button").c_str());
        CHECK([left.title isEqualToString:want.left], (what + ": left is " + want.left.UTF8String).c_str());
        CHECK([left.keyEquivalent isEqualToString:@"\e"], (what + ": Escape on the left button").c_str());
        CHECK([left.accessibilityLabel isEqualToString:JLIntakeSetupLabel(want.left)],
              (what + ": its label").c_str());
    }
    CHECK(back.hidden == !want.back, (what + (want.back ? ": Back" : ": no Back")).c_str());
    if (want.right == nil) {
        CHECK(right.hidden, (what + ": no default button").c_str());
        CHECK(right.keyEquivalent.length == 0, (what + ": Return goes nowhere").c_str());
    } else {
        CHECK(!right.hidden, (what + ": a default button").c_str());
        CHECK([right.title isEqualToString:want.right], (what + ": right is " + want.right.UTF8String).c_str());
        CHECK([right.keyEquivalent isEqualToString:@"\r"], (what + ": Return on it").c_str());
        CHECK(right.enabled == want.rightEnabled, (what + (want.rightEnabled ? ": enabled" : ": disabled")).c_str());
    }
    if (!left.hidden && !right.hidden) {
        CHECK(NSMaxX(left.frame) < NSMinX(right.frame), (what + ": left at the left").c_str());
    }
    if (!back.hidden) {
        CHECK(NSMaxX(back.frame) <= NSMinX(right.frame) - 8, (what + ": Back left of the default").c_str());
    }
}

bool showsText(JLIntakeSetupSheet *sheet, NSString *text) {
    for (NSString *t in [sheet visibleTexts]) {
        if ([t isEqualToString:text]) return true;
    }
    return false;
}

bool showsTextContaining(JLIntakeSetupSheet *sheet, NSString *text) {
    for (NSString *t in [sheet visibleTexts]) {
        if ([t containsString:text]) return true;
    }
    return false;
}

NSString *S(const std::string &s) {
    return @(s.c_str());
}

} // anonymous namespace

// Every page with the footer table's buttons.
static void testFooterTable() {
    SheetTestDelegate *d = [[SheetTestDelegate alloc] init];
    struct Case {
        const char *name;
        SetupModel m;
        FooterWant want;
        NSString *title;
    };
    std::vector<Case> cases;
    cases.push_back({"Checking", model(SetupPage::Checking), {@"Cancel", false, @"Continue", false}, @"Set Up Intake"});
    SetupModel failed = model(SetupPage::CheckFailed);
    failed.checkFailedText = "This CLI cannot set up rules: it needs CLI 0.6.0 or later.";
    cases.push_back({"CheckFailed", failed, {nil, false, @"Close", true}, @"Set Up Intake"});
    SetupModel req = model(SetupPage::Requirements);
    req.doctorDone = true;
    cases.push_back({"Requirements", req, {@"Cancel", false, @"Continue", true}, @"Requirements"});
    cases.push_back({"Income", model(SetupPage::Income), {@"Cancel", true, @"Continue", true}, @"Income folders"});
    cases.push_back({"Library", model(SetupPage::Library), {@"Cancel", true, @"Continue", true}, @"Library"});
    cases.push_back({"Journal", model(SetupPage::Journal), {@"Cancel", true, @"Continue", true}, @"Journal"});
    SetupModel rules = model(SetupPage::Rules);
    cases.push_back({"Rules, dry run pending", rules, {@"Cancel", true, @"Create", false}, @"Rules folder"});
    dryRunOk(rules);
    cases.push_back({"Rules, dry run Ok", rules, {@"Cancel", true, @"Create", true}, @"Rules folder"});
    SetupModel running = rules;
    running.create.phase = CreatePhase::Running;
    cases.push_back({"Rules, init running", running, {nil, false, nil, false}, @"Rules folder"});
    SetupModel reported = rules;
    reported.create.phase = CreatePhase::Reported;
    cases.push_back({"Rules, after the 10 s report", reported, {nil, false, @"Close", true}, @"Rules folder"});
    SetupModel maps = model(SetupPage::Maps);
    maps.create.phase = CreatePhase::Done;
    maps.create.folder = kRules;
    maps.build.layoutLines = {"music.hq: [Electronic], [Ambient], [Compilations]"};
    cases.push_back({"Maps, Full", maps, {@"Later", false, @"Build", true}, @"Collection maps"});
    SetupModel mapsOnly = model(SetupPage::Maps, SetupMode::MapsOnly);
    mapsOnly.incomeFolders = {"/Users/x/Music/fixture-income"};
    mapsOnly.savedRulesDir = kRules;
    cases.push_back({"Maps, MapsOnly", mapsOnly, {@"Cancel", true, @"Build", true}, @"Collection maps"});
    SetupModel building = maps;
    building.build.phase = BuildPhase::Running;
    building.build.startedAt = 1000.0 - 200;
    cases.push_back({"Maps, building", building, {@"Close", false, nil, false}, @"Collection maps"});
    SetupModel built = maps;
    built.build.phase = BuildPhase::Finished;
    built.build.result.ok = true;
    built.build.result.text = "Built the maps: 12 collections, 840 artists, 61 labels from 2400 releases.";
    built.build.result.reportPath = kRules + "/name-variants.txt";
    built.build.result.buttons = MapsButtons::Done;
    cases.push_back({"Maps, built", built, {nil, false, @"Done", true}, @"Collection maps"});
    SetupModel retry = maps;
    retry.build.phase = BuildPhase::Finished;
    retry.build.result.text = "The maps could not be built: the library folder could not be read.";
    retry.build.result.buttons = MapsButtons::LaterBuild;
    cases.push_back({"Maps, retryable failure", retry, {@"Later", false, @"Build", true}, @"Collection maps"});
    SetupModel retryOnly = mapsOnly;
    retryOnly.build = retry.build;
    cases.push_back({"Maps, MapsOnly failure", retryOnly, {@"Cancel", false, @"Build", true}, @"Collection maps"});
    SetupModel done = model(SetupPage::Done);
    done.create.phase = CreatePhase::Done;
    done.create.folder = kRules;
    cases.push_back({"Done", done, {nil, false, @"Done", true}, @"Done"});
    SetupModel checkingMaps = model(SetupPage::Checking, SetupMode::MapsOnly);
    cases.push_back({"Checking, MapsOnly", checkingMaps, {@"Cancel", false, @"Continue", false}, @"Build Collection Maps"});
    SetupModel libraryOnly = model(SetupPage::Library, SetupMode::MapsOnly);
    cases.push_back({"Library, MapsOnly", libraryOnly, {@"Cancel", false, @"Continue", true}, @"Library"});

    for (const Case &c : cases) {
        g_context = std::string("footer: ") + c.name;
        JLIntakeSetupSheet *sheet = newSheet(d);
        [sheet render:c.m];
        checkFrame(sheet, c.name);
        checkFooter(sheet, c.want, c.name);
        CHECK([sheet.titleLabel.stringValue isEqualToString:c.title], "the title");
        CHECK(sheet.shownPage == c.m.page, "the page shown");
        const int step = setupStepNumber(c.m);
        if (step > 0) {
            NSString *want = [NSString stringWithFormat:@"Step %d of %zu", step, setupSteps(c.m).size()];
            CHECK([sheet.stepLabel.stringValue isEqualToString:want], "Step n of m");
        } else {
            CHECK(sheet.stepLabel.hidden, "no step");
        }
        CHECK(sheet.footnote.hidden == (c.m.page != SetupPage::Maps), "the Maps footnote on Maps only");
        if (c.m.page == SetupPage::Maps) {
            CHECK([sheet.footnote.stringValue isEqualToString:S(kMapsLaterText)], "kMapsLaterText");
            CHECK(NSMaxY(sheet.footnote.frame) < NSMinY(sheet.rightButton.frame), "under the buttons");
        }
    }
}

// Escape: the left button when there is one; else the only button when it
// closes; nothing while the real init runs. Return: the default button.
static void testEscapeAndReturn() {
    SheetTestDelegate *d = [[SheetTestDelegate alloc] init];
    auto escape = [&](const SetupModel &m) {
        JLIntakeSetupSheet *sheet = newSheet(d);
        [sheet render:m];
        layOut(sheet);
        d.closes = 0;
        [sheet.window cancelOperation:nil];
        return d.closes;
    };
    g_context = "escape";
    CHECK_EQ(escape(model(SetupPage::Income)), 1, "Income: Cancel");
    SetupModel failed = model(SetupPage::CheckFailed);
    failed.checkFailedText = "x";
    CHECK_EQ(escape(failed), 1, "CheckFailed: Close");
    CHECK_EQ(escape(model(SetupPage::Done)), 1, "Done: Done");
    SetupModel running = model(SetupPage::Rules);
    dryRunOk(running);
    running.create.phase = CreatePhase::Running;
    CHECK_EQ(escape(running), 0, "init running: nothing");
    SetupModel building = model(SetupPage::Maps);
    building.build.phase = BuildPhase::Running;
    CHECK_EQ(escape(building), 1, "building: Close");
    SetupModel retry = model(SetupPage::Maps);
    retry.build.phase = BuildPhase::Finished;
    retry.build.result.buttons = MapsButtons::LaterBuild;
    retry.build.result.text = "failed";
    CHECK_EQ(escape(retry), 1, "failed build: Later");

    g_context = "escape key";
    JLIntakeSetupSheet *sheet = newSheet(d);
    [sheet render:model(SetupPage::Done)];
    d.closes = 0;
    NSEvent *esc = [NSEvent keyEventWithType:NSEventTypeKeyDown
                                    location:NSZeroPoint
                               modifierFlags:0
                                   timestamp:0
                                windowNumber:sheet.window.windowNumber
                                     context:nil
                                  characters:@"\e"
                 charactersIgnoringModifiers:@"\e"
                                   isARepeat:NO
                                     keyCode:53];
    [sheet.window keyDown:esc];
    CHECK_EQ(d.closes, 1, "Escape's key down on Done closes");

    g_context = "buttons";
    SetupModel req = model(SetupPage::Requirements);
    req.doctorDone = true;
    sheet = newSheet(d);
    [sheet render:req];
    d.continues = 0;
    [sheet.rightButton performClick:nil];
    CHECK_EQ(d.continues, 1, "Continue");
    SetupModel lib = model(SetupPage::Library);
    sheet = newSheet(d);
    [sheet render:lib];
    d.backs = 0;
    [sheet.backButton performClick:nil];
    CHECK_EQ(d.backs, 1, "Back");
    SetupModel rules = model(SetupPage::Rules);
    dryRunOk(rules);
    sheet = newSheet(d);
    [sheet render:rules];
    d.creates = 0;
    [sheet.rightButton performClick:nil];
    CHECK_EQ(d.creates, 1, "Create");
    d.checks = 0;
    [(NSButton *)[sheet controlWithLabel:@"Check Again"] performClick:nil];
    CHECK_EQ(d.checks, 1, "Check Again");
    SetupModel maps = model(SetupPage::Maps);
    sheet = newSheet(d);
    [sheet render:maps];
    d.builds = 0;
    [sheet.rightButton performClick:nil];
    CHECK_EQ(d.builds, 1, "Build");
    d.closes = 0;
    [sheet.leftButton performClick:nil];
    CHECK_EQ(d.closes, 1, "Later");
}

// Long paths truncate in their fields, the fields stay inside the window.
static void testLongPaths() {
    SheetTestDelegate *d = [[SheetTestDelegate alloc] init];
    g_context = "long paths";
    SetupModel m = model(SetupPage::Library);
    m.spec.library = kLongPath;
    m.spec.hiresLibrary = kLongPath + "-uhq";
    JLIntakeSetupSheet *sheet = newSheet(d);
    [sheet render:m];
    checkFrame(sheet, "library");
    NSTextField *library = (NSTextField *)[sheet controlWithLabel:@"Library folder"];
    CHECK(library != nil, "the library field");
    CHECK([library.stringValue isEqualToString:S(kLongPath)], "filled from the model");
    CHECK(library.lineBreakMode == NSLineBreakByTruncatingMiddle, "truncates in the middle");
    CHECK(library.intrinsicContentSize.width > NSWidth(library.frame) || library.intrinsicContentSize.width < 0,
          "longer than the field");
    NSButton *same = (NSButton *)[sheet controlWithLabel:@"Same as library"];
    CHECK(same.state == NSControlStateValueOff, "Same as library off for a hi-res path");
    NSTextField *hires = (NSTextField *)[sheet controlWithLabel:@"Hi-res library folder"];
    CHECK(hires.enabled, "the hi-res field enabled");

    SetupModel rules = model(SetupPage::Rules);
    rules.rulesDir = kLongPath + "/rules";
    rules.spec.library = kLongPath;
    sheet = newSheet(d);
    [sheet render:rules];
    checkFrame(sheet, "rules");
}

// The income table with 1 and 8 rows; + and −; the problems.
static void testIncomeTable() {
    SheetTestDelegate *d = [[SheetTestDelegate alloc] init];
    for (int count : {1, 8}) {
        g_context = "income table: " + std::to_string(count) + " rows";
        SetupModel m = model(SetupPage::Income);
        m.spec.income.clear();
        for (int i = 1; i <= count; i++) m.spec.income.push_back(income(i));
        JLIntakeSetupSheet *sheet = newSheet(d);
        [sheet render:m];
        checkFrame(sheet, "income");
        NSTableView *table = sheet.incomeTable;
        CHECK(table != nil, "the table");
        CHECK_EQ((int)table.numberOfRows, count, "one row per income folder");
        NSScrollView *scroll = table.enclosingScrollView;
        CHECK(NSHeight(scroll.frame) >= 96 - kTol, "at least four rows high");
        CHECK(NSWidth(table.frame) <= NSWidth(scroll.contentView.bounds) + kTol, "the columns fit the box");
        NSRect last = [table rectOfColumn:table.numberOfColumns - 1];
        CHECK(NSMaxX(last) <= NSWidth(scroll.contentView.bounds) + kTol, "the Type column inside the box");
        NSPopUpButton *type = (NSPopUpButton *)[table viewAtColumn:[table columnWithIdentifier:@"type"]
                                                               row:0
                                                   makeIfNecessary:YES].subviews.firstObject;
        CHECK([table columnWithIdentifier:@"path"] == 1 && [table columnWithIdentifier:@"type"] == 2,
              "Name, Folder, Type");
        CHECK([type.titleOfSelectedItem isEqualToString:@"web"], "row 1's type");
        CHECK([type.accessibilityLabel isEqualToString:JLIntakeSetupLabel(@"Type, row 1")], "its label");
        NSTextField *path = ((NSTableCellView *)[table viewAtColumn:[table columnWithIdentifier:@"path"]
                                                                row:0
                                                    makeIfNecessary:YES]).textField;
        CHECK(path.lineBreakMode == NSLineBreakByTruncatingMiddle, "folders truncate in the middle");
        CHECK([path.toolTip isEqualToString:path.stringValue], "the whole path as the tooltip");
    }

    g_context = "income table: edits";
    SetupModel m = model(SetupPage::Income);
    JLIntakeSetupSheet *sheet = newSheet(d);
    [sheet render:m];
    d.specs = 0;
    [sheet addIncomeFolders:@[ @"/Users/x/Music/fixture-income/web", @"/Users/x/Music/fixture-income/slsk" ]];
    CHECK_EQ(d.specs, 1, "+ reports the spec once");
    CHECK_EQ((int)d.spec.income.size(), 3, "two rows added");
    CHECK(d.spec.income[1].name == defaultIncomeName("/Users/x/Music/fixture-income/web"), "named by the folder");
    CHECK(d.spec.income[2].sourceType == "web", "new rows web");
    CHECK_EQ((int)sheet.incomeTable.numberOfRows, 3, "the table shows them before the model does");
    // The model catches up: no reload needed, rows stay.
    SetupModel after = m;
    after.spec = d.spec;
    [sheet render:after];
    CHECK_EQ((int)sheet.incomeTable.numberOfRows, 3, "same rows after the render");
    [sheet setText:@"soulseek" forLabel:@"Type, row 3"];
    CHECK(d.spec.income[2].sourceType == "soulseek", "the type pop-up reports the spec");
    [sheet setText:@"downloads" forLabel:@"Name, row 2"];
    CHECK(d.spec.income[1].name == "downloads", "a name edit reports the spec");
    [sheet.incomeTable selectRowIndexes:[NSIndexSet indexSetWithIndex:0] byExtendingSelection:NO];
    NSButton *remove = (NSButton *)[sheet controlWithLabel:@"Remove income folders"];
    CHECK(remove.enabled, "− enabled with a selection");
    [remove performClick:nil];
    CHECK_EQ((int)d.spec.income.size(), 2, "− removes the selected row");
    CHECK(d.spec.income[0].name == "downloads", "the others stay in order");

    g_context = "income table: problems";
    SetupModel none = model(SetupPage::Income);
    none.spec.income.clear();
    sheet = newSheet(d);
    [sheet render:none];
    checkFrame(sheet, "no income");
    CHECK(showsText(sheet, S(kSetupNoIncomeText)), "Add at least one income folder.");
    CHECK(!sheet.rightButton.enabled, "Continue disabled");
    SetupModel bad = model(SetupPage::Income);
    bad.spec.income.clear();
    for (int i = 1; i <= 8; i++) {
        SetupIncome in = income(i);
        in.path = "relative/path-" + std::to_string(i);
        bad.spec.income.push_back(in);
    }
    sheet = newSheet(d);
    [sheet render:bad];
    checkFrame(sheet, "eight rows with problems");
    CHECK(showsTextContaining(sheet, @"Row 8:"), "a line for row 8");
}

// The Rules page with eight income rows and three E_EXISTS lines: the box
// scrolls, the sentence and the footer stay in place.
static void testRulesScrolls() {
    SheetTestDelegate *d = [[SheetTestDelegate alloc] init];
    g_context = "rules page";
    SetupModel m = model(SetupPage::Rules);
    m.spec.income.clear();
    for (int i = 1; i <= 8; i++) m.spec.income.push_back(income(i));
    m.spec.hiresLibrary = kLibrary + "-uhq";
    m.dryRun.resultKey = dryRunKey(m.spec, m.rulesDir);
    m.dryRun.resultOk = false;
    for (const char *file : {"income.yaml", "structure.yaml", "styles.yaml"}) {
        m.dryRun.errorLines.push_back("A rules file is already there: " + m.rulesDir + "/" + file +
                                      ". Intake never overwrites rules: choose another folder.");
    }
    JLIntakeSetupSheet *sheet = newSheet(d);
    [sheet render:m];
    checkFrame(sheet, "rules");
    CHECK(!sheet.rightButton.enabled, "Create disabled");
    CHECK(showsTextContaining(sheet, @"income-8"), "the summary lists row 8");
    CHECK(showsTextContaining(sheet, @"styles.yaml. Intake never"), "the third E_EXISTS line");
    CHECK(showsText(sheet, S(setupCreateSentence(true))), "the Create sentence");
    __block NSScrollView *summary = nil;
    forEachShown(sheet.pageView, ^(NSView *view) {
        if ([view isKindOfClass:[NSScrollView class]] &&
            [view.accessibilityLabel isEqualToString:JLIntakeSetupLabel(@"Summary")]) {
            summary = (NSScrollView *)view;
        }
    });
    CHECK(summary != nil, "the summary box");
    CHECK(NSHeight(summary.documentView.frame) > NSHeight(summary.contentView.bounds), "it scrolls");
    CHECK(NSHeight(summary.frame) >= 60 - kTol, "at least 60 high");

    g_context = "rules page: running and reported";
    SetupModel running = model(SetupPage::Rules);
    dryRunOk(running);
    running.create.phase = CreatePhase::Running;
    sheet = newSheet(d);
    [sheet render:running];
    checkFrame(sheet, "running");
    CHECK(showsText(sheet, S(kCreateRunningText)), "Creating the rules…");
    NSTextField *field = (NSTextField *)[sheet controlWithLabel:@"Rules folder"];
    CHECK(!field.enabled, "the folder locked while it runs");
    running.create.phase = CreatePhase::Reported;
    [sheet render:running];
    checkFrame(sheet, "reported");
    CHECK(showsText(sheet, S(kInitSlowText)), "the 10 s report");

    g_context = "rules page: Ok";
    SetupModel ok = model(SetupPage::Rules);
    dryRunOk(ok);
    sheet = newSheet(d);
    [sheet render:ok];
    checkFrame(sheet, "ok");
    CHECK(showsText(sheet, S(dryRunOkText(ok.dryRun.result, ok.rulesDir))), "the dry run's Ok line");

    // A failed Create clears the dry run's result and schedules no check:
    // its error shows, and no "Checking…" claims one runs.
    g_context = "rules page: Create failed";
    SetupModel failedCreate = model(SetupPage::Rules);
    failedCreate.create.phase = CreatePhase::Failed;
    failedCreate.create.errorLines = {"Intake could not write the rules: File error. No rules file was written."};
    failedCreate.dryRun.resultKey.clear();
    failedCreate.dryRun.resultOk = false;
    failedCreate.dryRun.running = false;
    sheet = newSheet(d);
    [sheet render:failedCreate];
    checkFrame(sheet, "create failed");
    CHECK(showsTextContaining(sheet, @"No rules file was written."), "the error line");
    CHECK(!showsText(sheet, S(kDryRunRunningText)), "no Checking… while nothing runs");
    CHECK(!sheet.rightButton.enabled, "Create disabled until a check passes");

    g_context = "rules page: a line that is not UTF-8";
    failedCreate.create.errorLines = {"bad \xff", "good"};
    sheet = newSheet(d);
    [sheet render:failedCreate];
    CHECK(showsText(sheet, @"\ngood"), "only that line is empty");
}

// Long texts wrap: CheckFailed, a failed doctor, a failed build.
static void testErrorTextsWrap() {
    SheetTestDelegate *d = [[SheetTestDelegate alloc] init];
    const std::string longError =
        "intake version failed: the CLI at /Users/x/tools/intake/cli.ts exited with status 2 and printed nothing that "
        "parses as JSON; check the bun path and the rules folder, then try again. Further detail: E_NO_CLI, stdout "
        "was empty, stderr said nothing useful at all.";
    g_context = "wrap: CheckFailed";
    SetupModel failed = model(SetupPage::CheckFailed);
    failed.checkFailedText = longError;
    JLIntakeSetupSheet *sheet = newSheet(d);
    [sheet render:failed];
    checkFrame(sheet, "check failed");
    CHECK(showsText(sheet, S(longError)), "the whole text");

    g_context = "wrap: Requirements";
    SetupModel req = model(SetupPage::Requirements);
    req.doctorDone = true;
    req.doctorError = longError;
    sheet = newSheet(d);
    [sheet render:req];
    checkFrame(sheet, "doctor failed");
    CHECK(showsText(sheet, S(doctorFailedSheetText(longError))), "the sheet's failure line");
    req.doctorError.clear();
    req.findings = {
        {"bun", DoctorState::Found, "bun", "1.2.0 at /opt/homebrew/bin/bun"},
        {"ffprobe", DoctorState::Missing, "ffprobe", "Not found. Install it with: brew install ffmpeg"},
        {"metaflac", DoctorState::Problem, "metaflac", longError},
        {"beets", DoctorState::Info, "beets", "Not needed by Intake."},
    };
    [sheet render:req];
    checkFrame(sheet, "findings");
    CHECK(showsText(sheet, @"ffprobe"), "a finding's title");
    __block int symbols = 0;
    __block bool missingWord = false;
    forEachShown(sheet.pageView, ^(NSView *view) {
        if (![view isKindOfClass:[NSImageView class]]) return;
        symbols++;
        if ([view.accessibilityLabel isEqualToString:@"Missing"]) missingWord = true;
    });
    CHECK_EQ(symbols, 4, "one symbol per finding");
    CHECK(missingWord, "the symbol says Missing to VoiceOver");
    req.doctorRunning = true;
    [sheet render:req];
    CHECK(showsText(sheet, S(kDoctorRunningText)), "Checking… while doctor runs");
    CHECK(![sheet controlWithLabel:@"Check Again"].enabled, "Check Again waits");

    g_context = "wrap: Maps";
    SetupModel maps = model(SetupPage::Maps);
    maps.mode = SetupMode::Full;
    maps.create.phase = CreatePhase::Done;
    maps.create.folder = kRules;
    maps.build.phase = BuildPhase::Finished;
    maps.build.result.text = longError;
    maps.build.result.buttons = MapsButtons::LaterBuild;
    for (int i = 0; i < 4; i++) maps.build.layoutLines.push_back("music.hq: [Electronic], [Ambient], [Rock]");
    sheet = newSheet(d);
    [sheet render:maps];
    checkFrame(sheet, "build failed");
    CHECK(showsText(sheet, S(longError)), "the build's failure");
    CHECK(showsText(sheet, S(setupDoneText(kRules, true, false, false))), "the rules are written, on top");

    g_context = "wrap: Maps built";
    maps.build.result.ok = true;
    maps.build.result.text = "Built the maps.";
    maps.build.result.reportPath = kRules + "/name-variants.txt";
    maps.build.result.buttons = MapsButtons::Done;
    __block NSString *revealed = nil;
    sheet.reveal = ^(NSString *path) {
        revealed = path;
    };
    [sheet render:maps];
    checkFrame(sheet, "built");
    NSButton *show = (NSButton *)[sheet controlWithLabel:@"Show name variants in Finder"];
    CHECK(show != nil, "Show in Finder for the report");
    [show performClick:nil];
    CHECK([revealed isEqualToString:S(kRules + "/name-variants.txt")], "reveals the report");

    g_context = "wrap: Maps running and blocked";
    maps.build = BuildState();
    maps.build.layoutReading = true;
    maps.build.phase = BuildPhase::Running;
    maps.build.startedAt = 1000.0 - 130;
    [sheet render:maps];
    checkFrame(sheet, "building");
    CHECK(showsText(sheet, @"Reading…"), "Reading… while the layout is read");
    CHECK(showsText(sheet, S(buildRunningText(1000.0 - 130, 1000.0))), "the running line from the clock");
    maps.build = BuildState();
    maps.build.blocker = "a scan is running";
    [sheet render:maps];
    checkFrame(sheet, "blocked");
    CHECK(showsText(sheet, S(buildBlockedText("a scan is running"))), "Build waits");
    CHECK(!sheet.rightButton.enabled, "Build disabled while it waits");
}

// Tab follows the page's controls, then the footer's; the first field takes
// the focus.
static void testKeyOrder() {
    SheetTestDelegate *d = [[SheetTestDelegate alloc] init];
    g_context = "key order";
    JLIntakeSetupSheet *sheet = newSheet(d);
    [sheet render:model(SetupPage::Library)];
    layOut(sheet);
    NSArray<NSView *> *order = sheet.keyOrder;
    NSArray<NSString *> *want = @[
        @"Library folder", @"Choose library folder", @"Hi-res library folder", @"Choose hi-res library folder",
        @"Same as library", @"Cancel", @"Back", @"Continue"
    ];
    CHECK_EQ((int)order.count, (int)want.count, "eight views");
    for (NSUInteger i = 0; i < std::min(order.count, want.count); i++) {
        CHECK([order[i].accessibilityLabel isEqualToString:JLIntakeSetupLabel(want[i])],
              ("position " + std::to_string(i) + ": " + want[i].UTF8String).c_str());
        CHECK(order[i].nextKeyView == order[(i + 1) % order.count], "linked to the next");
    }
    NSWindow *window = sheet.window;
    NSView *focus = (NSView *)window.firstResponder;
    if ([focus isKindOfClass:[NSText class]]) focus = (NSView *)((NSText *)focus).delegate;
    CHECK(focus == order.firstObject, "the library field has the focus");
    CHECK(!window.autorecalculatesKeyViewLoop, "the window's own recalculation off");

    // A new page: a new order, the old page's views gone.
    [sheet render:model(SetupPage::Journal)];
    order = sheet.keyOrder;
    CHECK([order.firstObject.accessibilityLabel isEqualToString:JLIntakeSetupLabel(@"Journal file")], "Journal first");
    CHECK([sheet controlWithLabel:@"Library folder"] == nil, "the Library page is gone");

    g_context = "key order: income";
    [sheet render:model(SetupPage::Income)];
    order = sheet.keyOrder;
    CHECK(order.firstObject == sheet.incomeTable, "the table first");
    CHECK([order[1].accessibilityLabel isEqualToString:JLIntakeSetupLabel(@"Add income folders")], "then +");
}

// Edits go to the events at once; a render of the same page leaves what
// is typed alone.
static void testEdits() {
    SheetTestDelegate *d = [[SheetTestDelegate alloc] init];
    g_context = "edits: library";
    SetupModel m = model(SetupPage::Library);
    JLIntakeSetupSheet *sheet = newSheet(d);
    [sheet render:m];
    NSButton *same = (NSButton *)[sheet controlWithLabel:@"Same as library"];
    NSTextField *hires = (NSTextField *)[sheet controlWithLabel:@"Hi-res library folder"];
    CHECK(same.state == NSControlStateValueOn, "Same as library on for an empty hi-res library");
    CHECK(!hires.enabled, "the hi-res field disabled");
    CHECK([sheet setText:@"/Volumes/music/fixture-library/music.new" forLabel:@"Library folder"], "typed");
    CHECK(d.spec.library == "/Volumes/music/fixture-library/music.new", "the spec's library");
    [sheet render:m];  // the model has not caught up yet
    NSTextField *library = (NSTextField *)[sheet controlWithLabel:@"Library folder"];
    CHECK([library.stringValue isEqualToString:@"/Volumes/music/fixture-library/music.new"], "the typed text stays");
    CHECK([sheet setText:@"0" forLabel:@"Same as library"], "Same as library off");
    CHECK(hires.enabled, "the hi-res field enabled");
    CHECK([sheet setText:@"/Volumes/music/fixture-library/music.uhq" forLabel:@"Hi-res library folder"], "typed");
    CHECK(d.spec.hiresLibrary == "/Volumes/music/fixture-library/music.uhq", "the spec's hi-res library");
    CHECK([sheet setText:@"1" forLabel:@"Same as library"], "Same as library on");
    CHECK(d.spec.hiresLibrary.empty(), "Same as library: no hi-res library");

    g_context = "edits: problems once typed";
    SetupModel relative = model(SetupPage::Library);
    relative.spec.library = "";
    sheet = newSheet(d);
    [sheet render:relative];
    const size_t before = [sheet visibleTexts].count;
    CHECK(!sheet.rightButton.enabled, "Continue disabled while empty");
    relative.spec.library = "music/relative";
    [sheet setText:@"music/relative" forLabel:@"Library folder"];
    [sheet render:relative];
    checkFrame(sheet, "a problem line");
    CHECK([sheet visibleTexts].count > before, "a problem line under the field once it holds text");

    g_context = "edits: journal and rules";
    sheet = newSheet(d);
    [sheet render:model(SetupPage::Journal)];
    CHECK([sheet setText:@"/Volumes/music/fixture-library/journal.ndjson" forLabel:@"Journal file"], "typed");
    CHECK(d.journal == "/Volumes/music/fixture-library/journal.ndjson", "the journal path");
    sheet = newSheet(d);
    [sheet render:model(SetupPage::Rules)];
    CHECK([sheet setText:@"/Volumes/music/fixture-library/rules2" forLabel:@"Rules folder"], "typed");
    CHECK(d.rulesDir == "/Volumes/music/fixture-library/rules2", "the rules folder");
    CHECK(![sheet setText:@"x" forLabel:@"No such field"], "no such field");
}

// end: once, and renders after it change nothing.
static void testEnd() {
    SheetTestDelegate *d = [[SheetTestDelegate alloc] init];
    g_context = "end";
    __weak JLIntakeSetupSheet *weak = nil;
    @autoreleasepool {
        JLIntakeSetupSheet *sheet = newSheet(d);
        weak = sheet;
        [sheet render:model(SetupPage::Income)];
        [sheet end];
        CHECK(sheet.ended, "ended");
        [sheet render:model(SetupPage::Library)];
        CHECK(sheet.shownPage == SetupPage::Income, "no render after the end");
        [sheet end];
    }
    CHECK(weak != nil, "alive until the main queue's next turn");
    [[NSRunLoop mainRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.05]];
    CHECK(weak == nil, "then released");
}

// --- the recorded pages ---

namespace {

std::string quotedText(NSString *s) {
    return setup_cases::inQuotes((s ?: @"").UTF8String);
}

std::string colourName(NSColor *colour) {
    if ([colour isEqual:[NSColor labelColor]]) return "plain";
    if ([colour isEqual:[NSColor secondaryLabelColor]]) return "grey";
    if ([colour isEqual:[NSColor systemRedColor]]) return "red";
    if ([colour isEqual:[NSColor systemOrangeColor]]) return "orange";
    if ([colour isEqual:[NSColor systemGreenColor]]) return "green";
    if ([colour isEqual:[NSColor systemBlueColor]]) return "blue";
    return "?";
}

std::string plainNumber(CGFloat n) {
    return std::to_string(std::lround(n));
}

// The page's lines, as fixtures/setup-sheet.txt has them.
struct PageLines {
    std::string out;

    void line(const std::string &s) { out += s + "\n"; }

    // Word joiners keep the Mac's lines from breaking at a "/".
    static std::string said(NSTextField *label) {
        return quotedText([label.stringValue stringByReplacingOccurrencesOfString:@"\u2060" withString:@""]);
    }

    static CGFloat boxWidth() {
        const NSSize size = [NSScrollView contentSizeForFrameSize:NSMakeSize(520, 200)
                                          horizontalScrollerClass:nil
                                            verticalScrollerClass:[NSScroller class]
                                                       borderType:NSBezelBorder
                                                      controlSize:NSControlSizeRegular
                                                    scrollerStyle:NSScrollerStyleLegacy];
        return std::floor(size.width) - 12;
    }

    void label(NSTextField *label) {
        std::string s = "line " + plainNumber(label.font.pointSize);
        const bool wraps = label.lineBreakMode == NSLineBreakByWordWrapping;
        if (wraps) {
            const CGFloat less = (insideClipView(label) ? boxWidth() : 520) - label.preferredMaxLayoutWidth;
            s += " wrap" + (less == 0 ? std::string() : " less " + plainNumber(less));
        }
        if (label.selectable) s += " select";
        NSAttributedString *text = label.attributedStringValue;
        __block int runs = 0;
        __block std::string coloured;
        [text enumerateAttribute:NSForegroundColorAttributeName
                         inRange:NSMakeRange(0, text.length)
                         options:0
                      usingBlock:^(NSColor *colour, NSRange range, BOOL *) {
                          runs++;
                          coloured += " " + colourName(colour) + " " +
                                      quotedText([text.string substringWithRange:range]);
                      }];
        line(s + (runs > 1 ? coloured : " " + colourName(label.textColor) + " " + said(label)));
    }

    void view(NSView *view) {
        if (view.hidden) return;
        const std::string name = quotedText(view.accessibilityLabel);
        if ([view isKindOfClass:[NSStackView class]]) {
            for (NSView *child in ((NSStackView *)view).arrangedSubviews) this->view(child);
        } else if ([view isKindOfClass:[NSScrollView class]]) {
            NSView *document = ((NSScrollView *)view).documentView;
            if ([document isKindOfClass:[NSTableView class]]) return table((NSTableView *)document);
            line("box " + name);
            stack((NSStackView *)document.subviews.firstObject);
            line("end");
        } else if ([view isKindOfClass:[NSPopUpButton class]]) {
            NSPopUpButton *popup = (NSPopUpButton *)view;
            line("choice " + name + " " + quotedText(popup.titleOfSelectedItem) + " of " +
                 quotedText([popup.itemTitles componentsJoinedByString:@", "]));
        } else if ([view isKindOfClass:[NSButton class]]) {
            NSButton *button = (NSButton *)view;
            const bool box = [button.cell.accessibilityRole isEqualToString:NSAccessibilityCheckBoxRole];
            line((box ? (button.state == NSControlStateValueOn ? "ticked " : "unticked ") : "button ") +
                 quotedText(button.imagePosition == NSImageOnly ? @"" : button.title) + " " + name + (button.enabled ? " on" : " off"));
        } else if ([view isKindOfClass:[NSImageView class]]) {
            line("mark " + name + " " + colourName(((NSImageView *)view).contentTintColor));
        } else if ([view isKindOfClass:[NSProgressIndicator class]]) {
            line("busy " + name);
        } else if ([view isKindOfClass:[NSTextField class]]) {
            NSTextField *field = (NSTextField *)view;
            if (!field.editable) return label(field);
            line("field " + name + " " + quotedText(field.stringValue) + " hint " + quotedText(field.placeholderString) +
                 (field.enabled ? " on" : " off"));
        } else if (view.class == [NSView class]) {
            line("rest");
        } else {
            line(std::string("? ") + NSStringFromClass(view.class).UTF8String);
        }
    }

    void table(NSTableView *table) {
        std::string s = "table " + quotedText(table.accessibilityLabel);
        for (NSTableColumn *column in table.tableColumns) {
            s += " " + quotedText(column.title) + " " + plainNumber(column.width);
        }
        line(s);
        for (NSInteger row = 0; row < table.numberOfRows; row++) {
            for (NSInteger column = 0; column < table.numberOfColumns; column++) {
                view([table viewAtColumn:column row:row makeIfNecessary:YES].subviews.firstObject);
            }
        }
    }

    // The gap under each view with it.
    void stack(NSStackView *stack) {
        for (NSView *child in stack.arrangedSubviews) {
            if (child.hidden) continue;
            view(child);
            const CGFloat gap = [stack customSpacingAfterView:child];
            line("gap " + plainNumber(gap == NSStackViewSpacingUseDefault ? stack.spacing : gap));
        }
    }

    void footer(const char *place, NSButton *button) {
        if (button.hidden) return;
        line(std::string(place) + " " + quotedText(button.title) + " " + quotedText(button.accessibilityLabel) +
             (button.enabled ? " on" : " off"));
    }

    explicit PageLines(JLIntakeSetupSheet *sheet) {
        line("title " + quotedText(sheet.titleLabel.stringValue));
        if (!sheet.stepLabel.hidden) line("step " + quotedText(sheet.stepLabel.stringValue));
        stack((NSStackView *)sheet.pageView);
        footer("left", sheet.leftButton);
        footer("back", sheet.backButton);
        footer("right", sheet.rightButton);
        if (!sheet.footnote.hidden) line("footnote " + quotedText(sheet.footnote.stringValue));
        std::string keys = "keys";
        const NSInteger own = static_cast<NSInteger>(sheet.keyOrder.count) - 3;  // the footer's come last
        for (NSInteger i = 0; i < own; i++) keys += " " + quotedText(sheet.keyOrder[i].accessibilityLabel);
        line(keys);
        line("first " + quotedText(sheet.window.initialFirstResponder == sheet.rightButton
                                       ? @"the default button"
                                       : ((NSView *)sheet.window.initialFirstResponder).accessibilityLabel));
    }
};

} // anonymous namespace

static void testRecordedPages() {
    SheetTestDelegate *d = [[SheetTestDelegate alloc] init];
    std::string now;
    for (const setup_cases::Case &c : setup_cases::all()) {
        JLIntakeSetupSheet *sheet = newSheet(d);
        [sheet render:c.model];
        checkFrame(sheet, c.name);
        now += "# " + c.name + "\n" + PageLines(sheet).out;
    }
    g_context = "recorded pages";
    const std::string here = __FILE__;
    recorded::compare(here.substr(0, here.rfind('/')) + "/../../../core/intake/tests/fixtures/setup-sheet.txt", now,
                      [](const std::string &what, bool same) { CHECK(same, what.c_str()); });
}

int main() {
    @autoreleasepool {
        [NSApplication sharedApplication];
        testFooterTable();
        testEscapeAndReturn();
        testLongPaths();
        testIncomeTable();
        testRulesScrolls();
        testErrorTextsWrap();
        testKeyOrder();
        testEdits();
        testEnd();
        testRecordedPages();
    }
    TEST_MAIN_END();
}
