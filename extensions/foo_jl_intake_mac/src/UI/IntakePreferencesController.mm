//
//  IntakePreferencesController.mm
//  foo_jl_intake
//
//  The Tools > Intake preferences page (PLAN.md B5, 3.9; doc 04 v1.2
//  "Preferences page"). Programmatic AppKit in the suite's card design (the
//  one SimPlaylist's and Waveform Seekbar's pages use): rounded cards 302 pt
//  wide in 1 to 3 columns, as many as the pane's width allows, each setting's
//  name above its field; semantic colours only (dark mode), no glass in form
//  content. The cards come from UI/IntakePrefsCards.h; UI/IntakePrefsPage.h
//  places them, switches the columns and re-measures them when a text
//  changes; Core/IntakePrefsLayout.h says where each card goes.
//
//  Cards (1-8, the order of Core/IntakePrefsLayout.h's Card):
//   1. Command-line tool: "Use the bundled CLI" (use_bundled_cli, default
//      off; the CLI's version and whether it runs under it), the
//      Requirements section (doc 04 "Card 1 Requirements section": `doctor`
//      through serviceDoctor while a CLI is in use and lists it, when the
//      page appears, when the CLI in use changes, and on Check Again; the
//      line and the missing programs, UI/IntakePrefsSetup.h), then, behind
//      the disclosure "Use another CLI (advanced)" (open at first when one
//      of its fields is filled), CLI path (a .ts path runs through bun) and
//      bun path (empty: auto-detected, the result as the placeholder), each
//      a heading with Browse… at its right, the field, the path check line.
//   2. Rules: the rules folder (empty: the CLI's own configuration), same
//      shape. The path checks stat files, so they run on a private
//      background queue and never on the main thread. Under it the setup
//      section (doc 04 "Card 2 states", rulesCardState): from the loader's
//      status, the saved settings, setupFlowBusy() and two lstats on the
//      saved rules_dir made on the same queue (<rules_dir>/income.yaml while
//      no CLI is chosen; genre-map.yaml and label-map.yaml), run again on
//      every status change and after every settings change. Set Up… saves
//      the fields first, then opens the setup sheet (setupFlowOpen, Full,
//      the state's folder); Build Maps… opens it in MapsOnly; Show in
//      Finder reveals the state's path. When the flow changed the settings
//      (its notification object), the page reads its fields again, at once
//      or when it is shown next (IntakePrefsSettingsWatch).
//   3. Status: state, CLI version, roots ("Releases") and last error from
//      the loader (statusDisplay), refreshed on
//      IntakeStatusDidChangeNotification while the page is visible (no
//      timer); Test CLI (`version --json`, built and run on a background
//      queue) and Reload now (serviceReload; "Reload finished." when the load
//      serving the click has ended, not on the first status change).
//   4. Watched folders: one absolute path per line; problem lines are
//      highlighted in place and listed under the field (lexical checks
//      only, no filesystem access: these folders are usually on a share).
//   5. Share links (B11): local symlinks to the music share (the plorg
//      shadow link), one absolute path per line. Every line gets a flag
//      under the field, after the hint: where the link points
//      ("→ <target> (share <name>)" / "(not on a share)") or why it is not
//      used ("not a symlink", "missing", "on a network volume: ignored",
//      ...), with the unused lines highlighted. The links are read on the
//      check queue with the same rules as the loader (readShareLink: the
//      mount table first, lstat/readlink only on local paths, never inside a
//      network mount; summarizeShareLink), when the page loads or appears
//      and after every edit.
//   6. Row colours (B10): one NSColorWell per tint_* key (New, Needs
//      review, Proposed, Approved / placing, Placed, Rejected), a "No tint"
//      checkbox beside each (stores 0) and Reset colours (removes the six
//      keys, so the defaults apply). A well's colour is converted to sRGB
//      (a colour that cannot be converted keeps the stored value) and packed
//      to 0xRRGGBBAA (IntakeTint packRgba); while a well is active the shared
//      colour panel shows its opacity slider (IntakePrefsColorWell). Changes
//      while the panel is dragged are written 0.25 s after the last one, so
//      the rows are rebuilt once, not per mouse move.
//   7. Behaviour. Confirmations (B6, B10): "Ask before Delete local copy"
//      (confirm_gc) and "Ask before Reject" (confirm_reject), both default
//      on, with the note that Execute always asks. The menu titles' ellipsis
//      follows them at the next menu (serviceActionInfo), no restart.
//      Logging: the log level.
//   8. Income folders, the wide card under the columns: "Scan income folders
//      automatically" (auto_scan, B12, default on; applied at once,
//      IntakeAutoScanDriver), then the folders, read-only (incomeDisplay):
//      `intake income` when the CLI offers it (a failed call is named, never
//      shown as an empty list), otherwise the folders holding the loaded
//      roots; the note under them wraps, so a long CLI error stays inside.
//
//  Applying changes: a text field is written to configStore when editing
//  ends (Return, Tab, focus loss, and when the page goes away), the popup
//  and the checkboxes at once, a colour well 0.25 s after its last change
//  (or when the page goes away); then IntakeSettingsDidChangeNotification
//  is posted and IntakeService applies it without a restart.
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
//  path truncate in the middle. The bun hint's fixed path list keeps each
//  path on one line (IntakePrefsUnbrokenPaths; its tooltip and the field's
//  accessibility help are the plain text). The Test CLI result is hidden
//  while it is empty.
//

#import "IntakePreferencesController.h"
#import "IntakePrefsCards.h"
#import "IntakePrefsPage.h"
#import "IntakePrefsSetup.h"

#include "../Integration/IntakeConfig.h"
#include "../Integration/IntakeMounts.h"
#include "../Integration/IntakeService.h"
#include "../Integration/IntakeSetupFlow.h"

#include "../Core/IntakeCommandArgs.h"
#include "../Core/IntakeEnvironment.h"
#include "../Core/IntakeLinkReader.h"
#include "intake/IntakeLoadPolicy.h"
#include "intake/IntakeMountAliases.h"
#include "intake/IntakeLog.h"
#include "../Core/IntakePathChecks.h"
#include "intake/IntakeSettingsParse.h"
#include "../Core/IntakeSetupModel.h"
#include "../Core/IntakeSetupState.h"
#include "intake/IntakeTint.h"
#include "intake/IntakeWatchSet.h"

#import "../../../../shared/PreferencesCommon.h"
#include "../Integration/ComponentInfo.h"

#include <sys/stat.h>

#include <algorithm>
#include <cmath>
#include <string>
#include <vector>

using namespace intake;

namespace {

constexpr size_t kMaxListedProblems = 6;
constexpr CGFloat kPathListHeight = 78;    // the watched folders and share links boxes
constexpr CGFloat kIncomeTableHeight = 112;
constexpr CGFloat kFieldGap = 4;           // under a field, a box or a pop-up, above its hint
constexpr CGFloat kButtonsGap = 4;         // more above a row of buttons
// A colour well's change is written this long after the last one.
constexpr NSTimeInterval kTintWriteDelay = 0.25;

// A stored tint (0xRRGGBBAA, sRGB) as a colour for a well.
NSColor *ColourForTint(IntakeRgba rgba) {
    const RgbaUnits u = unpackRgba(rgba);
    return [NSColor colorWithSRGBRed:u.red green:u.green blue:u.blue alpha:u.alpha];
}

NSString *NSStr(const std::string &s) {
    NSString *out = [[NSString alloc] initWithBytes:s.data() length:s.size() encoding:NSUTF8StringEncoding];
    return out ?: @"";
}

std::string StdStr(NSString *s) {
    const char *c = s.UTF8String;
    return c ? std::string(c) : std::string();
}

NSString *Trimmed(NSString *s) {
    return [s stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
}

// A hint's colour when it says nothing is wrong (the card design's hint).
NSColor *HintColor() {
    return [NSColor secondaryLabelColor];
}

NSColor *ToneColor(StatusTone tone) {
    switch (tone) {
        case StatusTone::Good: return [NSColor systemGreenColor];
        case StatusTone::Warning: return [NSColor systemOrangeColor];
        case StatusTone::Error: return [NSColor systemRedColor];
        case StatusTone::Neutral: break;
    }
    return [NSColor secondaryLabelColor];
}

// The results of the path checks (background queue).
struct PathHints {
    PathCheck cli = PathCheck::Empty;
    bool script = false;
    PathCheck bun = PathCheck::Empty;
    std::string autoBun;  // findBun over the default directories; "" when none
    PathCheck rules = PathCheck::Empty;
    bool bundled = false;  // the component's own CLI is there
};

// The lstats card 2's setup section needs (background queue), on the saved
// rules_dir: income.yaml while no CLI is chosen, and both maps. Any entry
// counts, a symlink too.
struct SetupProbes {
    std::string rulesDir;  // what they were made for
    bool bundledPresent = true;
    FileProbe rulesFound = FileProbe::Unknown;
    MapsPresence maps;
};

bool EntryExists(const std::string &path) {
    struct stat st;
    return lstat(path.c_str(), &st) == 0;
}

SetupProbes ComputeSetupProbes(const std::string &rulesDir, bool cliChosen, const std::string &bundledCli) {
    SetupProbes p;
    p.rulesDir = rulesDir;
    p.bundledPresent = isReadableFile(bundledCli);
    if (rulesDir.empty()) return p;
    if (!cliChosen) p.rulesFound = EntryExists(rulesDir + "/income.yaml") ? FileProbe::Present : FileProbe::Missing;
    p.maps.genre = EntryExists(rulesDir + "/genre-map.yaml");
    p.maps.label = EntryExists(rulesDir + "/label-map.yaml");
    p.maps.known = true;
    return p;
}

PathHints ComputePathHints(const std::string &cli, const std::string &bun, const std::string &rules,
                           const std::string &bundledCli, const std::vector<std::string> &environment) {
    PathHints h;
    h.bundled = isReadableFile(bundledCli);
    h.script = isScriptCliPath(cli);
    h.cli = cli.empty() ? PathCheck::Empty : checkCliPath(cli);
    h.bun = bun.empty() ? PathCheck::Empty : checkExecutable(bun);
    h.autoBun = findBun(defaultBunSearchDirs(environment), cliFilesOnDisk());
    h.rules = rules.empty() ? PathCheck::Empty : checkDirectory(rules);
    return h;
}

// Line ranges of `text`, split exactly like parseFolderLines ("\r\n", "\n"
// and a lone "\r" each end a line), so FolderLine::line indexes them.
NSArray<NSValue *> *LineRanges(NSString *text) {
    NSMutableArray<NSValue *> *out = [NSMutableArray array];
    const NSUInteger length = text.length;
    NSUInteger start = 0;
    NSUInteger i = 0;
    while (i < length) {
        const unichar c = [text characterAtIndex:i];
        if (c == '\n' || c == '\r') {
            [out addObject:[NSValue valueWithRange:NSMakeRange(start, i - start)]];
            if (c == '\r' && i + 1 < length && [text characterAtIndex:i + 1] == '\n') i++;
            i++;
            start = i;
        } else {
            i++;
        }
    }
    [out addObject:[NSValue valueWithRange:NSMakeRange(start, length - start)]];
    return out;
}

// B11: the line under the share links field before the flags. A flag can
// only say what the link is: whether foobar2000's items spell it the same
// way, letter case included, is not checked here, hence the second sentence.
NSString *const kShareLinksHint = @"Symlinks to the music share, one per line. Spell each link as foobar2000's items "
                                  @"do, letter case included. Their rows match the share's releases while the link "
                                  @"points at a mounted share.";

// One share links line and its flag (B11).
struct ShareLinkFlag {
    size_t line = 0;   // FolderLine::line
    std::string text;  // the line as typed, trimmed
    std::string flag;
    // Neutral: the loader uses the link; Warning: it does not (or the line
    // repeats an earlier one); Error: not a usable path.
    StatusTone tone = StatusTone::Neutral;
};

// Check queue only: reads the links (readShareLink: lstat/readlink on local
// paths only, decided from the mount table first) and says what the
// loader's table makes of each (summarizeShareLink).
std::vector<ShareLinkFlag> ComputeShareLinkFlags(const std::string &text) {
    std::vector<ShareLinkFlag> out;
    const std::vector<FolderLine> lines = parseFolderLines(text);
    if (lines.empty()) return out;
    const std::vector<MountEntry> mounts = readMountTable();
    const LinkReader reader = &posixLinkReader;
    for (const FolderLine &line : lines) {
        ShareLinkFlag f;
        f.line = line.line;
        f.text = line.text;
        switch (line.problem) {
            case FolderLineProblem::NotAbsolute:
                f.flag = folderLineProblemText(line.problem);
                f.tone = StatusTone::Error;
                break;
            case FolderLineProblem::Root:
                // parseShareLinks drops it (every path lies under "/").
                f.flag = "the root folder (ignored)";
                f.tone = StatusTone::Error;
                break;
            case FolderLineProblem::Duplicate:
                f.flag = folderLineProblemText(line.problem);
                f.tone = StatusTone::Warning;
                break;
            case FolderLineProblem::None: {
                const ShareLinkSummary summary = summarizeShareLink(readShareLink(line.text, mounts, reader), mounts);
                f.flag = summary.text;
                f.tone = summary.used ? StatusTone::Neutral : StatusTone::Warning;
                break;
            }
        }
        out.push_back(std::move(f));
    }
    return out;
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

@interface IntakePreferencesController () <NSTextFieldDelegate, NSTextViewDelegate, NSTableViewDataSource,
                                           NSTableViewDelegate>
@property (nonatomic, strong) IntakePrefsPageView *page;
@property (nonatomic, strong) NSButton *infoButton;

@property (nonatomic, strong) NSButton *bundledCheckbox;
@property (nonatomic, strong) NSTextField *bundledHint;
@property (nonatomic, strong) IntakePrefsDisclosure *ownCli;
@property (nonatomic, strong) NSTextField *cliField;
@property (nonatomic, strong) NSButton *cliBrowseButton;
@property (nonatomic, strong) NSTextField *cliHint;
@property (nonatomic, strong) NSTextField *bunField;
@property (nonatomic, strong) NSButton *bunBrowseButton;
@property (nonatomic, strong) NSTextField *bunHint;
@property (nonatomic, strong) NSTextField *rulesField;
@property (nonatomic, strong) NSButton *rulesBrowseButton;
@property (nonatomic, strong) NSTextField *rulesHint;

@property (nonatomic, strong) NSTextView *foldersTextView;
@property (nonatomic, strong) NSTextField *foldersHint;

@property (nonatomic, strong) NSTextView *shareLinksTextView;  // B11
@property (nonatomic, strong) NSTextField *shareLinksHint;

@property (nonatomic, copy) NSArray<NSColorWell *> *tintWells;     // in kTintSlots order
@property (nonatomic, copy) NSArray<NSButton *> *tintOffCheckboxes; // in kTintSlots order
@property (nonatomic, strong) NSButton *resetColoursButton;

@property (nonatomic, strong) NSButton *confirmGcCheckbox;
@property (nonatomic, strong) NSButton *confirmRejectCheckbox;

@property (nonatomic, strong) NSPopUpButton *logLevelPopup;

@property (nonatomic, strong) NSTextField *stateValue;
@property (nonatomic, strong) NSTextField *cliVersionValue;
@property (nonatomic, strong) NSTextField *rootsValue;
@property (nonatomic, strong) NSTextField *errorValue;
@property (nonatomic, strong) NSButton *testButton;
@property (nonatomic, strong) NSButton *reloadButton;
@property (nonatomic, strong) NSProgressIndicator *testSpinner;
@property (nonatomic, strong) NSTextField *actionResult;

@property (nonatomic, strong) NSButton *autoScanCheckbox;  // B12
@property (nonatomic, strong) NSTableView *incomeTable;
@property (nonatomic, strong) NSTextField *incomeNote;
@property (nonatomic, copy) NSArray<NSArray<NSString *> *> *incomeRows;  // name, path, state
@property (nonatomic, copy) NSIndexSet *missingIncomeRows;

// The values last written (or read), to write and notify only on change.
@property (nonatomic, copy) NSString *savedCli;
@property (nonatomic, copy) NSString *savedBun;
@property (nonatomic, copy) NSString *savedRules;
@property (nonatomic, copy) NSString *savedFolders;
@property (nonatomic, copy) NSString *savedShareLinks;

// Setup (doc 04 "Setup"): card 1's Requirements, card 2's setup section.
@property (nonatomic, strong) IntakePrefsRequirementsSection *requirements;
@property (nonatomic, strong) IntakePrefsRulesSection *rulesSetup;
@property (nonatomic, strong) IntakePrefsSettingsWatch *flowWatch;
@property (nonatomic, assign) NSUInteger probeGeneration;
@property (nonatomic, assign) NSUInteger doctorGeneration;
// The CLI the last doctor ran for; nil: run at the next refresh.
@property (nonatomic, copy, nullable) NSString *doctorKey;
@property (nonatomic, assign) BOOL shownBefore;  // viewWillAppear has run once

@property (nonatomic, assign) BOOL observingStatus;
@property (nonatomic, assign) NSUInteger reloadToken;  // the latest Reload now click
@property (nonatomic, assign) NSUInteger hintGeneration;
@property (nonatomic, assign) NSUInteger linkFlagGeneration;  // the latest share link check
@end

@implementation IntakePreferencesController {
    dispatch_queue_t _checkQueue;  // path checks (stat) and share link reads, off the main thread
    IntakePalette _savedTints;     // the tint_* values last written (or read)
    IntakePalette _pendingTints;   // well colours not written yet
    uint32_t _pendingTintMask;     // bit i: kTintSlots[i] is pending
    SetupProbes _probes;           // the last lstats for card 2
    BOOL _probesKnown;
}

- (instancetype)init {
    self = [super initWithNibName:nil bundle:nil];
    if (self) {
        _checkQueue = dispatch_queue_create("com.foobar2000.intake.prefs-checks", DISPATCH_QUEUE_SERIAL);
        _incomeRows = @[];
        _missingIncomeRows = [NSIndexSet indexSet];
    }
    return self;
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

#pragma mark - Building

- (NSTextField *)fieldWithPlaceholder:(NSString *)placeholder accessibilityLabel:(NSString *)label {
    NSTextField *field = [[NSTextField alloc] initWithFrame:NSZeroRect];
    field.placeholderString = placeholder;
    field.delegate = self;
    field.lineBreakMode = NSLineBreakByTruncatingMiddle;
    field.usesSingleLineMode = YES;
    field.accessibilityLabel = label;
    return field;
}

- (NSButton *)buttonWithTitle:(NSString *)title action:(SEL)action accessibilityLabel:(NSString *)label {
    NSButton *button = [NSButton buttonWithTitle:title target:self action:action];
    button.accessibilityLabel = label;
    return button;
}

// A hint under a field or a box: the card's hint style, not selectable.
- (IntakePrefsCardLabel *)addHint:(NSString *)text to:(IntakePrefsCard *)card {
    IntakePrefsCardLabel *hint = [card addHint:text];
    hint.selectable = NO;
    return hint;
}

// A path field as wide as the card's content, under its heading.
- (void)addField:(NSTextField *)field to:(IntakePrefsCard *)card {
    [card addView:field indent:0 fullWidth:YES gap:kFieldGap];
}

- (void)loadView {
    NSArray<IntakePrefsCard *> *cards = @[
        [self buildToolCard],    [self buildRulesCard],         [self buildStatusCard],
        [self buildWatchedCard], [self buildShareLinksCard],    [self buildColoursCard],
        [self buildBehaviourCard], [self buildIncomeCard],
    ];
    self.page = [[IntakePrefsPageView alloc] initWithTitle:@"Intake"
                                                     intro:@"Tints SimPlaylist rows by music intake status. "
                                                           @"Changes apply at once."
                                                     cards:cards
                                                infoTarget:self
                                                infoAction:@selector(showComponentInfo:)];
    self.infoButton = self.page.infoButton;
    self.infoButton.accessibilityLabel = @"Component details";
    // Fills the host's area; fits the page's columns whenever the host or
    // the window sets its frame.
    self.view = [[IntakePrefsScrollView alloc] initWithPage:self.page];
    [self buildKeyViewLoop];
}

// 1. Command-line tool: the bundled CLI; the user's own and its bun behind
// the disclosure.
- (IntakePrefsCard *)buildToolCard {
    IntakePrefsCard *card = [[IntakePrefsCard alloc] initWithWidth:prefs_layout::kColumnWidth];
    [card addTitle:@"Command-line tool"];

    self.bundledCheckbox = [card addCheckbox:@(kUseBundledCliTitle)
                                        hint:@""
                                      target:self
                                      action:@selector(useBundledChanged:)];
    self.bundledHint = card.stack.arrangedSubviews.lastObject;

    self.requirements = [[IntakePrefsRequirementsSection alloc] initInCard:card
                                                                    target:self
                                                                    action:@selector(checkRequirements:)];

    self.ownCli = [card addDisclosure:@(kOwnCliTitle) open:NO];
    self.cliField = [self fieldWithPlaceholder:@"Absolute path of the intake CLI (or its cli.ts)"
                            accessibilityLabel:@"Intake CLI path"];
    self.cliBrowseButton = [self buttonWithTitle:@"Browse…"
                                          action:@selector(browseCli:)
                              accessibilityLabel:@"Choose the intake CLI"];
    [card addHeading:@"CLI path" trailingView:self.cliBrowseButton];
    [self addField:self.cliField to:card];
    self.cliHint = [self addHint:@"" to:card];
    [card addRowGap];

    self.bunField = [self fieldWithPlaceholder:@"Automatic" accessibilityLabel:@"bun path"];
    self.bunBrowseButton = [self buttonWithTitle:@"Browse…"
                                          action:@selector(browseBun:)
                              accessibilityLabel:@"Choose bun"];
    [card addHeading:@"bun" trailingView:self.bunBrowseButton];
    [self addField:self.bunField to:card];
    self.bunHint = [self addHint:@"" to:card];
    [card endDisclosure];
    return card;
}

// 2. Rules: the rules folder, and the setup section under it.
- (IntakePrefsCard *)buildRulesCard {
    IntakePrefsCard *card = [[IntakePrefsCard alloc] initWithWidth:prefs_layout::kColumnWidth];
    [card addTitle:@"Rules"];
    self.rulesField = [self fieldWithPlaceholder:@"The CLI's own configuration" accessibilityLabel:@"Rules folder"];
    self.rulesBrowseButton = [self buttonWithTitle:@"Browse…"
                                            action:@selector(browseRules:)
                                accessibilityLabel:@"Choose the rules folder"];
    [card addHeading:@"Rules folder" trailingView:self.rulesBrowseButton];
    [self addField:self.rulesField to:card];
    self.rulesHint = [self addHint:@"" to:card];
    self.rulesSetup = [[IntakePrefsRulesSection alloc] initInCard:card
                                                           target:self
                                                           action:@selector(rulesSetupPressed:)];
    return card;
}

// 3. Status: the loader's values, Test CLI and Reload now, the result line.
- (IntakePrefsCard *)buildStatusCard {
    IntakePrefsCard *card = [[IntakePrefsCard alloc] initWithWidth:prefs_layout::kColumnWidth];
    [card addTitle:@"Status"];
    NSArray<NSString *> *names = @[ @"State:", @"CLI version:", @"Releases:", @"Last error:" ];
    CGFloat labelWidth = 0;
    for (NSString *name in names) {
        labelWidth = std::max(labelWidth, std::ceil([IntakePrefsCard smallLabel:name].intrinsicContentSize.width));
    }
    self.stateValue = [card addValueRow:names[0] labelWidth:labelWidth];
    self.stateValue.accessibilityLabel = @"State";
    self.cliVersionValue = [card addValueRow:names[1] labelWidth:labelWidth];
    self.cliVersionValue.accessibilityLabel = @"CLI version";
    self.rootsValue = [card addValueRow:names[2] labelWidth:labelWidth];
    self.rootsValue.accessibilityLabel = @"Releases";
    self.errorValue = [card addValueRow:names[3] labelWidth:labelWidth];
    self.errorValue.accessibilityLabel = @"Last error";
    [card addGap:kButtonsGap];

    self.testButton = [self buttonWithTitle:@"Test CLI"
                                     action:@selector(testCli:)
                         accessibilityLabel:@"Test CLI: run intake version"];
    self.reloadButton = [self buttonWithTitle:@"Reload now"
                                       action:@selector(reloadNow:)
                           accessibilityLabel:@"Reload now"];
    self.testSpinner = [[NSProgressIndicator alloc] init];
    self.testSpinner.style = NSProgressIndicatorStyleSpinning;
    self.testSpinner.controlSize = NSControlSizeSmall;
    self.testSpinner.displayedWhenStopped = NO;
    self.testSpinner.accessibilityLabel = @"Test CLI running";
    [card addRowWithLeading:@[ self.testButton, self.reloadButton, self.testSpinner ]
                   trailing:@[]
                  alignment:NSLayoutAttributeCenterY];
    IntakePrefsCardLabel *result = [card addHint:@""];
    result.selectable = YES;  // as before the cards: the result can be copied
    result.accessibilityLabel = @"Test CLI result";
    // Empty until Test CLI or Reload now runs: hidden, it leaves no empty
    // line under the buttons (the card is measured again when it shows).
    result.hidesWhenEmpty = YES;
    self.actionResult = result;
    return card;
}

// 4. Watched folders: the box, then its hint or its problem lines.
- (IntakePrefsCard *)buildWatchedCard {
    IntakePrefsCard *card = [[IntakePrefsCard alloc] initWithWidth:prefs_layout::kColumnWidth];
    [card addTitle:@"Watched folders"];
    NSScrollView *foldersScroll =
        [self buildPathListWithAccessibilityLabel:@"Watched folders, one absolute path per line"];
    self.foldersTextView = foldersScroll.documentView;
    [card addView:foldersScroll indent:0 fullWidth:YES gap:kFieldGap];
    self.foldersHint = [self addHint:@"" to:card];
    return card;
}

// 5. Share links (B11): the box, then its hint and a flag per line.
- (IntakePrefsCard *)buildShareLinksCard {
    IntakePrefsCard *card = [[IntakePrefsCard alloc] initWithWidth:prefs_layout::kColumnWidth];
    [card addTitle:@"Share links"];
    NSScrollView *linksScroll =
        [self buildPathListWithAccessibilityLabel:@"Share links, one absolute symlink path per line"];
    self.shareLinksTextView = linksScroll.documentView;
    [card addView:linksScroll indent:0 fullWidth:YES gap:kFieldGap];
    self.shareLinksHint = [self addHint:kShareLinksHint to:card];  // the flags follow once the links are read
    return card;
}

// 6. Row colours (B10): a row per tint (name, well, No tint), Reset colours.
- (IntakePrefsCard *)buildColoursCard {
    IntakePrefsCard *card = [[IntakePrefsCard alloc] initWithWidth:prefs_layout::kColumnWidth];
    [card addTitle:@"Row colours"];
    NSMutableArray<NSTextField *> *names = [NSMutableArray array];
    CGFloat nameWidth = 0;
    for (TintSlot slot : kTintSlots) {
        NSTextField *name = [NSTextField labelWithString:[@(tintLabel(slot)) stringByAppendingString:@":"]];
        name.font = [NSFont systemFontOfSize:13];
        name.lineBreakMode = NSLineBreakByTruncatingTail;
        nameWidth = std::max(nameWidth, std::ceil(name.intrinsicContentSize.width));
        [names addObject:name];
    }
    NSMutableArray<NSColorWell *> *wells = [NSMutableArray array];
    NSMutableArray<NSButton *> *offBoxes = [NSMutableArray array];
    for (size_t i = 0; i < kTintSlotCount; i++) {
        NSString *label = @(tintLabel(kTintSlots[i]));
        NSTextField *name = names[i];
        name.translatesAutoresizingMaskIntoConstraints = NO;
        [name.widthAnchor constraintEqualToConstant:nameWidth].active = YES;
        IntakePrefsColorWell *well = [[IntakePrefsColorWell alloc] initWithFrame:NSMakeRect(0, 0, 44, 22)];
        well.target = self;
        well.action = @selector(tintWellChanged:);
        well.accessibilityLabel = [NSString stringWithFormat:@"%@ row colour", label];
        well.translatesAutoresizingMaskIntoConstraints = NO;
        [well.widthAnchor constraintEqualToConstant:44].active = YES;
        [well.heightAnchor constraintEqualToConstant:22].active = YES;
        NSButton *off = [NSButton checkboxWithTitle:@"No tint" target:self action:@selector(tintOffChanged:)];
        off.font = [NSFont systemFontOfSize:13];
        off.accessibilityLabel = [NSString stringWithFormat:@"No tint for %@ rows", label];
        [card addRowWithLeading:@[ name, well, off ] trailing:@[] alignment:NSLayoutAttributeCenterY];
        [wells addObject:well];
        [offBoxes addObject:off];
    }
    self.tintWells = wells;
    self.tintOffCheckboxes = offBoxes;
    [card addGap:kButtonsGap];
    self.resetColoursButton = [self buttonWithTitle:@"Reset colours"
                                             action:@selector(resetColours:)
                                 accessibilityLabel:@"Reset the row colours to the defaults"];
    [card addRowWithLeading:@[] trailing:@[ self.resetColoursButton ] alignment:NSLayoutAttributeCenterY];
    [self addHint:@"Row backgrounds, with opacity. Icons that take a colour use it at full opacity; on a tint of 60% "
                  @"opacity or more they use the text colour. No tint: normal background, normal icon colour."
               to:card];
    return card;
}

// 7. Behaviour: the confirmations (B6, B10) and the log level.
- (IntakePrefsCard *)buildBehaviourCard {
    IntakePrefsCard *card = [[IntakePrefsCard alloc] initWithWidth:prefs_layout::kColumnWidth];
    [card addTitle:@"Behaviour"];

    [card addSubsection:@"Confirmations"];
    self.confirmGcCheckbox =
        [card addCheckbox:@"Ask before Delete local copy"
                     hint:@"Lists the local files and offers Swap, then delete. Off: the local copy is deleted at once."
                   target:self
                   action:@selector(confirmGcChanged:)];
    self.confirmGcCheckbox.accessibilityLabel = @"Ask before Delete local copy";
    self.confirmRejectCheckbox =
        [card addCheckbox:@"Ask before Reject"
                     hint:@"Lists the albums and asks for an optional reason. Off: Reject runs at once, without a "
                          @"reason."
                   target:self
                   action:@selector(confirmRejectChanged:)];
    self.confirmRejectCheckbox.accessibilityLabel = @"Ask before Reject";
    [self addHint:@"Execute placement always asks: it lists what it will place." to:card];
    [card addRowGap];

    [card addSubsection:@"Logging"];
    [card addHeading:@"Log level"];
    self.logLevelPopup = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:NO];
    [self.logLevelPopup addItemsWithTitles:@[ @"Error", @"Info", @"Debug" ]];
    self.logLevelPopup.target = self;
    self.logLevelPopup.action = @selector(logLevelChanged:);
    self.logLevelPopup.accessibilityLabel = @"Log level";
    [card addView:self.logLevelPopup indent:0 fullWidth:YES gap:kFieldGap];
    [self addHint:@"Messages appear in View > Console with an [intake] prefix." to:card];
    return card;
}

// 8. Income folders, the wide card: the automatic scan (B12), the folders,
// the note under them.
- (IntakePrefsCard *)buildIncomeCard {
    IntakePrefsCard *card = [[IntakePrefsCard alloc] initWithWidth:prefs_layout::wideCardWidth(2)];
    [card addTitle:@"Income folders"];
    self.autoScanCheckbox =
        [card addCheckbox:@"Scan income folders automatically"
                     hint:@"Runs intake scan on an income folder 60 s after new files stop arriving there. Folders "
                          @"on this Mac are also scanned once at startup."
                   target:self
                   action:@selector(autoScanChanged:)];
    self.autoScanCheckbox.accessibilityLabel = @"Scan income folders automatically";
    [card addView:[self buildIncomeTable] indent:0 fullWidth:YES gap:kFieldGap];
    self.incomeNote = [self addHint:@"" to:card];
    return card;
}

// A multi-line path list (watched folders, share links); the text view is
// the scroll view's documentView. The card sets its width.
- (NSScrollView *)buildPathListWithAccessibilityLabel:(NSString *)label {
    NSScrollView *scroll =
        [[NSScrollView alloc] initWithFrame:NSMakeRect(0, 0, prefs_layout::kInnerWidth, kPathListHeight)];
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
    textView.font = [NSFont systemFontOfSize:11];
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
- (NSScrollView *)buildIncomeTable {
    NSTableView *table = [[NSTableView alloc] initWithFrame:NSZeroRect];
    table.dataSource = self;
    table.delegate = self;
    table.rowHeight = 18;
    table.style = NSTableViewStylePlain;
    table.usesAlternatingRowBackgroundColors = YES;
    table.allowsEmptySelection = YES;
    table.columnAutoresizingStyle = NSTableViewLastColumnOnlyAutoresizingStyle;
    table.accessibilityLabel = @"Income folders";
    NSArray *columns = @[ @[ @"name", @"Name", @90 ], @[ @"state", @"State", @92 ], @[ @"path", @"Folder", @260 ] ];
    for (NSArray *spec in columns) {
        NSTableColumn *column = [[NSTableColumn alloc] initWithIdentifier:spec[0]];
        column.title = spec[1];
        column.width = [spec[2] doubleValue];
        column.minWidth = 50;
        column.editable = NO;
        [table addTableColumn:column];
    }
    self.incomeTable = table;

    NSScrollView *scroll =
        [[NSScrollView alloc] initWithFrame:NSMakeRect(0, 0, prefs_layout::kInnerWidth, kIncomeTableHeight)];
    scroll.documentView = table;
    scroll.hasVerticalScroller = YES;
    scroll.hasHorizontalScroller = YES;
    scroll.autohidesScrollers = YES;
    scroll.borderType = NSBezelBorder;
    scroll.translatesAutoresizingMaskIntoConstraints = NO;
    [scroll.heightAnchor constraintEqualToConstant:kIncomeTableHeight].active = YES;
    return scroll;
}

// By card, 1 to 8: the info button first and the income table last, where
// joinWindowKeyViewLoop joins the host's loop. Built once; a column switch
// moves the cards and leaves this alone.
- (void)buildKeyViewLoop {
    NSMutableArray<NSView *> *order = [NSMutableArray arrayWithArray:@[
        self.infoButton,
        self.bundledCheckbox, self.requirements.button, self.ownCli.button,        // 1
        self.cliField, self.cliBrowseButton, self.bunField, self.bunBrowseButton,  // 1
        self.rulesField, self.rulesBrowseButton, self.rulesSetup.button,           // 2
        self.testButton, self.reloadButton,                                        // 3
        self.foldersTextView,                                                      // 4
        self.shareLinksTextView,                                                   // 5
    ]];
    for (NSUInteger i = 0; i < self.tintWells.count; i++) {  // 6
        [order addObject:self.tintWells[i]];
        [order addObject:self.tintOffCheckboxes[i]];
    }
    [order addObjectsFromArray:@[
        self.resetColoursButton,                                                   // 6
        self.confirmGcCheckbox, self.confirmRejectCheckbox, self.logLevelPopup,    // 7
        self.autoScanCheckbox, self.incomeTable,                                   // 8
    ]];
    [self.page chainKeyViews:order];
}

#pragma mark - Lifecycle

- (void)viewDidLoad {
    [super viewDidLoad];
    // The flow's settings change (Create): read the fields again, now or
    // when the page is shown next. The page's own posts carry no object.
    __weak IntakePreferencesController *weakSelf = self;
    self.flowWatch = [[IntakePrefsSettingsWatch alloc] initWithName:IntakeSettingsDidChangeNotification
                                                             object:setupFlowNotificationObject()
                                                             reread:^{
                                                                 [weakSelf rereadSettings];
                                                             }];
    [self loadSettings];
    [self refreshFolderFlags];
    [self refreshShareLinkFlags];
    [self refreshPathHints];
    [self refreshStatus];
}

- (void)viewWillAppear {
    [super viewWillAppear];
    self.flowWatch.pageShown = YES;
    // Card 1's requirements are checked again when the page is shown again.
    // Not at the first show: viewDidLoad's refreshStatus has just run doctor
    // (two doctor calls at once otherwise).
    if (self.shownBefore) self.doctorKey = nil;
    self.shownBefore = YES;
    if (!self.observingStatus) {
        [[NSNotificationCenter defaultCenter] addObserver:self
                                                 selector:@selector(statusChanged:)
                                                     name:IntakeStatusDidChangeNotification
                                                   object:nil];
        self.observingStatus = YES;
    }
    [self joinWindowKeyViewLoop];
    [self refreshStatus];
    [self refreshPathHints];
    // B11: the mount agent may have re-pointed a link meanwhile.
    [self refreshShareLinkFlags];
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
    [self saveAllFields];
    // The colour panel must not keep editing a well that is going away.
    for (NSColorWell *well in self.tintWells) [well deactivate];
    [super viewWillDisappear];
}

- (void)viewDidDisappear {
    [super viewDidDisappear];
    self.flowWatch.pageShown = NO;
    if (self.observingStatus) {
        [[NSNotificationCenter defaultCenter] removeObserver:self name:IntakeStatusDidChangeNotification object:nil];
        self.observingStatus = NO;
    }
}

#pragma mark - Settings

// After the setup flow wrote rules_dir (and use_bundled_cli).
- (void)rereadSettings {
    if (!self.isViewLoaded) return;
    logDebug("prefs: settings changed by the setup flow; fields read again");
    [self loadSettings];
    [self refreshFolderFlags];
    [self refreshShareLinkFlags];
    [self refreshPathHints];
    [self refreshStatus];
}

- (void)loadSettings {
    self.savedCli = NSStr(trimmedSetting(config::getString(config::kCliPath, "")));
    self.savedBun = NSStr(trimmedSetting(config::getString(config::kBunPath, "")));
    self.savedRules = NSStr(trimmedSetting(config::getString(config::kRulesDir, "")));
    self.savedFolders = NSStr(config::getString(config::kWatchFolders, ""));
    self.savedShareLinks = NSStr(config::getString(config::kShareLinks, ""));

    self.bundledCheckbox.state =
        config::getInt(config::kUseBundledCli, 0) != 0 ? NSControlStateValueOn : NSControlStateValueOff;
    self.ownCli.open = self.savedCli.length > 0 || self.savedBun.length > 0;
    self.cliField.stringValue = self.savedCli;
    self.bunField.stringValue = self.savedBun;
    self.rulesField.stringValue = self.savedRules;
    self.foldersTextView.string = self.savedFolders;
    self.shareLinksTextView.string = self.savedShareLinks;

    int64_t level = config::getInt(config::kLogLevel, config::defaultLogLevel());
    if (level < 0) level = 0;
    if (level > 2) level = 2;
    [self.logLevelPopup selectItemAtIndex:static_cast<NSInteger>(level)];

    self.confirmRejectCheckbox.state =
        confirmSetting(config::getInt(config::kConfirmReject, kConfirmSettingDefault)) ? NSControlStateValueOn
                                                                                       : NSControlStateValueOff;
    self.confirmGcCheckbox.state =
        confirmSetting(config::getInt(config::kConfirmGc, kConfirmSettingDefault)) ? NSControlStateValueOn
                                                                                   : NSControlStateValueOff;
    self.autoScanCheckbox.state =
        autoScanSetting(config::getInt(config::kAutoScan, kAutoScanSettingDefault)) ? NSControlStateValueOn
                                                                                    : NSControlStateValueOff;
    [self loadTints];
}

// The wells and checkboxes from the stored tint_* values. A tint of 0 shows
// the default colour in a disabled well, so unticking No tint brings it
// back.
- (void)loadTints {
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(flushTints) object:nil];
    _pendingTintMask = 0;
    _savedTints = config::loadPalette();
    const IntakePalette defaults;
    for (size_t i = 0; i < kTintSlotCount && i < self.tintWells.count; i++) {
        const IntakeRgba value = tintOf(_savedTints, kTintSlots[i]);
        const BOOL off = value == 0;
        self.tintWells[i].color = ColourForTint(off ? tintOf(defaults, kTintSlots[i]) : value);
        self.tintWells[i].enabled = !off;
        self.tintOffCheckboxes[i].state = off ? NSControlStateValueOn : NSControlStateValueOff;
    }
}

- (void)notifySettingsChanged {
    [[NSNotificationCenter defaultCenter] postNotificationName:IntakeSettingsDidChangeNotification object:nil];
}

// Writes `value` under `key` when it differs from `saved`. Returns whether
// it wrote.
- (BOOL)saveString:(NSString *)value key:(const char *)key saved:(NSString *)saved {
    if ([value isEqualToString:saved ?: @""]) return NO;
    config::setString(key, StdStr(value));
    return YES;
}

// Every text control and the pending well colours, written when changed;
// one notification for all.
- (void)saveAllFields {
    if (!self.isViewLoaded) return;
    BOOL changed = [self writePendingTints];
    BOOL pathsChanged = NO;

    NSString *cli = Trimmed(self.cliField.stringValue);
    if ([self saveString:cli key:config::kCliPath saved:self.savedCli]) {
        self.savedCli = cli;
        changed = pathsChanged = YES;
    }
    NSString *bun = Trimmed(self.bunField.stringValue);
    if ([self saveString:bun key:config::kBunPath saved:self.savedBun]) {
        self.savedBun = bun;
        changed = pathsChanged = YES;
    }
    NSString *rules = Trimmed(self.rulesField.stringValue);
    if ([self saveString:rules key:config::kRulesDir saved:self.savedRules]) {
        self.savedRules = rules;
        changed = pathsChanged = YES;
    }
    NSString *folders = [self.foldersTextView.string copy];
    if ([self saveString:folders key:config::kWatchFolders saved:self.savedFolders]) {
        self.savedFolders = folders;
        changed = YES;
    }
    // B11: stored as typed, like watch_folders (parseShareLinks cleans
    // each line when the settings are read).
    NSString *links = [self.shareLinksTextView.string copy];
    if ([self saveString:links key:config::kShareLinks saved:self.savedShareLinks]) {
        self.savedShareLinks = links;
        changed = YES;
    }

    if (pathsChanged) [self refreshPathHints];
    if (changed) [self notifySettingsChanged];
}

// Ends editing in the page (so the field editor hands its text over), then
// writes what changed.
- (void)commitEdits {
    NSWindow *window = self.view.window;
    NSResponder *responder = window.firstResponder;
    if ([responder isKindOfClass:[NSView class]] && [(NSView *)responder isDescendantOf:self.view]) {
        [window makeFirstResponder:nil];
    }
    [self saveAllFields];
}

#pragma mark - Text editing

- (void)controlTextDidEndEditing:(NSNotification *)notification {
    id field = notification.object;
    if ([field isKindOfClass:[NSTextField class]]) {
        NSTextField *textField = field;
        NSString *clean = Trimmed(textField.stringValue);
        if (![clean isEqualToString:textField.stringValue]) textField.stringValue = clean;
    }
    [self saveAllFields];
}

- (void)textDidChange:(NSNotification *)notification {
    if (notification.object == self.foldersTextView) [self refreshFolderFlags];
    if (notification.object == self.shareLinksTextView) [self refreshShareLinkFlags];
}

- (void)textDidEndEditing:(NSNotification *)notification {
    if (notification.object == self.foldersTextView || notification.object == self.shareLinksTextView) {
        [self saveAllFields];
    }
}

// Tab and Shift-Tab move through the form instead of inserting a tab.
- (BOOL)textView:(NSTextView *)textView doCommandBySelector:(SEL)selector {
    if (textView != self.foldersTextView && textView != self.shareLinksTextView) return NO;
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

#pragma mark - Hints

// `text` may hold word joiners (IntakePrefsUnbrokenPaths); the tooltip does
// not.
- (void)setHint:(NSTextField *)hint text:(NSString *)text tone:(StatusTone)tone neutralIsHelper:(BOOL)helper {
    hint.stringValue = text;
    hint.toolTip = IntakePrefsPlainText(text);
    hint.textColor = (tone == StatusTone::Neutral && helper) ? HintColor() : ToneColor(tone);
}

- (void)refreshPathHints {
    const std::string cli = StdStr(Trimmed(self.cliField.stringValue));
    const std::string bun = StdStr(Trimmed(self.bunField.stringValue));
    const std::string rules = StdStr(Trimmed(self.rulesField.stringValue));
    const std::string bundledCli = serviceBundledCli().path;
    const std::vector<std::string> environment = processEnvironmentSnapshot();  // main thread only
    const NSUInteger generation = ++self.hintGeneration;
    __weak IntakePreferencesController *weakSelf = self;
    dispatch_async(_checkQueue, ^{
        const PathHints hints = ComputePathHints(cli, bun, rules, bundledCli, environment);
        dispatch_async(dispatch_get_main_queue(), ^{
            IntakePreferencesController *strongSelf = weakSelf;
            if (strongSelf == nil || generation != strongSelf.hintGeneration) return;
            [strongSelf applyPathHints:hints];
        });
    });
    [self refreshSetupProbes];
}

// Card 2's lstats on the saved rules_dir (check queue), then the section.
- (void)refreshSetupProbes {
    const std::string rulesDir = trimmedSetting(config::getString(config::kRulesDir, ""));
    const bool cliChosen = !trimmedSetting(config::getString(config::kCliPath, "")).empty() ||
                           config::getInt(config::kUseBundledCli, 0) != 0;
    const std::string bundledCli = serviceBundledCli().path;
    const NSUInteger generation = ++self.probeGeneration;
    __weak IntakePreferencesController *weakSelf = self;
    dispatch_async(_checkQueue, ^{
        auto probes = std::make_shared<SetupProbes>(ComputeSetupProbes(rulesDir, cliChosen, bundledCli));
        dispatch_async(dispatch_get_main_queue(), ^{
            IntakePreferencesController *strongSelf = weakSelf;
            if (strongSelf == nil || generation != strongSelf.probeGeneration) return;
            strongSelf->_probes = *probes;
            strongSelf->_probesKnown = YES;
            [strongSelf refreshSetupSection];
        });
    });
}

// Card 2's setup section (rulesCardState) from what is known now.
- (void)refreshSetupSection {
    if (!self.isViewLoaded) return;
    const LoaderStatus status = serviceStatus();
    RulesCardInput in;
    in.loaderState = status.state;
    in.noCliReason = status.noCliReason;
    in.cliInfo = status.cliInfo;
    in.rulesError = status.rulesError;
    in.setupBusy = setupFlowBusy();
    in.setupBusyText = setupFlowBusyText();
    in.cliPath = trimmedSetting(config::getString(config::kCliPath, ""));
    in.useBundledCli = config::getInt(config::kUseBundledCli, 0) != 0;
    in.savedRulesDir = trimmedSetting(config::getString(config::kRulesDir, ""));
    const bool probed = _probesKnown && _probes.rulesDir == in.savedRulesDir;
    in.bundledPresent = _probesKnown ? _probes.bundledPresent : true;
    in.rulesFound = probed ? _probes.rulesFound : FileProbe::Unknown;
    in.maps = probed ? _probes.maps : MapsPresence();
    in.home = StdStr(NSHomeDirectory());
    [self.rulesSetup show:rulesCardState(in)];
}

// Card 1's requirements: doctor once per CLI in use (and when the page is
// shown again, which forgets the key); while the CLI has not answered
// `version` yet, no call.
- (void)refreshRequirements {
    if (!self.isViewLoaded) return;
    const LoaderStatus status = serviceStatus();
    const std::string cliPath = trimmedSetting(config::getString(config::kCliPath, ""));
    const bool bundled = config::getInt(config::kUseBundledCli, 0) != 0;
    const bool chosen = !cliPath.empty() || bundled;
    if (chosen && status.cliInfo.cli.empty() && !status.cliInfo.hasCommands) {
        self.doctorKey = nil;
        ++self.doctorGeneration;
        if (status.state == LoaderState::Loading) {
            [self.requirements showRunning];
        } else {
            [self.requirements showNotRun:@(kDoctorNoCliText)];
        }
        return;
    }
    NSString *key = chosen ? [NSString stringWithFormat:@"%@|%d|%@|%d", NSStr(cliPath), bundled ? 1 : 0,
                                                        NSStr(status.cliInfo.cli), doctorListed(status.cliInfo) ? 1 : 0]
                           : @"none";
    if ([key isEqualToString:self.doctorKey]) return;
    self.doctorKey = key;
    [self runDoctor];
}

- (void)runDoctor {
    const NSUInteger generation = ++self.doctorGeneration;
    [self.requirements showRunning];
    __weak IntakePreferencesController *weakSelf = self;
    serviceDoctor([weakSelf, generation](const ServiceDoctorResult &result) {
        IntakePreferencesController *strongSelf = weakSelf;
        if (strongSelf == nil || generation != strongSelf.doctorGeneration) return;
        if (!result.notRun.empty()) {
            [strongSelf.requirements showNotRun:NSStr(result.notRun)];
        } else if (!result.error.empty()) {
            [strongSelf.requirements showError:result.error];
        } else {
            [strongSelf.requirements showFindings:result.findings];
        }
    });
}

- (void)checkRequirements:(id)sender {
    [self runDoctor];
}

// Set Up…, Build Maps… or Show in Finder, by the state shown.
- (void)rulesSetupPressed:(id)sender {
    const RulesCardState state = self.rulesSetup.state;
    switch (state.button) {
        case RulesCardButton::None: return;
        case RulesCardButton::ShowInFinder:
            if (!state.revealPath.empty()) {
                [[NSWorkspace sharedWorkspace]
                    activateFileViewerSelectingURLs:@[ [NSURL fileURLWithPath:NSStr(state.revealPath)] ]];
            }
            return;
        case RulesCardButton::SetUp:
        case RulesCardButton::BuildMaps: break;
    }
    // Set Up first saves the fields, so no stale field overwrites what
    // Create writes. A Rules folder or CLI path typed but not saved yet
    // changes what the card offers: then the card is refreshed for it and
    // nothing opens (the user clicks the new button).
    const std::string rulesBefore = trimmedSetting(config::getString(config::kRulesDir, ""));
    const std::string cliBefore = trimmedSetting(config::getString(config::kCliPath, ""));
    [self commitEdits];
    if (trimmedSetting(config::getString(config::kRulesDir, "")) != rulesBefore ||
        trimmedSetting(config::getString(config::kCliPath, "")) != cliBefore) {
        [self refreshSetupProbes];
        [self refreshSetupSection];
        return;
    }
    SetupDefaults defaults;
    defaults.rulesDir = state.setUpFolder;
    const SetupMode mode = state.button == RulesCardButton::SetUp ? SetupMode::Full : SetupMode::MapsOnly;
    std::string why;
    if (!setupFlowOpen(self.view.window, mode, defaults, &why)) {
        logInfo("setup: the sheet did not open: " + why);
        NSBeep();
    }
}

- (void)applyPathHints:(const PathHints &)h {
    const bool bunAvailable = h.bun == PathCheck::Ok || (h.bun == PathCheck::Empty && !h.autoBun.empty());

    // The bundled CLI
    const bool useBundled = self.bundledCheckbox.state == NSControlStateValueOn;
    if (!h.bundled) {
        [self setHint:self.bundledHint
                       text:@"Missing from this copy of Intake: reinstall it."
                       tone:useBundled && h.cli == PathCheck::Empty ? StatusTone::Error : StatusTone::Warning
            neutralIsHelper:NO];
    } else {
        NSMutableString *text = [NSMutableString stringWithString:@"Bundled CLI"];
        const std::string &version = serviceBundledCli().version;
        if (!version.empty()) [text appendFormat:@" %@", NSStr(version)];
        [text appendString:@"."];
        if (h.cli != PathCheck::Empty) {
            [text appendString:@" Not used: a CLI path is set below."];
        } else if (!useBundled) {
            [text appendString:@" Not turned on: nothing runs and no row is tinted."];
        }
        [self setHint:self.bundledHint text:text tone:StatusTone::Neutral neutralIsHelper:YES];
    }
    self.bundledCheckbox.accessibilityHelp = self.bundledHint.stringValue;

    // CLI path
    if (h.cli == PathCheck::Empty) {
        [self setHint:self.cliHint
                       text:@"Leave empty to use the CLI that comes with Intake."
                       tone:StatusTone::Neutral
            neutralIsHelper:YES];
    } else if (h.cli != PathCheck::Ok) {
        [self setHint:self.cliHint
                       text:[NSString stringWithFormat:@"Cannot run: %s.", pathCheckText(h.cli)]
                       tone:StatusTone::Error
            neutralIsHelper:NO];
    } else if (h.script && !bunAvailable) {
        [self setHint:self.cliHint
                       text:@"A .ts script runs through bun, and bun was not found."
                       tone:StatusTone::Warning
            neutralIsHelper:NO];
    } else {
        [self setHint:self.cliHint
                       text:h.script ? @"A .ts script: runs through bun." : @"An executable file."
                       tone:StatusTone::Neutral
            neutralIsHelper:YES];
    }

    // bun
    self.bunField.placeholderString =
        h.autoBun.empty() ? @"Automatic: not found" : [NSString stringWithFormat:@"Automatic: %@", NSStr(h.autoBun)];
    if (h.bun == PathCheck::Empty) {
        // Each path kept on one line (AppKit breaks after a "/" otherwise).
        [self setHint:self.bunHint
                       text:IntakePrefsUnbrokenPaths(@"Empty: looks in ~/.bun/bin, /opt/homebrew/bin and /usr/local/bin.")
                       tone:StatusTone::Neutral
            neutralIsHelper:YES];
    } else if (h.bun == PathCheck::Ok) {
        [self setHint:self.bunHint text:@"An executable file." tone:StatusTone::Neutral neutralIsHelper:YES];
    } else {
        NSString *text =
            h.script ? [NSString stringWithFormat:@"Cannot run: %s; the .ts CLI needs it.", pathCheckText(h.bun)]
                     : [NSString stringWithFormat:@"Cannot run: %s; ignored, this CLI does not need bun.",
                                                  pathCheckText(h.bun)];
        [self setHint:self.bunHint text:text tone:h.script ? StatusTone::Error : StatusTone::Warning neutralIsHelper:NO];
    }

    // Rules folder
    if (h.rules == PathCheck::Empty) {
        [self setHint:self.rulesHint
                       text:@"Empty: the CLI uses its own rules setting."
                       tone:StatusTone::Neutral
            neutralIsHelper:YES];
    } else if (h.rules == PathCheck::Ok) {
        [self setHint:self.rulesHint
                       text:@"The CLI reads its rules from this folder."
                       tone:StatusTone::Neutral
            neutralIsHelper:YES];
    } else {
        [self setHint:self.rulesHint
                       text:[NSString stringWithFormat:@"Not usable: %s.", pathCheckText(h.rules)]
                       tone:StatusTone::Error
            neutralIsHelper:NO];
    }

    self.cliField.accessibilityHelp = IntakePrefsPlainText(self.cliHint.stringValue);
    self.bunField.accessibilityHelp = IntakePrefsPlainText(self.bunHint.stringValue);
    self.rulesField.accessibilityHelp = IntakePrefsPlainText(self.rulesHint.stringValue);
}

// Highlights problem lines in place and lists them under the field.
- (void)refreshFolderFlags {
    NSTextView *textView = self.foldersTextView;
    NSString *text = textView.string ?: @"";
    const std::vector<FolderLine> lines = parseFolderLines(StdStr(text));

    NSLayoutManager *layout = textView.layoutManager;
    const NSRange all = NSMakeRange(0, text.length);
    [layout removeTemporaryAttribute:NSBackgroundColorAttributeName forCharacterRange:all];
    NSArray<NSValue *> *ranges = LineRanges(text);

    // One line per problem: red for an ignored line, orange for a warning.
    NSMutableAttributedString *listing = [[NSMutableAttributedString alloc] init];
    NSFont *font = self.foldersHint.font ?: [NSFont systemFontOfSize:10];
    size_t problemCount = 0;
    size_t listed = 0;
    for (const FolderLine &line : lines) {
        if (line.problem == FolderLineProblem::None) continue;
        problemCount++;
        NSColor *color = line.problem == FolderLineProblem::NotAbsolute ? [NSColor systemRedColor]
                                                                        : [NSColor systemOrangeColor];
        if (line.line >= 1 && line.line <= ranges.count) {
            const NSRange range = ranges[line.line - 1].rangeValue;
            if (range.length > 0) {
                [layout addTemporaryAttribute:NSBackgroundColorAttributeName
                                        value:[color colorWithAlphaComponent:0.22]
                            forCharacterRange:range];
            }
        }
        if (listed < kMaxListedProblems) {
            NSString *entry = [NSString stringWithFormat:@"%@Line %zu (%@): %s", listing.length ? @"\n" : @"",
                                                         line.line, NSStr(line.text),
                                                         folderLineProblemText(line.problem)];
            [listing appendAttributedString:[[NSAttributedString alloc]
                                                initWithString:entry
                                                    attributes:@{NSFontAttributeName : font,
                                                                 NSForegroundColorAttributeName : color}]];
            listed++;
        }
    }
    if (problemCount > listed) {
        NSString *more = [NSString stringWithFormat:@"\n… and %zu more", problemCount - listed];
        [listing appendAttributedString:[[NSAttributedString alloc]
                                            initWithString:more
                                                attributes:@{NSFontAttributeName : font,
                                                             NSForegroundColorAttributeName :
                                                                 [NSColor secondaryLabelColor]}]];
    }

    if (problemCount == 0) {
        self.foldersHint.stringValue = @"One absolute path per line, added to the income folders and the folders of "
                                       @"known releases, which are always watched.";
        self.foldersHint.textColor = HintColor();
    } else {
        self.foldersHint.attributedStringValue = listing;
    }
    textView.accessibilityHelp = self.foldersHint.stringValue;
}

// B11: reads the share links on the check queue (the field may name a path
// under a symlink into a share: readShareLink decides from the mount table
// before it examines anything), then shows one flag per line. A newer edit
// supersedes a check still running.
- (void)refreshShareLinkFlags {
    const std::string text = StdStr(self.shareLinksTextView.string ?: @"");
    const NSUInteger generation = ++self.linkFlagGeneration;
    __weak IntakePreferencesController *weakSelf = self;
    dispatch_async(_checkQueue, ^{
        auto flags = std::make_shared<std::vector<ShareLinkFlag>>(ComputeShareLinkFlags(text));
        dispatch_async(dispatch_get_main_queue(), ^{
            IntakePreferencesController *strongSelf = weakSelf;
            if (strongSelf == nil || generation != strongSelf.linkFlagGeneration) return;
            [strongSelf applyShareLinkFlags:*flags];
        });
    });
}

// The hint, then one line per link: unused links in orange (highlighted in
// the field), lines that are not usable paths in red, used links in the
// secondary colour. The text is the one the flags were read from: every
// edit starts a newer check, which discards this one.
- (void)applyShareLinkFlags:(const std::vector<ShareLinkFlag> &)flags {
    NSTextView *textView = self.shareLinksTextView;
    NSString *text = textView.string ?: @"";
    NSLayoutManager *layout = textView.layoutManager;
    [layout removeTemporaryAttribute:NSBackgroundColorAttributeName forCharacterRange:NSMakeRange(0, text.length)];
    NSArray<NSValue *> *ranges = LineRanges(text);

    NSFont *font = self.shareLinksHint.font ?: [NSFont systemFontOfSize:10];
    NSMutableAttributedString *listing = [[NSMutableAttributedString alloc]
        initWithString:kShareLinksHint
            attributes:@{NSFontAttributeName : font, NSForegroundColorAttributeName : HintColor()}];
    size_t listed = 0;
    for (const ShareLinkFlag &f : flags) {
        NSColor *color = f.tone == StatusTone::Neutral ? [NSColor secondaryLabelColor] : ToneColor(f.tone);
        if (f.tone != StatusTone::Neutral && f.line >= 1 && f.line <= ranges.count) {
            const NSRange range = ranges[f.line - 1].rangeValue;
            if (range.length > 0 && NSMaxRange(range) <= text.length) {
                [layout addTemporaryAttribute:NSBackgroundColorAttributeName
                                        value:[color colorWithAlphaComponent:0.22]
                            forCharacterRange:range];
            }
        }
        if (listed < kMaxListedProblems) {
            NSString *entry =
                [NSString stringWithFormat:@"\nLine %zu (%@): %@", f.line, NSStr(f.text), NSStr(f.flag)];
            [listing appendAttributedString:[[NSAttributedString alloc]
                                                initWithString:entry
                                                    attributes:@{NSFontAttributeName : font,
                                                                 NSForegroundColorAttributeName : color}]];
            listed++;
        }
    }
    if (flags.size() > listed) {
        NSString *more = [NSString stringWithFormat:@"\n… and %zu more", flags.size() - listed];
        [listing appendAttributedString:[[NSAttributedString alloc]
                                            initWithString:more
                                                attributes:@{NSFontAttributeName : font,
                                                             NSForegroundColorAttributeName :
                                                                 [NSColor secondaryLabelColor]}]];
    }
    self.shareLinksHint.attributedStringValue = listing;
    textView.accessibilityHelp = self.shareLinksHint.stringValue;
}

#pragma mark - Actions

- (void)runOpenPanel:(NSOpenPanel *)panel completion:(void (^)(NSURL *url))completion {
    panel.allowsMultipleSelection = NO;
    panel.showsHiddenFiles = YES;
    NSWindow *window = self.view.window;
    if (window) {
        [panel beginSheetModalForWindow:window
                      completionHandler:^(NSModalResponse result) {
                          if (result == NSModalResponseOK && panel.URL) completion(panel.URL);
                      }];
    } else if ([panel runModal] == NSModalResponseOK && panel.URL) {
        completion(panel.URL);
    }
}

- (NSURL *)directoryURLForField:(NSTextField *)field fallback:(NSString *)fallback {
    NSString *current = Trimmed(field.stringValue);
    NSString *directory = current.length ? current.stringByDeletingLastPathComponent : fallback;
    return directory.length ? [NSURL fileURLWithPath:directory isDirectory:YES] : nil;
}

- (void)browseCli:(id)sender {
    NSOpenPanel *panel = [NSOpenPanel openPanel];
    panel.canChooseFiles = YES;
    panel.canChooseDirectories = NO;
    panel.message = @"Choose the intake CLI: an executable, or a .ts script that runs through bun.";
    panel.directoryURL = [self directoryURLForField:self.cliField fallback:NSHomeDirectory()];
    __weak IntakePreferencesController *weakSelf = self;
    [self runOpenPanel:panel
            completion:^(NSURL *url) {
                weakSelf.cliField.stringValue = url.path;
                [weakSelf saveAllFields];
            }];
}

- (void)browseBun:(id)sender {
    NSOpenPanel *panel = [NSOpenPanel openPanel];
    panel.canChooseFiles = YES;
    panel.canChooseDirectories = NO;
    panel.message = @"Choose the bun executable.";
    panel.directoryURL = [self directoryURLForField:self.bunField
                                           fallback:[NSHomeDirectory() stringByAppendingPathComponent:@".bun/bin"]];
    __weak IntakePreferencesController *weakSelf = self;
    [self runOpenPanel:panel
            completion:^(NSURL *url) {
                weakSelf.bunField.stringValue = url.path;
                [weakSelf saveAllFields];
            }];
}

- (void)browseRules:(id)sender {
    NSOpenPanel *panel = [NSOpenPanel openPanel];
    panel.canChooseFiles = NO;
    panel.canChooseDirectories = YES;
    panel.canCreateDirectories = NO;
    panel.message = @"Choose the folder that holds the intake rules.";
    NSString *current = Trimmed(self.rulesField.stringValue);
    panel.directoryURL = [NSURL fileURLWithPath:current.length ? current : NSHomeDirectory() isDirectory:YES];
    __weak IntakePreferencesController *weakSelf = self;
    [self runOpenPanel:panel
            completion:^(NSURL *url) {
                weakSelf.rulesField.stringValue = url.path;
                [weakSelf saveAllFields];
            }];
}

- (void)useBundledChanged:(id)sender {
    config::setInt(config::kUseBundledCli, self.bundledCheckbox.state == NSControlStateValueOn ? 1 : 0);
    [self refreshPathHints];
    [self refreshSetupSection];
    [self notifySettingsChanged];
}

- (void)logLevelChanged:(id)sender {
    const NSInteger index = self.logLevelPopup.indexOfSelectedItem;
    if (index < 0 || index > 2) return;
    config::setInt(config::kLogLevel, index);
    [self notifySettingsChanged];
}

- (void)confirmRejectChanged:(id)sender {
    config::setInt(config::kConfirmReject, self.confirmRejectCheckbox.state == NSControlStateValueOn ? 1 : 0);
    [self notifySettingsChanged];
}

- (void)confirmGcChanged:(id)sender {
    config::setInt(config::kConfirmGc, self.confirmGcCheckbox.state == NSControlStateValueOn ? 1 : 0);
    [self notifySettingsChanged];
}

- (void)autoScanChanged:(id)sender {
    config::setInt(config::kAutoScan, self.autoScanCheckbox.state == NSControlStateValueOn ? 1 : 0);
    [self notifySettingsChanged];
}

#pragma mark - Row colours

// The well's colour in sRGB, packed; false when it cannot be converted (a
// pattern colour, for one).
- (BOOL)packedColourOf:(NSColorWell *)well into:(IntakeRgba *)out {
    NSColor *srgb = [well.color colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
    if (srgb == nil) return NO;
    *out = packRgba(srgb.redComponent, srgb.greenComponent, srgb.blueComponent, srgb.alphaComponent);
    return YES;
}

- (void)tintWellChanged:(NSColorWell *)well {
    const NSUInteger index = [self.tintWells indexOfObjectIdenticalTo:well];
    if (index == NSNotFound || index >= kTintSlotCount) return;
    const TintSlot slot = kTintSlots[index];
    IntakeRgba packed = 0;
    if (![self packedColourOf:well into:&packed]) {
        // Not convertible to sRGB: the stored value stays, and so does the
        // colour shown for it.
        const IntakeRgba kept = (_pendingTintMask & (1u << index)) ? tintOf(_pendingTints, slot) : tintOf(_savedTints, slot);
        well.color = ColourForTint(kept != 0 ? kept : tintOf(IntakePalette(), slot));
        return;
    }
    setTint(_pendingTints, slot, packed);
    _pendingTintMask |= 1u << index;
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(flushTints) object:nil];
    [self performSelector:@selector(flushTints) withObject:nil afterDelay:kTintWriteDelay];
}

- (void)flushTints {
    if ([self writePendingTints]) [self notifySettingsChanged];
}

// Writes the pending well colours that differ from the stored ones. A well
// that came out fully transparent black packs to 0, which means no tint:
// the page shows it as such. Returns whether it wrote.
- (BOOL)writePendingTints {
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(flushTints) object:nil];
    if (_pendingTintMask == 0) return NO;
    BOOL wrote = NO;
    for (size_t i = 0; i < kTintSlotCount; i++) {
        if (!(_pendingTintMask & (1u << i))) continue;
        const TintSlot slot = kTintSlots[i];
        const IntakeRgba value = tintOf(_pendingTints, slot);
        if (value == 0 && i < self.tintWells.count) {
            self.tintOffCheckboxes[i].state = NSControlStateValueOn;
            [self.tintWells[i] deactivate];
            self.tintWells[i].color = ColourForTint(tintOf(IntakePalette(), slot));
            self.tintWells[i].enabled = NO;
        }
        if (value == tintOf(_savedTints, slot)) continue;
        config::setInt(tintKey(slot), static_cast<int64_t>(value));
        setTint(_savedTints, slot, value);
        wrote = YES;
    }
    _pendingTintMask = 0;
    return wrote;
}

- (void)tintOffChanged:(NSButton *)sender {
    const NSUInteger index = [self.tintOffCheckboxes indexOfObjectIdenticalTo:sender];
    if (index == NSNotFound || index >= kTintSlotCount || index >= self.tintWells.count) return;
    const TintSlot slot = kTintSlots[index];
    // Other wells' pending colours go first; this slot's is replaced.
    _pendingTintMask &= ~(1u << index);
    BOOL changed = [self writePendingTints];
    NSColorWell *well = self.tintWells[index];
    IntakeRgba value = 0;
    if (sender.state == NSControlStateValueOn) {
        [well deactivate];
        well.enabled = NO;
    } else {
        well.enabled = YES;
        if (![self packedColourOf:well into:&value] || value == 0) value = tintOf(IntakePalette(), slot);
        well.color = ColourForTint(value);
    }
    if (value != tintOf(_savedTints, slot)) {
        config::setInt(tintKey(slot), static_cast<int64_t>(value));
        setTint(_savedTints, slot, value);
        changed = YES;
    }
    if (changed) [self notifySettingsChanged];
}

// Removes the six keys: the defaults apply again.
- (void)resetColours:(id)sender {
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(flushTints) object:nil];
    _pendingTintMask = 0;
    for (NSColorWell *well in self.tintWells) [well deactivate];
    for (TintSlot slot : kTintSlots) config::deleteInt(tintKey(slot));
    const BOOL changed = !(_savedTints == IntakePalette());
    [self loadTints];
    if (changed) [self notifySettingsChanged];
}

- (void)testCli:(id)sender {
    [self commitEdits];
    self.testButton.enabled = NO;
    [self.testSpinner startAnimation:nil];
    self.actionResult.stringValue = @"Running intake version…";
    self.actionResult.textColor = [NSColor secondaryLabelColor];
    __weak IntakePreferencesController *weakSelf = self;
    serviceTestCli(^(bool ok, const std::string &text) {
        IntakePreferencesController *strongSelf = weakSelf;
        if (strongSelf == nil) return;
        strongSelf.testButton.enabled = YES;
        [strongSelf.testSpinner stopAnimation:nil];
        strongSelf.actionResult.stringValue = [NSString stringWithFormat:@"Test CLI: %@", NSStr(text)];
        strongSelf.actionResult.textColor = ok ? [NSColor systemGreenColor] : [NSColor systemRedColor];
    });
}

- (void)reloadNow:(id)sender {
    [self commitEdits];
    // Only the latest click reports; an earlier one finishing is not it.
    const NSUInteger token = ++self.reloadToken;
    self.actionResult.stringValue = @"Reloading…";
    self.actionResult.textColor = [NSColor secondaryLabelColor];
    __weak IntakePreferencesController *weakSelf = self;
    serviceReload(true, ^(const LoaderStatus &status) {
        IntakePreferencesController *strongSelf = weakSelf;
        if (strongSelf == nil || token != strongSelf.reloadToken) return;
        strongSelf.actionResult.stringValue =
            status.state == LoaderState::Stopped ? @"Not running." : @"Reload finished.";
        strongSelf.actionResult.textColor = [NSColor secondaryLabelColor];
        [strongSelf refreshStatus];
    });
}

- (void)showComponentInfo:(NSButton *)sender {
    JLShowComponentInfo(sender, @[
        @[ @"Component", @JL_COMPONENT_FILE ],
        @[ @"Version", @JL_COMPONENT_VERSION ],
        @[ @"Layout element", @JL_LAYOUT_ELEMENT_NOTE ],
        @[ @"Preferences", @JL_PREFERENCES_PATH ],
    ]);
}

#pragma mark - Status

- (void)statusChanged:(NSNotification *)notification {
    [self refreshStatus];
    [self refreshSetupProbes];
}

- (void)refreshStatus {
    if (!self.isViewLoaded) return;
    const LoaderStatus status = serviceStatus();
    const StatusDisplay display = statusDisplay(status);
    self.stateValue.stringValue = NSStr(display.state);
    self.stateValue.textColor = display.tone == StatusTone::Neutral ? [NSColor labelColor] : ToneColor(display.tone);
    self.cliVersionValue.stringValue = NSStr(display.cliVersion);
    self.rootsValue.stringValue = NSStr(display.roots);
    self.errorValue.stringValue = NSStr(display.lastError);
    self.errorValue.textColor = status.error.empty() ? [NSColor labelColor] : ToneColor(display.tone);

    const IncomeDisplay income = incomeDisplay(status);
    NSMutableArray<NSArray<NSString *> *> *rows = [NSMutableArray array];
    NSMutableIndexSet *missing = [NSMutableIndexSet indexSet];
    for (const IncomeDisplayRow &row : income.rows) {
        NSString *state = income.fromCli ? (row.exists ? @"Found" : @"Missing") : @"Has releases";
        if (!row.exists) [missing addIndex:rows.count];
        [rows addObject:@[ NSStr(row.name), NSStr(row.path), state ]];
    }
    self.incomeRows = rows;
    self.missingIncomeRows = missing;
    [self.incomeTable reloadData];
    self.incomeNote.stringValue = NSStr(income.note);
    [self refreshSetupSection];
    [self refreshRequirements];
}

#pragma mark - Income table

- (NSInteger)numberOfRowsInTableView:(NSTableView *)tableView {
    return static_cast<NSInteger>(self.incomeRows.count);
}

- (NSView *)tableView:(NSTableView *)tableView viewForTableColumn:(NSTableColumn *)column row:(NSInteger)row {
    NSTextField *cell = [tableView makeViewWithIdentifier:column.identifier owner:self];
    if (cell == nil) {
        cell = [NSTextField labelWithString:@""];
        cell.identifier = column.identifier;
        cell.font = [NSFont systemFontOfSize:11];
        cell.lineBreakMode = NSLineBreakByTruncatingMiddle;
    }
    if (row < 0 || static_cast<NSUInteger>(row) >= self.incomeRows.count) return cell;
    NSArray<NSString *> *values = self.incomeRows[static_cast<NSUInteger>(row)];
    NSString *identifier = column.identifier;
    const BOOL missing = [self.missingIncomeRows containsIndex:static_cast<NSUInteger>(row)];
    if ([identifier isEqualToString:@"name"]) {
        cell.stringValue = values[0];
        cell.textColor = [NSColor labelColor];
    } else if ([identifier isEqualToString:@"path"]) {
        cell.stringValue = values[1];
        cell.toolTip = values[1];
        cell.textColor = missing ? [NSColor secondaryLabelColor] : [NSColor labelColor];
    } else {
        cell.stringValue = values[2];
        cell.textColor = missing ? [NSColor systemOrangeColor] : [NSColor secondaryLabelColor];
    }
    return cell;
}

@end
