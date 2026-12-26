//
//  IntakePreferencesController.mm
//  foo_jl_intake
//
//  The Tools > Intake preferences page (PLAN.md B5, 3.9; doc 04 v1.2
//  "Preferences page"). Programmatic AppKit in the suite's card design (the
//  one SimPlaylist's and Waveform Seekbar's pages use): rounded cards 302 pt
//  wide in 1 to 3 columns, as many as the pane's width allows, each setting's
//  name above its field; semantic colours only (dark mode), no glass in form
//  content.
//
//  What stands on the page is core/intake/IntakePrefsRows.h, what its
//  controls do core/intake/IntakePrefsModel.h. Here the controls are made
//  from the rows (UI/IntakePrefsCards.h), and PageControls shows what the
//  model says. UI/IntakePrefsPage.h places the cards, switches the columns
//  and measures them again when a text changes.
//
//  While a colour well is active the shared colour panel shows its opacity
//  slider (IntakePrefsColorWell). The settings, the loader's status and the
//  setup sheet come through PrefsPageServices, so the page runs without
//  foobar2000 in Tests/IntakePreferencesControllerTests.mm.
//
//  Keyboard: the key view order runs through every control by card, 1 to 8
//  (Tab in the watched folders and share links fields moves on instead of
//  inserting a tab). It is built once and does not change with the columns.
//  foobar2000's Preferences window recalculates its key view loop by itself
//  (its nib sets autorecalculatesKeyViewLoop and no initialFirstResponder):
//  a geometric order that replaced the page's at the first show, and again at
//  the next Tab after any view was added or removed (the income table's rows
//  on every status refresh). On the old one-column page that order happened
//  to be the intended one; on the cards it is not (the first Tab went from
//  the info button to the CLI's Browse, not its field). So viewWillAppear
//  and viewDidAppear (after the first show's recalculation) call the scroll
//  view's joinWindowKeyViewLoop (UI/IntakePrefsPage.h): the window computes
//  its loop with the page in place, the page's order is linked between the
//  host's views before and after the page found in that loop (or closed
//  inside the page when there are none), and the window's recalculation is
//  held off while the page is shown. Whether foobar2000 removes the page it
//  no longer shows or only hides it is not known, so the scroll view gives
//  the window's setting back either way (leaving the window, or hidden
//  itself or through a view around it), and joins again when it is shown
//  after a hide (viewDidUnhide, or viewDidMoveToWindow after a move out of a
//  hidden view). In a window on screen a hide also runs viewWillDisappear and
//  viewDidDisappear (fields saved, colour wells let go, the status observer
//  removed) and an unhide viewWillAppear and viewDidAppear (observer and
//  refreshes back), but before the scroll view sees the change, so their
//  joins on an unhide do nothing while it still reads as hidden; the scroll
//  view's own join is the one that counts. Each of these writes one debug
//  line ("prefs: page ...").
//  Every control has an accessibility label.
//
//  Wrapping labels (hints, status values, the Test CLI result, the folder
//  problems, the share link flags, the income note) are card labels
//  (IntakePrefsCardLabel) whose wrap width is set when they are built: the
//  width they are measured at is the width they are drawn at, so no line is
//  cut off. A hint is a sentence, often with paths in it: cut in the middle
//  it loses its point, so only the fields and table cells that hold a bare
//  path truncate in the middle.
//

#import "IntakePreferencesController.h"
#import "IntakePrefsCards.h"
#import "IntakePrefsPage.h"
#import "IntakePrefsSetup.h"

#include "Bridge.h"

#import "../../../../shared/PreferencesCommon.h"
#include "../Integration/ComponentInfo.h"

#include <algorithm>
#include <array>
#include <cmath>
#include <map>
#include <memory>
#include <string>
#include <utility>
#include <vector>

using namespace intake;
using namespace intake::prefs_layout;
using jl::ns;
using Kind = PrefsItem::Kind;

namespace {

// A stored tint (0xRRGGBBAA, sRGB) as a colour for a well.
NSColor *ColourForTint(IntakeRgba rgba) {
    const RgbaUnits u = unpackRgba(rgba);
    return [NSColor colorWithSRGBRed:u.red green:u.green blue:u.blue alpha:u.alpha];
}

// Nothing for a text that has no UTF-8 form.
std::string Typed(NSString *s) {
    return jl::strictStr(s).value_or(std::string());
}

NSControlStateValue StateFor(bool on) {
    return on ? NSControlStateValueOn : NSControlStateValueOff;
}

} // anonymous namespace

// A colour well that shows the shared colour panel's opacity slider while
// one of the page's wells is active, and puts the panel's own setting back
// when the last one deactivates (the panel is shared with foobar2000 and
// other components). The count covers a switch from one well to another:
// the new one activates (exclusive) and the old one deactivates inside it.
// The classic style: the macOS 13 minimal style's popover has no opacity
// control.
static NSInteger g_activeTintWells = 0;
static BOOL g_savedShowsAlpha = NO;

@interface IntakePrefsColorWell : NSColorWell
@end
@implementation IntakePrefsColorWell
- (void)activate:(BOOL)exclusive {
    NSColorPanel *panel = [NSColorPanel sharedColorPanel];
    if (!self.isActive) {
        if (g_activeTintWells == 0) g_savedShowsAlpha = panel.showsAlpha;
        g_activeTintWells++;
    }
    [super activate:exclusive];
    panel.showsAlpha = YES;
}
- (void)deactivate {
    const BOOL wasActive = self.isActive;
    [super deactivate];
    if (!wasActive || g_activeTintWells == 0) return;
    if (--g_activeTintWells == 0) [NSColorPanel sharedColorPanel].showsAlpha = g_savedShowsAlpha;
}
@end

namespace {

// The page's controls, by part: what the model reads and sets.
class PageControls final : public PrefsView {
public:
    struct Part {
        Kind kind = Kind::Note;
        NSButton *checkbox = nil;            // Toggle
        NSTextField *field = nil;            // Path
        NSTextView *box = nil;               // List
        NSPopUpButton *popup = nil;          // Choice
        IntakePrefsDisclosure *disclosure = nil;
        NSTextField *label = nil;            // the hint, note or value

        // Whose help the hint is.
        NSView *control() const {
            NSView *of = checkbox;
            return of ?: field ?: (NSView *)box;
        }
    };
    std::map<PrefsPart, Part> parts;
    std::array<NSColorWell *, kTintSlotCount> wells;
    std::array<NSButton *, kTintSlotCount> noTint;
    IntakePrefsRequirementsSection *requirements = nil;
    IntakePrefsRulesSection *rulesSetup = nil;
    NSButton *testButton = nil;
    NSProgressIndicator *spinner = nil;
    NSTableView *incomeTable = nil;
    std::vector<PrefsIncomeRow> incomeRows;
    __weak NSView *root = nil;
    std::function<bool(NSWindow *, SetupMode, const SetupDefaults &, std::string *)> setupOpener;
    std::function<void()> beeper;

    std::string typed(PrefsPart part) override {
        const Part &p = parts[part];
        return Typed(p.box ? p.box.string : p.field.stringValue);
    }
    std::optional<IntakeRgba> tint(std::size_t slot) override {
        NSColor *srgb = [wells[slot].color colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
        if (srgb == nil) return std::nullopt;
        return packRgba(srgb.redComponent, srgb.greenComponent, srgb.blueComponent, srgb.alphaComponent);
    }
    void finishEditing() override {
        NSWindow *window = root.window;
        NSResponder *responder = window.firstResponder;
        if ([responder isKindOfClass:[NSView class]] && [(NSView *)responder isDescendantOf:root]) {
            [window makeFirstResponder:nil];
        }
    }

    void setTyped(PrefsPart part, const std::string &value) override {
        const Part &p = parts[part];
        if (p.box) p.box.string = ns(value);
        else p.field.stringValue = ns(value);
    }
    void setPrompt(PrefsPart part, const std::string &prompt) override {
        parts[part].field.placeholderString = ns(prompt);
    }
    void setOn(PrefsPart part, bool on) override {
        const Part &p = parts[part];
        if (p.disclosure) p.disclosure.open = on;
        else p.checkbox.state = StateFor(on);
    }
    void setChoice(PrefsPart part, std::size_t index) override {
        [parts[part].popup selectItemAtIndex:static_cast<NSInteger>(index)];
    }
    void setTint(std::size_t slot, IntakeRgba colour) override { wells[slot].color = ColourForTint(colour); }
    void setTintOff(std::size_t slot, bool off) override {
        wells[slot].enabled = !off;
        noTint[slot].state = StateFor(off);
    }
    void closeColourPicker(std::size_t slot) override { [wells[slot] deactivate]; }

    void setWords(PrefsPart part, const PrefsWords &words) override {
        const Part &p = parts[part];
        NSTextField *label = p.label;
        if (words.runs.size() == 1) {
            NSString *shown = ns(words.runs[0].words);
            label.stringValue = words.wholePaths ? IntakePrefsUnbrokenPaths(shown) : shown;
            label.textColor = IntakePrefsToneColour(words.runs[0].tone);
        } else {
            NSMutableAttributedString *all = [[NSMutableAttributedString alloc] init];
            for (const PrefsRun &run : words.runs) {
                [all appendAttributedString:[[NSAttributedString alloc]
                                                initWithString:ns(run.words)
                                                    attributes:@{
                                                        NSFontAttributeName : label.font,
                                                        NSForegroundColorAttributeName : IntakePrefsToneColour(run.tone)
                                                    }]];
            }
            label.attributedStringValue = all;
        }
        NSString *plain = ns(words.all());
        if (p.kind == Kind::Toggle || p.kind == Kind::Path) label.toolTip = plain;
        p.control().accessibilityHelp = plain;
    }
    void setMarks(PrefsPart part, const std::vector<PrefsMark> &marks) override {
        NSTextView *box = parts[part].box;
        NSLayoutManager *layout = box.layoutManager;
        [layout removeTemporaryAttribute:NSBackgroundColorAttributeName
                       forCharacterRange:NSMakeRange(0, box.string.length)];
        const std::string all = Typed(box.string);
        for (const PrefsMark &mark : marks) {
            [layout addTemporaryAttribute:NSBackgroundColorAttributeName
                                    value:[IntakePrefsToneColour(mark.tone) colorWithAlphaComponent:kMarkAlpha]
                        forCharacterRange:jl::utf16Range(all, mark.range)];
        }
    }
    void setRequirements(const RequirementsState &state) override { [requirements show:state]; }
    void setRulesSection(const RulesSection &section) override { [rulesSetup show:section]; }
    void setIncome(const std::vector<PrefsIncomeRow> &rows) override {
        incomeRows = rows;
        [incomeTable reloadData];
    }
    void setTesting(bool on) override {
        testButton.enabled = !on;
        if (on) [spinner startAnimation:nil];
        else [spinner stopAnimation:nil];
    }

    bool openSetup(SetupMode mode, const SetupDefaults &defaults, std::string &why) override {
        return setupOpener(root.window, mode, defaults, &why);
    }
    void reveal(const std::string &path) override {
        [[NSWorkspace sharedWorkspace] activateFileViewerSelectingURLs:@[ [NSURL fileURLWithPath:ns(path)] ]];
    }
    void beep() override { beeper(); }
};

} // anonymous namespace

@interface IntakePreferencesController () <NSTextFieldDelegate, NSTextViewDelegate, NSTableViewDataSource,
                                           NSTableViewDelegate>
@end

@implementation IntakePreferencesController {
    PrefsPageServices _services;
    std::unique_ptr<PageControls> _controls;
    std::unique_ptr<PrefsModel> _model;
    NSMutableArray<NSView *> *_tabOrder;  // while the page is built
    BOOL _observingStatus;
}

- (instancetype)initWithServices:(const PrefsPageServices &)services {
    self = [super initWithNibName:nil bundle:nil];
    if (self) _services = services;
    return self;
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

#pragma mark - Building

- (void)loadView {
    _controls = std::make_unique<PageControls>();
    _controls->setupOpener = _services.openSetup;
    _controls->beeper = _services.beep;
    _model = std::make_unique<PrefsModel>(_services.host, *_controls);
    const PrefsPage &rows = _model->page();

    _tabOrder = [NSMutableArray array];
    NSMutableArray<IntakePrefsCard *> *cards = [NSMutableArray array];
    for (std::size_t i = 0; i < rows.cards.size(); i++) {
        const CGFloat width = i == kIncomeCard ? wideCardWidth(2) : kColumnWidth;
        [cards addObject:[self cardFor:rows.cards[i] width:width]];
    }
    IntakePrefsPageView *page = [[IntakePrefsPageView alloc] initWithTitle:ns(rows.title)
                                                                     intro:ns(rows.intro)
                                                                     cards:cards
                                                                infoTarget:self
                                                                infoAction:@selector(showComponentInfo:)];
    page.infoButton.accessibilityLabel = @(kPrefsInfoLabel);
    // Fills the host's area; fits the page's columns whenever the host or
    // the window sets its frame.
    self.view = [[IntakePrefsScrollView alloc] initWithPage:page];
    _controls->root = self.view;
    // The info button first and the income table last, where
    // joinWindowKeyViewLoop joins the host's loop. Built once; a column
    // switch moves the cards and leaves this alone.
    [_tabOrder insertObject:page.infoButton atIndex:0];
    [page chainKeyViews:_tabOrder];
    _tabOrder = nil;
}

- (IntakePrefsCard *)cardFor:(const PrefsCard &)rows width:(CGFloat)width {
    IntakePrefsCard *card = [[IntakePrefsCard alloc] initWithWidth:width];
    [card addTitle:ns(rows.title)];
    // The names of a card's values are as wide as the widest, and so are
    // those of its colours.
    CGFloat nameWidth = 0;
    for (const PrefsItem &item : rows.items) {
        if (item.kind != Kind::Value && item.kind != Kind::Tint) continue;
        NSTextField *name = [IntakePrefsCard smallLabel:ns(item.row.label)];
        if (item.kind == Kind::Tint) name.font = [NSFont systemFontOfSize:kLabelFontSize];
        nameWidth = std::max(nameWidth, std::ceil(name.intrinsicContentSize.width));
    }
    BOOL inside = NO;
    for (const PrefsItem &item : rows.items) {
        if (inside && !item.inside) [card endDisclosure];
        inside = item.inside;
        [self add:item to:card nameWidth:nameWidth];
        if (item.gap > 0) [card addGap:item.gap];
    }
    if (inside) [card endDisclosure];
    return card;
}

- (void)add:(const PrefsItem &)item to:(IntakePrefsCard *)card nameWidth:(CGFloat)nameWidth {
    PageControls::Part part;
    part.kind = item.kind;
    NSString *label = ns(item.row.label), *name = ns(item.row.spokenName), *hint = ns(item.row.help);
    switch (item.kind) {
        case Kind::Subsection: [card addSubsection:label]; return;
        case Kind::Toggle:
            part.checkbox = [card addCheckbox:label hint:hint target:self action:@selector(toggled:)];
            part.checkbox.tag = static_cast<NSInteger>(item.part);
            part.checkbox.accessibilityLabel = name;
            part.label = card.stack.arrangedSubviews.lastObject;
            [_tabOrder addObject:part.checkbox];
            break;
        case Kind::Requirements:
            _controls->requirements = [[IntakePrefsRequirementsSection alloc] initInCard:card
                                                                                  target:self
                                                                                  action:@selector(buttonPressed:)];
            _controls->requirements.button.tag = static_cast<NSInteger>(item.part);
            [_tabOrder addObject:_controls->requirements.button];
            break;
        case Kind::Disclosure:
            part.disclosure = [card addDisclosure:label open:NO];
            [_tabOrder addObject:part.disclosure.button];
            break;
        case Kind::Path: {
            part.field = [self fieldFor:item];
            NSButton *browse = [self buttonFor:item.buttons[0] action:@selector(browse:)];
            [card addHeading:label trailingView:browse];
            [card addView:part.field indent:0 fullWidth:YES gap:kFieldGap];
            part.label = [card addHint:hint];
            [_tabOrder addObjectsFromArray:@[ part.field, browse ]];
            break;
        }
        case Kind::RulesSetup:
            _controls->rulesSetup = [[IntakePrefsRulesSection alloc] initInCard:card
                                                                         target:self
                                                                         action:@selector(buttonPressed:)];
            _controls->rulesSetup.button.tag = static_cast<NSInteger>(item.part);
            [_tabOrder addObject:_controls->rulesSetup.button];
            break;
        case Kind::Value:
            part.label = [card addValueRow:label labelWidth:nameWidth];
            part.label.accessibilityLabel = name;
            break;
        case Kind::Buttons: [self addButtons:item to:card]; break;
        case Kind::Note: {
            IntakePrefsCardLabel *note = [card addHint:hint];
            if (item.result) {
                // Hidden, it leaves no empty line under the buttons (the card
                // is measured again when it shows).
                note.selectable = YES;
                note.hidesWhenEmpty = YES;
                note.accessibilityLabel = name;
            }
            part.label = note;
            break;
        }
        case Kind::List: {
            NSScrollView *scroll = [self pathListWithLabel:name];
            part.box = scroll.documentView;
            [card addView:scroll indent:0 fullWidth:YES gap:kFieldGap];
            part.label = [card addHint:hint];
            [_tabOrder addObject:part.box];
            break;
        }
        case Kind::Tint: [self addTint:item to:card nameWidth:nameWidth]; return;
        case Kind::Choice:
            [card addHeading:label];
            part.popup = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:NO];
            for (const auto &choice : item.row.choices) [part.popup addItemWithTitle:ns(choice.second)];
            part.popup.target = self;
            part.popup.action = @selector(choicePicked:);
            part.popup.tag = static_cast<NSInteger>(item.part);
            part.popup.accessibilityLabel = name;
            [card addView:part.popup indent:0 fullWidth:YES gap:kFieldGap];
            part.label = [card addHint:hint];
            [_tabOrder addObject:part.popup];
            break;
        case Kind::Table: {
            NSScrollView *scroll = [self incomeTableWithLabel:name];
            [card addView:scroll indent:0 fullWidth:YES gap:kFieldGap];
            [_tabOrder addObject:_controls->incomeTable];
            break;
        }
    }
    if (item.part != PrefsPart::None) _controls->parts[item.part] = part;
}

- (NSButton *)buttonFor:(const PrefsButton &)row action:(SEL)action {
    NSButton *button = [NSButton buttonWithTitle:ns(row.title) target:self action:action];
    button.tag = static_cast<NSInteger>(row.part);
    button.accessibilityLabel = ns(row.label);
    return button;
}

- (NSTextField *)fieldFor:(const PrefsItem &)item {
    NSTextField *field = [[NSTextField alloc] initWithFrame:NSZeroRect];
    field.placeholderString = ns(item.row.prompt);
    field.delegate = self;
    field.tag = static_cast<NSInteger>(item.part);
    field.lineBreakMode = NSLineBreakByTruncatingMiddle;
    field.usesSingleLineMode = YES;
    field.accessibilityLabel = ns(item.row.spokenName);
    return field;
}

- (void)addButtons:(const PrefsItem &)item to:(IntakePrefsCard *)card {
    NSMutableArray<NSView *> *views = [NSMutableArray array];
    for (const PrefsButton &row : item.buttons) {
        NSButton *button = [self buttonFor:row action:@selector(buttonPressed:)];
        if (row.part == PrefsPart::TestCli) _controls->testButton = button;
        [views addObject:button];
        [_tabOrder addObject:button];
    }
    if (item.spinner) {
        NSProgressIndicator *spinner = [[NSProgressIndicator alloc] init];
        spinner.style = NSProgressIndicatorStyleSpinning;
        spinner.controlSize = NSControlSizeSmall;
        spinner.displayedWhenStopped = NO;
        spinner.accessibilityLabel = @(kPrefsBusyLabel);
        _controls->spinner = spinner;
        [views addObject:spinner];
    }
    [card addRowWithLeading:item.atEnd ? @[] : views
                   trailing:item.atEnd ? views : @[]
                  alignment:NSLayoutAttributeCenterY];
}

// A name, a well, No tint.
- (void)addTint:(const PrefsItem &)item to:(IntakePrefsCard *)card nameWidth:(CGFloat)nameWidth {
    NSTextField *name = [NSTextField labelWithString:ns(item.row.label)];
    name.font = [NSFont systemFontOfSize:kLabelFontSize];
    name.lineBreakMode = NSLineBreakByTruncatingTail;
    name.translatesAutoresizingMaskIntoConstraints = NO;
    [name.widthAnchor constraintEqualToConstant:nameWidth].active = YES;
    IntakePrefsColorWell *well =
        [[IntakePrefsColorWell alloc] initWithFrame:NSMakeRect(0, 0, kColourWellWidth, kColourWellHeight)];
    well.target = self;
    well.action = @selector(tintPicked:);
    well.tag = static_cast<NSInteger>(item.slot);
    well.accessibilityLabel = ns(item.row.spokenName);
    well.translatesAutoresizingMaskIntoConstraints = NO;
    [well.widthAnchor constraintEqualToConstant:kColourWellWidth].active = YES;
    [well.heightAnchor constraintEqualToConstant:kColourWellHeight].active = YES;
    NSButton *off = [NSButton checkboxWithTitle:ns(item.buttons[0].title)
                                         target:self
                                         action:@selector(tintSwitchedOff:)];
    off.font = [NSFont systemFontOfSize:kLabelFontSize];
    off.tag = static_cast<NSInteger>(item.slot);
    off.accessibilityLabel = ns(item.buttons[0].label);
    [card addRowWithLeading:@[ name, well, off ] trailing:@[] alignment:NSLayoutAttributeCenterY];
    _controls->wells[item.slot] = well;
    _controls->noTint[item.slot] = off;
    [_tabOrder addObjectsFromArray:@[ well, off ]];
}

// A multi-line path list (watched folders, share links); the text view is
// the scroll view's documentView. The card sets its width.
- (NSScrollView *)pathListWithLabel:(NSString *)label {
    NSScrollView *scroll =
        [[NSScrollView alloc] initWithFrame:NSMakeRect(0, 0, kInnerWidth, kPathListHeight)];
    scroll.borderType = NSBezelBorder;
    scroll.hasVerticalScroller = YES;
    scroll.autohidesScrollers = YES;
    const NSSize size = scroll.contentSize;

    NSTextView *textView = [[NSTextView alloc] initWithFrame:NSMakeRect(0, 0, size.width, size.height)];
    textView.minSize = NSMakeSize(0, size.height);
    textView.maxSize = NSMakeSize(CGFLOAT_MAX, CGFLOAT_MAX);
    textView.verticallyResizable = YES;
    textView.horizontallyResizable = NO;
    textView.autoresizingMask = NSViewWidthSizable;
    textView.textContainer.containerSize = NSMakeSize(size.width, CGFLOAT_MAX);
    textView.textContainer.widthTracksTextView = YES;
    textView.textContainerInset = NSMakeSize(2, 3);
    textView.richText = NO;
    textView.importsGraphics = NO;
    textView.allowsUndo = YES;
    textView.font = [NSFont systemFontOfSize:kHintFontSize];
    textView.textColor = [NSColor textColor];
    // Paths: no substitutions or corrections.
    textView.automaticQuoteSubstitutionEnabled = NO;
    textView.automaticDashSubstitutionEnabled = NO;
    textView.automaticTextReplacementEnabled = NO;
    textView.automaticSpellingCorrectionEnabled = NO;
    textView.continuousSpellCheckingEnabled = NO;
    textView.grammarCheckingEnabled = NO;
    textView.smartInsertDeleteEnabled = NO;
    textView.automaticLinkDetectionEnabled = NO;
    textView.delegate = self;
    textView.accessibilityLabel = label;
    scroll.documentView = textView;

    scroll.translatesAutoresizingMaskIntoConstraints = NO;
    [scroll.heightAnchor constraintEqualToConstant:kPathListHeight].active = YES;
    return scroll;
}

// The income folders table in its scroll view; the card sets its width (592
// at 2 and 3 columns, 274 at 1). The last column (Folder) takes what the
// others leave; when they need more, the table scrolls sideways.
- (NSScrollView *)incomeTableWithLabel:(NSString *)label {
    NSTableView *table = [[NSTableView alloc] initWithFrame:NSZeroRect];
    table.dataSource = self;
    table.delegate = self;
    table.rowHeight = kIncomeRowHeight;
    table.style = NSTableViewStylePlain;
    table.usesAlternatingRowBackgroundColors = YES;
    table.allowsEmptySelection = YES;
    table.columnAutoresizingStyle = NSTableViewLastColumnOnlyAutoresizingStyle;
    table.accessibilityLabel = label;
    for (const PrefsColumn &spec : kIncomeColumns) {
        NSTableColumn *column = [[NSTableColumn alloc] initWithIdentifier:@(spec.id)];
        column.title = @(spec.title);
        column.width = spec.width;
        column.minWidth = kIncomeColumnMinWidth;
        column.editable = NO;
        [table addTableColumn:column];
    }
    _controls->incomeTable = table;

    NSScrollView *scroll =
        [[NSScrollView alloc] initWithFrame:NSMakeRect(0, 0, kInnerWidth, kIncomeTableHeight)];
    scroll.documentView = table;
    scroll.hasVerticalScroller = YES;
    scroll.hasHorizontalScroller = YES;
    scroll.autohidesScrollers = YES;
    scroll.borderType = NSBezelBorder;
    scroll.translatesAutoresizingMaskIntoConstraints = NO;
    [scroll.heightAnchor constraintEqualToConstant:kIncomeTableHeight].active = YES;
    return scroll;
}

#pragma mark - Lifecycle

- (void)viewDidLoad {
    [super viewDidLoad];
    // The setup sheet's changes; the page's own posts have another object.
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(settingsWritten:)
                                                 name:_services.settingsChangedName
                                               object:_services.setupFlow];
    _model->load();
}

- (void)viewWillAppear {
    [super viewWillAppear];
    if (!_observingStatus) {
        [[NSNotificationCenter defaultCenter] addObserver:self
                                                 selector:@selector(statusChanged:)
                                                     name:_services.statusChangedName
                                                   object:nil];
        _observingStatus = YES;
    }
    [self joinWindowKeyViewLoop];
    _model->willAppear();
}

// Again after the window's first-show recalculation, which runs between
// viewWillAppear and viewDidAppear (when the host shows the page in a window
// already on screen, viewDidAppear comes a run loop pass later).
- (void)viewDidAppear {
    [super viewDidAppear];
    [self joinWindowKeyViewLoop];
}

// The page's order in the window's key view loop, kept there while the page
// is shown (see the Keyboard paragraph at the top): Tab leaves after the
// income table and Shift-Tab before the info button when the host's loop
// goes on around the page, else the loop stays closed inside it. Nothing
// while the page is hidden (the scroll view joins when it is shown again).
- (void)joinWindowKeyViewLoop {
    [(IntakePrefsScrollView *)self.view joinWindowKeyViewLoop];
}

- (void)viewWillDisappear {
    // An edit in progress is kept: the page may go away without the field
    // ending its editing first.
    _model->save();
    // The colour panel must not keep editing a well that is going away.
    for (NSColorWell *well : _controls->wells) [well deactivate];
    [super viewWillDisappear];
}

- (void)viewDidDisappear {
    [super viewDidDisappear];
    _model->didDisappear();
    if (_observingStatus) {
        [[NSNotificationCenter defaultCenter] removeObserver:self name:_services.statusChangedName object:nil];
        _observingStatus = NO;
    }
}

- (void)settingsWritten:(NSNotification *)notification {
    _model->settingsWrittenBySetup();
}

- (void)statusChanged:(NSNotification *)notification {
    _model->statusChanged();
}

#pragma mark - Text editing

- (void)controlTextDidEndEditing:(NSNotification *)notification {
    _model->editingEnded(static_cast<PrefsPart>([(NSTextField *)notification.object tag]));
}

- (PrefsPart)listOf:(id)textView {
    for (const auto &[part, controls] : _controls->parts) {
        if (controls.box != nil && controls.box == textView) return part;
    }
    return PrefsPart::None;
}

- (void)textDidChange:(NSNotification *)notification {
    _model->listEdited([self listOf:notification.object]);
}

- (void)textDidEndEditing:(NSNotification *)notification {
    const PrefsPart part = [self listOf:notification.object];
    if (part != PrefsPart::None) _model->editingEnded(part);
}

// Tab and Shift-Tab move through the form instead of inserting a tab.
- (BOOL)textView:(NSTextView *)textView doCommandBySelector:(SEL)selector {
    if (selector == @selector(insertTab:)) {
        [textView.window selectNextKeyView:nil];
        return YES;
    }
    if (selector == @selector(insertBacktab:)) {
        [textView.window selectPreviousKeyView:nil];
        return YES;
    }
    return NO;
}

#pragma mark - Actions

- (void)toggled:(NSButton *)sender {
    _model->switched(static_cast<PrefsPart>(sender.tag), sender.state == NSControlStateValueOn);
}

- (void)choicePicked:(NSPopUpButton *)sender {
    if (sender.indexOfSelectedItem < 0) return;
    _model->picked(static_cast<PrefsPart>(sender.tag), static_cast<std::size_t>(sender.indexOfSelectedItem));
}

- (void)buttonPressed:(NSButton *)sender {
    _model->pressed(static_cast<PrefsPart>(sender.tag));
}

- (void)tintPicked:(NSColorWell *)sender {
    _model->tintPicked(static_cast<std::size_t>(sender.tag));
}

- (void)tintSwitchedOff:(NSButton *)sender {
    _model->tintSwitchedOff(static_cast<std::size_t>(sender.tag), sender.state == NSControlStateValueOn);
}

- (void)browse:(NSButton *)sender {
    const PrefsPart part = static_cast<PrefsPart>(sender.tag);
    const PrefsChooser chooser = _model->chooser(part);
    NSOpenPanel *panel = [NSOpenPanel openPanel];
    panel.canChooseFiles = !chooser.folder;
    panel.canChooseDirectories = chooser.folder;
    if (chooser.folder) panel.canCreateDirectories = NO;
    panel.message = ns(chooser.message);
    panel.directoryURL = chooser.start.empty() ? nil : [NSURL fileURLWithPath:ns(chooser.start) isDirectory:YES];
    panel.allowsMultipleSelection = NO;
    panel.showsHiddenFiles = YES;
    __weak IntakePreferencesController *weakSelf = self;
    void (^done)(NSModalResponse) = ^(NSModalResponse result) {
        IntakePreferencesController *strongSelf = weakSelf;
        if (strongSelf == nil || result != NSModalResponseOK || panel.URL == nil) return;
        strongSelf->_model->chosen(part, Typed(panel.URL.path));
    };
    NSWindow *window = self.view.window;
    if (window) {
        [panel beginSheetModalForWindow:window completionHandler:done];
    } else {
        done([panel runModal]);
    }
}

- (void)showComponentInfo:(NSButton *)sender {
    JLShowComponentInfo(sender, @[
        @[ @"Component", @JL_COMPONENT_FILE ],
        @[ @"Version", @JL_COMPONENT_VERSION ],
        @[ @"Layout element", @JL_LAYOUT_ELEMENT_NOTE ],
        @[ @"Preferences", @JL_PREFERENCES_PATH ],
    ]);
}

#pragma mark - Income table

- (NSInteger)numberOfRowsInTableView:(NSTableView *)tableView {
    return static_cast<NSInteger>(_controls->incomeRows.size());
}

- (NSView *)tableView:(NSTableView *)tableView viewForTableColumn:(NSTableColumn *)column row:(NSInteger)index {
    NSTextField *cell = [tableView makeViewWithIdentifier:column.identifier owner:self];
    if (cell == nil) {
        cell = [NSTextField labelWithString:@""];
        cell.identifier = column.identifier;
        cell.font = [NSFont systemFontOfSize:kHintFontSize];
        cell.lineBreakMode = NSLineBreakByTruncatingMiddle;
    }
    if (index < 0 || static_cast<std::size_t>(index) >= _controls->incomeRows.size()) return cell;
    const PrefsIncomeRow &row = _controls->incomeRows[static_cast<std::size_t>(index)];
    if ([column.identifier isEqualToString:@"name"]) {
        cell.stringValue = ns(row.name);
        cell.textColor = IntakePrefsToneColour(PrefsTone::Plain);
    } else if ([column.identifier isEqualToString:@"path"]) {
        cell.stringValue = ns(row.path);
        cell.toolTip = cell.stringValue;
        cell.textColor = IntakePrefsToneColour(row.pathTone);
    } else {
        cell.stringValue = ns(row.state);
        cell.textColor = IntakePrefsToneColour(row.stateTone);
    }
    return cell;
}

@end
