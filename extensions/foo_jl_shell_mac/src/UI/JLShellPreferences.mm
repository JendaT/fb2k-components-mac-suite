//
//  JLShellPreferences.mm
//  foo_jl_shell
//

#import "JLShellPreferences.h"
#import "JLShellHost.h"
#import "JLShellPages.h"
#import "JLShellTheme.h"

#include "shell/ShellLook.h"
#include "shell/ShellPlan.h"
#include "shell/ShellSettings.h"
#include "../Integration/ComponentInfo.h"
#include "../Integration/ShellConfig.h"
#include "../Integration/ShellGuids.h"
#import "../../../../shared/PreferencesCommon.h"

#include <algorithm>
#include <array>
#include <string>
#include <vector>

// Uniquely named flipped view (avoids ObjC runtime clashes across components).
@interface JLShellPrefsFlippedView : NSView
@end
@implementation JLShellPrefsFlippedView
- (BOOL)isFlipped { return YES; }
@end

namespace {

constexpr CGFloat kPageWidth = 500;
constexpr CGFloat kTitleY = 20;       // as foobar2000's own pages (D340)
constexpr CGFloat kControlX = 144;    // left margin + label width + 4
constexpr CGFloat kHeaderToRow = 24;
constexpr CGFloat kHelperGap = 4;     // control bottom to its helper
constexpr CGFloat kHelperLine = 13;
constexpr CGFloat kBottomMargin = 20;
constexpr CGFloat kPopupWidth = 260;
// The second radio of the Style, Glass and Corners rows (Glass, Clear, Large):
// "Standard" needs all of its 78 pt, so this leaves it a 14 pt gap.
constexpr CGFloat kSecondRadioX = 236;
constexpr CGFloat kRadioWidth = 80;
constexpr CGFloat kVariantRadioWidth = 78;  // Frosted, Clear, Standard, Large
constexpr CGFloat kTabPopupWidth = 106;
constexpr CGFloat kTabPopupGap = 9;   // three pop-ups end at the page's right margin (480)
constexpr CGFloat kPopupRowGap = 4;   // between stacked pop-up rows
constexpr NSInteger kNoTabTag = -1;   // the None item; candidates are tagged with their drawerCandidates() index
const CGFloat kWideHelperWidth = kPageWidth - 2 * JLPrefsLeftMargin;              // 460
const CGFloat kControlHelperWidth = kPageWidth - kControlX - JLPrefsLeftMargin;   // under a control

// Popup items in tag order; the tag is the jl::shell::Preset value.
struct PresetChoice {
    jl::shell::Preset preset;
    NSString* title;
    NSString* help;
};

const PresetChoice kPresetChoices[] = {
    {jl::shell::Preset::BarBottom, @"Player bar at the bottom",
     @"Playback controls and a slim waveform in a bar along the bottom."},
    {jl::shell::Preset::WaveTop, @"Waveform on top",
     @"A large waveform with its time ruler across the top. The playback controls go in a bar along the bottom, or at "
     @"the bottom of a column (Playback controls, below)."},
    {jl::shell::Preset::LayoutLine, @"From the layout line",
     @"The jl_shell line in the layout editor sets the regions: sidebar=, pages=, titles=, inspector=, controls=, "
     @"seekbar=, sidebar_drawer=, inspector_drawer=. A region it leaves out gets the default; a drawer it leaves out "
     @"gets the tabs chosen under Drawers."},
};

// Where Playback Controls sits under Waveform on top (P13b), in enum order:
// the item tag is the jl::shell::ControlsPlace value.
const struct {
    jl::shell::ControlsPlace place;
    NSString* title;
} kControlsPlaceChoices[] = {
    {jl::shell::ControlsPlace::Bar, @"Bar along the bottom"},
    {jl::shell::ControlsPlace::Sidebar, @"Bottom of the sidebar"},
    {jl::shell::ControlsPlace::Middle, @"Bottom of the middle column"},
    {jl::shell::ControlsPlace::Inspector, @"Bottom of the inspector"},
};
NSString* const kControlsPlaceHelp =
    @"Waveform on top only. A side column is 320 pt wide while it holds them; if that column is hidden, they go back "
    @"to the bar.";

// The drawer rows, sidebar first; the index is the row's place in _drawerPopups.
const char* const kDrawerKeys[] = {jl::shell::keys::kSidebarDrawer, jl::shell::keys::kInspectorDrawer};
NSString* const kDrawerRowNames[] = {@"Sidebar", @"Inspector"};

NSString* const kSidebarTitlePrefix = @"Sidebar: ";  // then the sidebar's element (sidebarElementChoices)
NSString* const kInspectorTitlePrefix = @"Inspector: ";  // then its default pages' titles (B2)
NSString* const kNotInstalled = @" (not installed)";
NSString* const kNoTab = @"None";
NSString* const kChoicesHelp = @"SimPlaylist with Browser adds a Browser page after the Playlist page (SimPlaylist 2.1 or "
                                @"later). Under From the layout line, the line's sidebar= and pages= come first.";
NSString* const kDrawersHelp =
    @"Tabs from left to right; the button at the top right of the sidebar or inspector opens its drawer. "
    @"Library is foobar2000's Album List. Under From the layout line, the line's sidebar_drawer= and "
    @"inspector_drawer= come first.";
NSString* const kPaneHelp =
    @"Open or close it with the button at the top right of the playlist; right-click the button to show "
    @"Spectrogram in it or over the playlist. Drag the gap above it to resize.";
// The titlebar choices (P13c), in enum order: the item tag is the
// jl::shell::Titlebar value; each with the helper shown under the pop-up.
const struct {
    jl::shell::Titlebar titlebar;
    NSString* title;
    NSString* help;
} kTitlebarChoices[] = {
    {jl::shell::Titlebar::Standard, @"Standard", @"The panels start below foobar2000's title bar and toolbar."},
    {jl::shell::Titlebar::FullBleed, @"Full-bleed", @"The background runs under the titlebar; the window title is hidden."},
    {jl::shell::Titlebar::Compact, @"Compact",
     @"No titlebar strip: the panels reach the top, the window buttons sit over the top-left corner, and Output device "
     @"and DSP preset move to a button at the top right. foobar2000's toolbar is hidden while Compact is on."},
};

NSString* const kNoLiquidGlassNote = @"Before macOS 26, Glass is a translucent window without Liquid Glass.";
NSString* const kReduceTransparencyNote = @"Reduce transparency is on in System Settings, so Refined is used.";
NSString* const kIncreaseContrastNote = @"Increase contrast is on in System Settings, so Frosted is used.";

/// The title of the choice whose element is `element`; the first choice's
/// for any other name (parseSettings never gives one).
NSString* choiceTitle(const std::vector<jl::shell::ElementChoice>& choices, const std::string& element) {
    for (const jl::shell::ElementChoice& choice : choices) {
        if (element == choice.element) return @(choice.title);
    }
    return choices.empty() ? @"" : @(choices.front().title);
}

/// The pop-up item tag for a choice: its index in `choices`, 0 (the default)
/// for any other name.
NSInteger choiceTagOfElement(const std::vector<jl::shell::ElementChoice>& choices, const std::string& element) {
    for (size_t i = 0; i < choices.size(); ++i) {
        if (element == choices[i].element) return (NSInteger)i;
    }
    return 0;
}

/// The element a drawer pop-up item stands for: "" for None.
std::string drawerElementOfTag(NSInteger tag) {
    const auto& candidates = jl::shell::drawerCandidates();
    return tag >= 0 && (size_t)tag < candidates.size() ? candidates[(size_t)tag].element : "";
}

/// The pop-up item tag for a drawer row entry: its candidate index, kNoTabTag for "".
NSInteger drawerTagOfElement(const std::string& element) {
    const auto& candidates = jl::shell::drawerCandidates();
    for (size_t i = 0; i < candidates.size(); ++i) {
        if (element == candidates[i].element) return (NSInteger)i;
    }
    return kNoTabTag;
}

}  // namespace

@implementation JLShellPreferences {
    JLShellPrefsFlippedView* _page;  // the rows, in a scroll view (self.view)
    NSPopUpButton* _layoutPopup;
    NSTextField* _layoutHelper;
    NSPopUpButton* _controlsPopup;  // items tagged with their jl::shell::ControlsPlace
    NSPopUpButton* _sidebarElementPopup;   // items tagged with their sidebarElementChoices() index
    NSPopUpButton* _playlistElementPopup;  // items tagged with their playlistElementChoices() index
    NSButton* _sidebarCheckbox;
    NSButton* _inspectorCheckbox;
    NSTextField* _panelsHelper;
    NSArray<NSArray<NSPopUpButton*>*>* _drawerPopups;  // sidebar row, inspector row; tab positions left to right
    // Each row as last loaded. A pop-up reports only its new selection, so
    // this is the previous value a swap hands to the other pop-up.
    std::array<jl::shell::DrawerRow, 2> _drawerRows;
    NSMutableArray<NSButton*>* _visCheckboxes;  // in visCandidates() order
    NSButton* _glassRadio;
    NSButton* _solidRadio;
    NSTextField* _styleHelper;
    NSButton* _frostedRadio;
    NSButton* _clearRadio;
    NSTextField* _glassHelper;
    NSButton* _standardCornersRadio;
    NSButton* _largeCornersRadio;
    NSPopUpButton* _titlebarPopup;  // items tagged with their jl::shell::Titlebar
    NSTextField* _titlebarHelper;
    BOOL _sidebarInstalled;
    BOOL _inspectorInstalled;
    CGFloat _y;  // layout cursor: the bottom of what is placed so far
}

- (instancetype)init {
    return [super initWithNibName:nil bundle:nil];
}

- (void)loadView {
    // The rows live in a flipped page inside a scroll view, so a Preferences
    // window shorter than the page can scroll (as SimPlaylist's, Spectrum's
    // and Waveform's pages do).
    _page = [[JLShellPrefsFlippedView alloc] initWithFrame:NSMakeRect(0, 0, kPageWidth, 400)];
    _page.autoresizingMask = 0;
    NSScrollView* scroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, 0, kPageWidth, 600)];
    scroll.hasVerticalScroller = YES;
    scroll.autohidesScrollers = YES;
    scroll.borderType = NSNoBorder;
    scroll.drawsBackground = NO;
    scroll.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    scroll.documentView = _page;
    self.view = scroll;
    [self buildUI];
    [_page setFrameSize:NSMakeSize(kPageWidth, _y + kBottomMargin)];
    [self loadSettings];
}

- (void)viewWillAppear {
    [super viewWillAppear];
    [self loadSettings];
}

#pragma mark - Building

- (void)buildUI {
    NSView* page = _page;

    NSTextField* title = JLCreatePreferencesTitle(@"JL Shell");
    title.frame = NSMakeRect(JLPrefsLeftMargin, kTitleY, 400, 20);
    [page addSubview:title];
    JLAddPreferencesInfoButton(page, title, self, @selector(showComponentInfo:));
    _y = NSMaxY(title.frame);

    // --- Layout -------------------------------------------------------------
    [self addSectionHeader:@"Layout"];
    const CGFloat layoutRow = [self takeRow];
    _layoutPopup = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(kControlX, layoutRow, kPopupWidth, 25) pullsDown:NO];
    NSMutableArray<NSString*>* helps = [NSMutableArray array];
    for (const PresetChoice& choice : kPresetChoices) {
        [_layoutPopup addItemWithTitle:choice.title];
        _layoutPopup.lastItem.tag = (NSInteger)choice.preset;
        [helps addObject:choice.help];
    }
    _layoutPopup.target = self;
    _layoutPopup.action = @selector(layoutChanged:);
    [page addSubview:_layoutPopup];
    [self addLabel:@"Layout:" beside:_layoutPopup];
    _layoutHelper = [self addHelperBelow:_layoutPopup x:JLPrefsLeftMargin width:kWideHelperWidth texts:helps maxLines:3];

    // Where Playback Controls sits (P13b, D400-D401). Enabled only under
    // Waveform on top; the stored choice is kept under the other presets.
    _y += kPopupRowGap;
    std::vector<jl::shell::ElementChoice> places;
    for (const auto& choice : kControlsPlaceChoices) {
        places.push_back({jl::shell::controlsPlaceToStored(choice.place), choice.title.UTF8String});
    }
    _controlsPopup = [self addChoicePopup:@"Playback controls" choices:places action:@selector(controlsPlaceChanged:)];
    [self addHelperBelow:_controlsPopup x:JLPrefsLeftMargin width:kWideHelperWidth texts:@[kControlsPlaceHelp] maxLines:2];

    // The sidebar's and the Playlist page's elements (P12-9, D388). Enabled
    // in every preset and with the sidebar off: they are stored defaults,
    // and under From the layout line they fill in what the line leaves out.
    _y += kPopupRowGap;
    _sidebarElementPopup = [self addChoicePopup:@"Sidebar"
                                        choices:jl::shell::sidebarElementChoices()
                                         action:@selector(sidebarElementChanged:)];
    _playlistElementPopup = [self addChoicePopup:@"Playlist page"
                                         choices:jl::shell::playlistElementChoices()
                                          action:@selector(playlistElementChanged:)];
    [self addHelperBelow:_playlistElementPopup x:JLPrefsLeftMargin width:kWideHelperWidth texts:@[kChoicesHelp] maxLines:3];

    // --- Panels -------------------------------------------------------------
    [self addSectionHeader:@"Panels"];
    _sidebarCheckbox = [self addCheckbox:kSidebarTitlePrefix action:@selector(sidebarChanged:)];
    _inspectorCheckbox = [self addCheckbox:kInspectorTitlePrefix action:@selector(inspectorChanged:)];
    _panelsHelper = [self addHelperBelow:_inspectorCheckbox x:kControlX width:kControlHelperWidth
                                   texts:@[@"Set by the layout line."] maxLines:1];

    // --- Drawers ------------------------------------------------------------
    // Enabled in every preset and with a side off, so the stored tabs are
    // kept and can be set ahead.
    [self addSectionHeader:@"Drawers"];
    NSArray<NSPopUpButton*>* sidebarRow = [self addDrawerRow:0];
    NSArray<NSPopUpButton*>* inspectorRow = [self addDrawerRow:1];
    _drawerPopups = @[sidebarRow, inspectorRow];
    [self addHelperBelow:inspectorRow.firstObject x:JLPrefsLeftMargin width:kWideHelperWidth
                   texts:@[kDrawersHelp] maxLines:3];

    // --- Visualisation pane ------------------------------------------------
    [self addSectionHeader:@"Visualisation pane"];
    _visCheckboxes = [NSMutableArray array];
    for (const jl::shell::VisCandidate& candidate : jl::shell::visCandidates()) {
        [_visCheckboxes addObject:[self addCheckbox:@(candidate.title) action:@selector(visChanged:)]];
    }
    [self addHelperBelow:_visCheckboxes.lastObject x:kControlX width:kControlHelperWidth texts:@[kPaneHelp] maxLines:3];

    // --- Appearance ---------------------------------------------------------
    [self addSectionHeader:@"Appearance"];
    const CGFloat styleRow = [self takeRow];
    _solidRadio = [NSButton radioButtonWithTitle:@"Refined" target:self action:@selector(styleChanged:)];
    _solidRadio.frame = NSMakeRect(kControlX, styleRow + 2, kRadioWidth, 18);
    [page addSubview:_solidRadio];
    _glassRadio = [NSButton radioButtonWithTitle:@"Glass" target:self action:@selector(styleChanged:)];
    _glassRadio.frame = NSMakeRect(kSecondRadioX, styleRow + 2, kRadioWidth, 18);
    [page addSubview:_glassRadio];
    [self addLabel:@"Style:" beside:_solidRadio];
    // Shown only when something overrides or limits Glass. The space for the
    // notes this system can show is kept either way, so the rows below never
    // move; the macOS version can't change while running, Reduce
    // Transparency can.
    NSArray<NSString*>* styleNotes = JLShellHasLiquidGlass() ? @[kReduceTransparencyNote]
                                                             : @[kNoLiquidGlassNote, kReduceTransparencyNote];
    _styleHelper = [self addHelperBelow:_solidRadio x:kControlX width:kControlHelperWidth texts:styleNotes maxLines:2];

    // The look variants (P12-6): each radio writes one key and applies live.
    // Clear changes the panels and the bar's glass; the window's blurred
    // background is the same in both.
    NSArray<NSButton*>* glassRadios = [self addRadioRow:@"Glass:"
                                                 titles:@[@"Frosted", @"Clear"]
                                                 action:@selector(glassChanged:)];
    _frostedRadio = glassRadios[0];
    _clearRadio = glassRadios[1];
    // One line, its space kept so the rows below never move.
    _glassHelper = [self addHelperBelow:_frostedRadio x:kControlX width:kControlHelperWidth
                                  texts:@[kIncreaseContrastNote] maxLines:1];
    NSArray<NSButton*>* cornerRadios = [self addRadioRow:@"Corners:"
                                                  titles:@[@"Standard", @"Large"]
                                                  action:@selector(cornersChanged:)];
    _standardCornersRadio = cornerRadios[0];
    _largeCornersRadio = cornerRadios[1];

    // The titlebar (P13c), its helper following the choice.
    _y += kPopupRowGap;
    std::vector<jl::shell::ElementChoice> titlebars;
    NSMutableArray<NSString*>* titlebarHelps = [NSMutableArray array];
    for (const auto& choice : kTitlebarChoices) {
        titlebars.push_back({jl::shell::titlebarToStored(choice.titlebar), choice.title.UTF8String});
        [titlebarHelps addObject:choice.help];
    }
    _titlebarPopup = [self addChoicePopup:@"Titlebar" choices:titlebars action:@selector(titlebarChanged:)];
    _titlebarHelper = [self addHelperBelow:_titlebarPopup x:JLPrefsLeftMargin width:kWideHelperWidth
                                     texts:titlebarHelps maxLines:3];
}

- (void)addSectionHeader:(NSString*)text {
    _y += JLPrefsSectionGap;
    NSTextField* header = JLCreateSectionHeader(text);
    header.frame = NSMakeRect(JLPrefsLeftMargin, _y, 300, 17);
    [_page addSubview:header];
    _y += kHeaderToRow;
}

/// The top of the next row; moves the cursor one row down.
- (CGFloat)takeRow {
    const CGFloat row = _y;
    _y += JLPrefsRowHeight;
    return row;
}

/// A label in the label column, on `control`'s text baseline.
- (void)addLabel:(NSString*)text beside:(NSView*)control {
    NSTextField* label = JLCreateLabel(text);
    label.frame = NSMakeRect(JLPrefsLeftMargin, 0, JLPrefsLabelWidth, 17);
    const CGFloat baseline = NSMinY(control.frame) + control.firstBaselineOffsetFromTop;
    [label setFrameOrigin:NSMakePoint(JLPrefsLeftMargin, round(baseline - label.firstBaselineOffsetFromTop))];
    [_page addSubview:label];
}

/// A labelled pop-up row (`label` plus a colon beside it) with one item per
/// choice, tagged with its index. Titles and enabled items are set by
/// loadSettings.
- (NSPopUpButton*)addChoicePopup:(NSString*)label
                         choices:(const std::vector<jl::shell::ElementChoice>&)choices
                          action:(SEL)action {
    const CGFloat top = [self takeRow];
    NSPopUpButton* popup = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(kControlX, top, kPopupWidth, 25) pullsDown:NO];
    popup.autoenablesItems = NO;
    for (size_t i = 0; i < choices.size(); ++i) {
        [popup addItemWithTitle:@(choices[i].title)];
        popup.lastItem.tag = (NSInteger)i;
    }
    popup.target = self;
    popup.action = action;
    popup.accessibilityLabel = label;
    [_page addSubview:popup];
    [self addLabel:[label stringByAppendingString:@":"] beside:popup];
    _y += kPopupRowGap;
    return popup;
}

/// A labelled row of kDrawerTabsMax pop-ups, tab positions left to right:
/// None, then every drawer candidate. Titles and enabled items are set by
/// loadSettings.
- (NSArray<NSPopUpButton*>*)addDrawerRow:(NSUInteger)row {
    const CGFloat top = [self takeRow];
    const auto& candidates = jl::shell::drawerCandidates();
    NSMutableArray<NSPopUpButton*>* popups = [NSMutableArray array];
    for (size_t position = 0; position < jl::shell::kDrawerTabsMax; ++position) {
        const CGFloat x = kControlX + position * (kTabPopupWidth + kTabPopupGap);
        NSPopUpButton* popup = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(x, top, kTabPopupWidth, 25)
                                                          pullsDown:NO];
        popup.autoenablesItems = NO;
        [popup addItemWithTitle:kNoTab];
        popup.lastItem.tag = kNoTabTag;
        for (size_t i = 0; i < candidates.size(); ++i) {
            [popup addItemWithTitle:@(candidates[i].title)];
            popup.lastItem.tag = (NSInteger)i;
        }
        popup.target = self;
        popup.action = @selector(drawerChanged:);
        popup.accessibilityLabel =
            [NSString stringWithFormat:@"%@ drawer, tab %zu", kDrawerRowNames[row], position + 1];
        [_page addSubview:popup];
        [popups addObject:popup];
    }
    [self addLabel:[kDrawerRowNames[row] stringByAppendingString:@":"] beside:popups.firstObject];
    _y += kPopupRowGap;
    return popups;
}

/// A labelled row of two radios at the Refined and Glass positions, kVariantRadioWidth
/// wide. The radios of one row share `action`, which groups them.
- (NSArray<NSButton*>*)addRadioRow:(NSString*)label titles:(NSArray<NSString*>*)titles action:(SEL)action {
    const CGFloat row = [self takeRow];
    const CGFloat xs[] = {kControlX, kSecondRadioX};
    NSMutableArray<NSButton*>* radios = [NSMutableArray array];
    for (NSUInteger i = 0; i < titles.count && i < 2; ++i) {
        NSButton* radio = [NSButton radioButtonWithTitle:titles[i] target:self action:action];
        radio.frame = NSMakeRect(xs[i], row + 2, kVariantRadioWidth, 18);
        [_page addSubview:radio];
        [radios addObject:radio];
    }
    [self addLabel:label beside:radios.firstObject];
    return radios;
}

- (NSButton*)addCheckbox:(NSString*)title action:(SEL)action {
    const CGFloat row = [self takeRow];
    NSButton* checkbox = [NSButton checkboxWithTitle:title target:self action:action];
    checkbox.frame = NSMakeRect(kControlX, row + 2, kControlHelperWidth, 18);
    [_page addSubview:checkbox];
    return checkbox;
}

/// A wrapping helper 4 pt below `control`, showing texts[0]. It reserves
/// the lines the longest of `texts` needs at this width (at most
/// `maxLines`), so switching between them never moves the rows below.
/// The cursor moves past it.
- (NSTextField*)addHelperBelow:(NSView*)control
                             x:(CGFloat)x
                         width:(CGFloat)width
                         texts:(NSArray<NSString*>*)texts
                      maxLines:(NSInteger)maxLines {
    NSTextField* helper = JLCreateHelperText(texts.firstObject ?: @"");
    helper.usesSingleLineMode = NO;
    helper.cell.wraps = YES;
    helper.cell.truncatesLastVisibleLine = YES;
    helper.lineBreakMode = NSLineBreakByWordWrapping;
    helper.maximumNumberOfLines = maxLines;
    helper.preferredMaxLayoutWidth = width;

    NSInteger lines = 1;
    for (NSString* text in texts) {
        helper.stringValue = text;
        const CGFloat height = [helper.cell cellSizeForBounds:NSMakeRect(0, 0, width, CGFLOAT_MAX)].height;
        const CGFloat lineHeight = ceil(helper.font.ascender - helper.font.descender + helper.font.leading);
        lines = MAX(lines, (NSInteger)ceil(height / lineHeight - 0.25));
    }
    lines = MIN(lines, maxLines);
    helper.stringValue = texts.firstObject ?: @"";

    const CGFloat y = NSMaxY(control.frame) + kHelperGap;
    helper.frame = NSMakeRect(x, y, width, lines * kHelperLine);
    [_page addSubview:helper];
    _y = MAX(_y, NSMaxY(helper.frame));
    return helper;
}

#pragma mark - Settings

- (void)loadSettings {
    const jl::shell::ShellSettings s = jlshell_config::loadSettings();
    _sidebarInstalled = JLShellElementResolves(@(s.sidebarElement.c_str()));
    // The inspector's default pages (B2): it is there when any one is
    // installed, and the checkbox names those, or all of them when none is.
    NSMutableArray<NSString*>* inspectorPages = [NSMutableArray array];
    NSMutableArray<NSString*>* installedPages = [NSMutableArray array];
    for (const std::string& name : jl::shell::defaultInspector()) {
        NSString* element = @(name.c_str());
        [inspectorPages addObject:element];
        if (JLShellElementResolves(element)) [installedPages addObject:element];
    }
    _inspectorInstalled = installedPages.count > 0;

    [_layoutPopup selectItemWithTag:(NSInteger)s.preset];
    [_controlsPopup selectItemWithTag:(NSInteger)s.controlsPlace];
    _sidebarCheckbox.state = s.sidebar ? NSControlStateValueOn : NSControlStateValueOff;
    _inspectorCheckbox.state = s.inspector ? NSControlStateValueOn : NSControlStateValueOff;
    [_titlebarPopup selectItemWithTag:(NSInteger)s.titlebar];
    [self updateTitlebarHelper:s.titlebar];
    _glassRadio.state = s.look == jl::shell::Look::Glass ? NSControlStateValueOn : NSControlStateValueOff;
    _solidRadio.state = s.look == jl::shell::Look::Solid ? NSControlStateValueOn : NSControlStateValueOff;
    [self updateStyleHelper];
    _frostedRadio.state = s.glass == jl::shell::GlassStyle::Frosted ? NSControlStateValueOn : NSControlStateValueOff;
    _clearRadio.state = s.glass == jl::shell::GlassStyle::Clear ? NSControlStateValueOn : NSControlStateValueOff;
    [self updateGlassRowForLook:s.look];
    _standardCornersRadio.state = s.corners == jl::shell::Corners::Standard ? NSControlStateValueOn : NSControlStateValueOff;
    _largeCornersRadio.state = s.corners == jl::shell::Corners::Large ? NSControlStateValueOn : NSControlStateValueOff;
    [self updateChoicePopup:_sidebarElementPopup choices:jl::shell::sidebarElementChoices() selected:s.sidebarElement];
    [self updateChoicePopup:_playlistElementPopup choices:jl::shell::playlistElementChoices() selected:s.playlistElement];
    // The checkbox names the sidebar's element chosen above.
    NSString* sidebarTitle =
        [kSidebarTitlePrefix stringByAppendingString:choiceTitle(jl::shell::sidebarElementChoices(), s.sidebarElement)];
    _sidebarCheckbox.title = _sidebarInstalled ? sidebarTitle : [sidebarTitle stringByAppendingString:kNotInstalled];
    std::vector<std::string> inspectorTitles;
    for (NSString* title in JLShellPageTitles(_inspectorInstalled ? installedPages : inspectorPages, @[])) {
        inspectorTitles.emplace_back(title.UTF8String ?: "");
    }
    NSString* inspectorTitle = [kInspectorTitlePrefix stringByAppendingString:@(jl::shell::joinedTitles(inspectorTitles).c_str())];
    _inspectorCheckbox.title =
        _inspectorInstalled ? inspectorTitle : [inspectorTitle stringByAppendingString:kNotInstalled];
    [self updateForPreset:s.preset];

    // The pane counts in every preset. One that isn't installed keeps its
    // stored state, disabled, for when it is.
    const auto& candidates = jl::shell::visCandidates();
    for (NSUInteger i = 0; i < _visCheckboxes.count && i < candidates.size(); ++i) {
        const jl::shell::VisCandidate& candidate = candidates[i];
        NSButton* checkbox = _visCheckboxes[i];
        const BOOL installed = JLShellElementResolves(@(candidate.element));
        const BOOL enabled = std::find(s.vis.begin(), s.vis.end(), candidate.element) != s.vis.end();
        checkbox.state = enabled ? NSControlStateValueOn : NSControlStateValueOff;
        checkbox.title = installed ? @(candidate.title) : [@(candidate.title) stringByAppendingString:kNotInstalled];
        checkbox.enabled = installed;
    }

    _drawerRows = {jl::shell::drawerRowFromList(s.sidebarDrawer), jl::shell::drawerRowFromList(s.inspectorDrawer)};
    [self updateDrawerRows];
}

/// Selects `selected` in a choice pop-up. A choice that isn't installed is
/// disabled and marked, as in the drawer rows, but a stored choice of it
/// still shows selected.
- (void)updateChoicePopup:(NSPopUpButton*)popup
                  choices:(const std::vector<jl::shell::ElementChoice>&)choices
                 selected:(const std::string&)selected {
    for (NSMenuItem* item in popup.itemArray) {
        if (item.tag < 0 || (size_t)item.tag >= choices.size()) continue;
        const jl::shell::ElementChoice& choice = choices[(size_t)item.tag];
        const BOOL installed = JLShellElementResolves(@(choice.element));
        item.title = installed ? @(choice.title) : [@(choice.title) stringByAppendingString:kNotInstalled];
        item.enabled = installed;
    }
    [popup selectItemWithTag:choiceTagOfElement(choices, selected)];
}

/// Fills the drawer pop-ups from _drawerRows. A candidate that isn't
/// installed is disabled and marked, but a stored choice of it still shows
/// selected; a candidate in the other row is disabled (one instance each).
- (void)updateDrawerRows {
    const auto& candidates = jl::shell::drawerCandidates();
    std::vector<BOOL> installed;
    for (const jl::shell::DrawerCandidate& candidate : candidates) {
        installed.push_back(JLShellElementResolves(@(candidate.element)));
    }
    for (NSUInteger row = 0; row < _drawerPopups.count && row < _drawerRows.size(); ++row) {
        const jl::shell::DrawerRow& other = _drawerRows[1 - row];
        NSArray<NSPopUpButton*>* popups = _drawerPopups[row];
        for (NSUInteger position = 0; position < popups.count && position < jl::shell::kDrawerTabsMax; ++position) {
            NSPopUpButton* popup = popups[position];
            for (NSMenuItem* item in popup.itemArray) {
                if (item.tag < 0 || (size_t)item.tag >= candidates.size()) continue;
                const jl::shell::DrawerCandidate& candidate = candidates[(size_t)item.tag];
                const BOOL elsewhere = std::find(other.begin(), other.end(), candidate.element) != other.end();
                item.title = installed[(size_t)item.tag] ? @(candidate.title)
                                                         : [@(candidate.title) stringByAppendingString:kNotInstalled];
                item.enabled = installed[(size_t)item.tag] && !elsewhere;
            }
            [popup selectItemWithTag:drawerTagOfElement(_drawerRows[row][position])];
            // 106 pt cuts titles like "Last.fm (not installed)".
            popup.toolTip = popup.selectedItem.title;
        }
    }
}

/// The helper follows the preset; the panel checkboxes count only under the
/// presets, the controls' place only under Waveform on top.
- (void)updateForPreset:(jl::shell::Preset)preset {
    for (const PresetChoice& choice : kPresetChoices) {
        if (choice.preset == preset) _layoutHelper.stringValue = choice.help;
    }
    const BOOL fromLine = preset == jl::shell::Preset::LayoutLine;
    _controlsPopup.enabled = preset == jl::shell::Preset::WaveTop;
    _sidebarCheckbox.enabled = !fromLine && _sidebarInstalled;
    _inspectorCheckbox.enabled = !fromLine && _inspectorInstalled;
    _panelsHelper.hidden = !fromLine;
}

/// The note under Style follows the system: Reduce Transparency, or a
/// system without Liquid Glass; none otherwise.
- (void)updateStyleHelper {
    const bool reduceTransparency = NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceTransparency;
    switch (jl::shell::lookNote(reduceTransparency, JLShellHasLiquidGlass())) {
        case jl::shell::LookNote::ReduceTransparency:
            _styleHelper.stringValue = kReduceTransparencyNote;
            _styleHelper.hidden = NO;
            break;
        case jl::shell::LookNote::NoLiquidGlass:
            _styleHelper.stringValue = kNoLiquidGlassNote;
            _styleHelper.hidden = NO;
            break;
        case jl::shell::LookNote::None:
        case jl::shell::LookNote::IncreaseContrast:  // the Glass row's note (glassNote), never lookNote's
            _styleHelper.hidden = YES;
            break;
    }
}

/// The glass choice counts only when Glass is drawn: disabled under Solid or
/// Reduce Transparency (the stored choice is kept). Its note says when
/// Increase Contrast keeps Frosted.
- (void)updateGlassRowForLook:(jl::shell::Look)look {
    const bool reduceTransparency = NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceTransparency;
    const BOOL enabled = look == jl::shell::Look::Glass && !reduceTransparency;
    _frostedRadio.enabled = enabled;
    _clearRadio.enabled = enabled;
    _glassHelper.hidden =
        jl::shell::glassNote(look, reduceTransparency, JLShellIncreaseContrast()) != jl::shell::LookNote::IncreaseContrast;
}

/// The helper under the Titlebar pop-up names what the choice does.
- (void)updateTitlebarHelper:(jl::shell::Titlebar)titlebar {
    for (const auto& choice : kTitlebarChoices) {
        if (choice.titlebar == titlebar) _titlebarHelper.stringValue = choice.help;
    }
}

- (jl::shell::Preset)selectedPreset {
    switch (_layoutPopup.selectedTag) {
        case (NSInteger)jl::shell::Preset::WaveTop: return jl::shell::Preset::WaveTop;
        case (NSInteger)jl::shell::Preset::LayoutLine: return jl::shell::Preset::LayoutLine;
        default: return jl::shell::Preset::BarBottom;
    }
}

#pragma mark - Actions

- (void)layoutChanged:(id)sender {
    const jl::shell::Preset preset = [self selectedPreset];
    jlshell_config::saveString(jl::shell::keys::kLayoutPreset, jl::shell::presetToStored(preset));
    [self updateForPreset:preset];
    jlshell_config::postSettingsChanged();
}

/// Picking the place in effect writes nothing.
- (void)controlsPlaceChanged:(NSPopUpButton*)sender {
    for (const auto& choice : kControlsPlaceChoices) {
        if ((NSInteger)choice.place != sender.selectedTag) continue;
        if (choice.place != jlshell_config::loadSettings().controlsPlace) {
            jlshell_config::saveString(jl::shell::keys::kControlsPlace, jl::shell::controlsPlaceToStored(choice.place));
            jlshell_config::postSettingsChanged();
        }
        return;
    }
}

- (void)sidebarChanged:(id)sender {
    jlshell_config::saveBool(jl::shell::keys::kShowSidebar, _sidebarCheckbox.state == NSControlStateValueOn);
    jlshell_config::postSettingsChanged();
}

- (void)inspectorChanged:(id)sender {
    jlshell_config::saveBool(jl::shell::keys::kShowInspector, _inspectorCheckbox.state == NSControlStateValueOn);
    jlshell_config::postSettingsChanged();
}

- (void)sidebarElementChanged:(NSPopUpButton*)sender {
    [self storeChoiceOf:sender
                    key:jl::shell::keys::kSidebarElement
                choices:jl::shell::sidebarElementChoices()
                 stored:jlshell_config::loadSettings().sidebarElement];
}

- (void)playlistElementChanged:(NSPopUpButton*)sender {
    [self storeChoiceOf:sender
                    key:jl::shell::keys::kPlaylistElement
                choices:jl::shell::playlistElementChoices()
                 stored:jlshell_config::loadSettings().playlistElement];
}

/// A choice pop-up changed: the chosen element is stored and posted once,
/// unless it is the one in effect (`stored`), which writes nothing. The page
/// then reloads, so the sidebar checkbox names the new element.
- (void)storeChoiceOf:(NSPopUpButton*)popup
                  key:(const char*)key
              choices:(const std::vector<jl::shell::ElementChoice>&)choices
               stored:(const std::string&)stored {
    const NSInteger tag = popup.selectedTag;
    if (tag >= 0 && (size_t)tag < choices.size() && stored != choices[(size_t)tag].element) {
        jlshell_config::saveString(key, choices[(size_t)tag].element);
        jlshell_config::postSettingsChanged();
    }
    [self loadSettings];
}

- (void)visChanged:(id)sender {
    std::vector<std::string> vis;
    const auto& candidates = jl::shell::visCandidates();
    for (NSUInteger i = 0; i < _visCheckboxes.count && i < candidates.size(); ++i) {
        if (_visCheckboxes[i].state == NSControlStateValueOn) vis.emplace_back(candidates[i].element);
    }
    jlshell_config::saveString(jl::shell::keys::kVisElements, jl::shell::visToStored(vis).c_str());
    jlshell_config::postSettingsChanged();
}

/// A tab pop-up changed: a candidate already elsewhere in the row swaps
/// with this pop-up's previous value; the row is stored left to right
/// without None, then reloaded, which compacts it.
- (void)drawerChanged:(NSPopUpButton*)sender {
    for (NSUInteger row = 0; row < _drawerPopups.count && row < _drawerRows.size(); ++row) {
        const NSUInteger position = [_drawerPopups[row] indexOfObjectIdenticalTo:sender];
        if (position == NSNotFound) continue;
        const jl::shell::DrawerRow& before = _drawerRows[row];
        const std::vector<std::string> list =
            jl::shell::drawerListAfterChoice(before, position, drawerElementOfTag(sender.selectedTag));
        std::vector<std::string> current;
        for (const std::string& name : before) {
            if (!name.empty()) current.push_back(name);
        }
        if (list != current) {  // picking the shown value writes nothing
            jlshell_config::saveString(kDrawerKeys[row], jl::shell::visToStored(list).c_str());
            jlshell_config::postSettingsChanged();
        }
        [self loadSettings];
        return;
    }
}

- (void)styleChanged:(NSButton*)sender {
    const jl::shell::Look look = sender == _solidRadio ? jl::shell::Look::Solid : jl::shell::Look::Glass;
    _glassRadio.state = look == jl::shell::Look::Glass ? NSControlStateValueOn : NSControlStateValueOff;
    _solidRadio.state = look == jl::shell::Look::Solid ? NSControlStateValueOn : NSControlStateValueOff;
    jlshell_config::saveString(jl::shell::keys::kAppearance, jl::shell::lookToStored(look));
    [self updateGlassRowForLook:look];
    jlshell_config::postSettingsChanged();
}

- (void)glassChanged:(NSButton*)sender {
    const jl::shell::GlassStyle glass = sender == _clearRadio ? jl::shell::GlassStyle::Clear : jl::shell::GlassStyle::Frosted;
    _frostedRadio.state = glass == jl::shell::GlassStyle::Frosted ? NSControlStateValueOn : NSControlStateValueOff;
    _clearRadio.state = glass == jl::shell::GlassStyle::Clear ? NSControlStateValueOn : NSControlStateValueOff;
    jlshell_config::saveString(jl::shell::keys::kGlass, jl::shell::glassStyleToStored(glass));
    jlshell_config::postSettingsChanged();
}

- (void)cornersChanged:(NSButton*)sender {
    const jl::shell::Corners corners = sender == _largeCornersRadio ? jl::shell::Corners::Large : jl::shell::Corners::Standard;
    _standardCornersRadio.state = corners == jl::shell::Corners::Standard ? NSControlStateValueOn : NSControlStateValueOff;
    _largeCornersRadio.state = corners == jl::shell::Corners::Large ? NSControlStateValueOn : NSControlStateValueOff;
    jlshell_config::saveString(jl::shell::keys::kCornerRadius, jl::shell::cornersToStored(corners));
    jlshell_config::postSettingsChanged();
}

/// Writes titlebar, and full_bleed beside it so an older build reads
/// something close; picking the choice in effect writes nothing. Compact
/// picked again still asks a window where it yielded to take it back.
- (void)titlebarChanged:(NSPopUpButton*)sender {
    for (const auto& choice : kTitlebarChoices) {
        if ((NSInteger)choice.titlebar != sender.selectedTag) continue;
        [self updateTitlebarHelper:choice.titlebar];
        if (choice.titlebar != jlshell_config::loadSettings().titlebar) {
            jlshell_config::saveString(jl::shell::keys::kTitlebar, jl::shell::titlebarToStored(choice.titlebar));
            jlshell_config::saveBool(jl::shell::keys::kFullBleed, jl::shell::fullBleedFlagFor(choice.titlebar));
            jlshell_config::postSettingsChanged();
        } else if (choice.titlebar == jl::shell::Titlebar::Compact) {
            [NSNotificationCenter.defaultCenter postNotificationName:JLShellCompactChosenAgainNotification object:nil];
        }
        return;
    }
}

- (void)showComponentInfo:(NSButton*)sender {
    JLShowComponentInfo(sender, JLComponentInfoRows());
}

@end

#pragma mark - Registration

namespace {

class jl_shell_preferences_page : public preferences_page {
public:
    service_ptr instantiate() override {
        @autoreleasepool {
            return fb2k::wrapNSObject([[JLShellPreferences alloc] init]);
        }
    }
    const char* get_name() override { return "JL Shell"; }
    GUID get_guid() override { return g_guid_jl_shell_prefs_page; }
    GUID get_parent_guid() override { return preferences_page::guid_display; }
};

FB2K_SERVICE_FACTORY(jl_shell_preferences_page);

}  // namespace
