//
//  JLShellPreferences.mm
//  foo_jl_shell
//

#import "JLShellPreferences.h"
#import "JLShellHost.h"
#import "JLShellTheme.h"

#include "../Core/ShellLook.h"
#include "../Core/ShellPlan.h"
#include "../Core/ShellSettings.h"
#include "../Integration/ComponentInfo.h"
#include "../Integration/ShellConfig.h"
#include "../Integration/ShellGuids.h"
#import "../../../../shared/PreferencesCommon.h"

#include <algorithm>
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
constexpr CGFloat kSolidRadioX = 224;
constexpr CGFloat kRadioWidth = 72;
const CGFloat kWideHelperWidth = kPageWidth - 2 * JLPrefsLeftMargin;              // 460
const CGFloat kControlHelperWidth = kPageWidth - kControlX - JLPrefsLeftMargin;   // under a control

// Popup items in tag order; the tag is the jlshell::Preset value.
struct PresetChoice {
    jlshell::Preset preset;
    NSString* title;
    NSString* help;
};

const PresetChoice kPresetChoices[] = {
    {jlshell::Preset::BarBottom, @"Player bar at the bottom",
     @"Playback controls and a slim waveform in a bar along the bottom."},
    {jlshell::Preset::WaveTop, @"Waveform on top",
     @"A large waveform with its time ruler across the top. The playback controls stay in a bar along the bottom."},
    {jlshell::Preset::LayoutLine, @"From the layout line",
     @"The jl_shell line in the layout editor sets the regions: sidebar=, pages=, titles=, inspector=, controls=, "
     @"seekbar=. A region it leaves out gets the default."},
};

NSString* const kSidebarTitle = @"Sidebar: Playlist Organizer";
NSString* const kInspectorTitle = @"Inspector: Biography";
NSString* const kNotInstalled = @" (not installed)";
NSString* const kPaneHelp =
    @"Open or close it with the button at the top right of the playlist. Drag the gap above it to resize.";
NSString* const kNoLiquidGlassNote = @"Before macOS 26, Glass is a translucent window without Liquid Glass.";
NSString* const kReduceTransparencyNote = @"Reduce transparency is on in System Settings, so Solid is used.";

}  // namespace

@implementation JLShellPreferences {
    NSPopUpButton* _layoutPopup;
    NSTextField* _layoutHelper;
    NSButton* _sidebarCheckbox;
    NSButton* _inspectorCheckbox;
    NSTextField* _panelsHelper;
    NSMutableArray<NSButton*>* _visCheckboxes;  // in visCandidates() order
    NSButton* _glassRadio;
    NSButton* _solidRadio;
    NSTextField* _styleHelper;
    NSButton* _fullBleedCheckbox;
    BOOL _sidebarInstalled;
    BOOL _inspectorInstalled;
    CGFloat _y;  // layout cursor: the bottom of what is placed so far
}

- (instancetype)init {
    return [super initWithNibName:nil bundle:nil];
}

- (void)loadView {
    JLShellPrefsFlippedView* page = [[JLShellPrefsFlippedView alloc] initWithFrame:NSMakeRect(0, 0, kPageWidth, 400)];
    self.view = page;
    [self buildUI];
    [page setFrameSize:NSMakeSize(kPageWidth, _y + kBottomMargin)];
    [self loadSettings];
}

- (void)viewWillAppear {
    [super viewWillAppear];
    [self loadSettings];
}

#pragma mark - Building

- (void)buildUI {
    NSView* page = self.view;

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

    // --- Panels -------------------------------------------------------------
    [self addSectionHeader:@"Panels"];
    _sidebarCheckbox = [self addCheckbox:kSidebarTitle action:@selector(sidebarChanged:)];
    _inspectorCheckbox = [self addCheckbox:kInspectorTitle action:@selector(inspectorChanged:)];
    _panelsHelper = [self addHelperBelow:_inspectorCheckbox x:kControlX width:kControlHelperWidth
                                   texts:@[@"Set by the layout line."] maxLines:1];

    // --- Visualisation pane ------------------------------------------------
    [self addSectionHeader:@"Visualisation pane"];
    _visCheckboxes = [NSMutableArray array];
    for (const jlshell::VisCandidate& candidate : jlshell::visCandidates()) {
        [_visCheckboxes addObject:[self addCheckbox:@(candidate.title) action:@selector(visChanged:)]];
    }
    [self addHelperBelow:_visCheckboxes.lastObject x:kControlX width:kControlHelperWidth texts:@[kPaneHelp] maxLines:3];

    // --- Appearance ---------------------------------------------------------
    [self addSectionHeader:@"Appearance"];
    const CGFloat styleRow = [self takeRow];
    _glassRadio = [NSButton radioButtonWithTitle:@"Glass" target:self action:@selector(styleChanged:)];
    _glassRadio.frame = NSMakeRect(kControlX, styleRow + 2, kRadioWidth, 18);
    [page addSubview:_glassRadio];
    _solidRadio = [NSButton radioButtonWithTitle:@"Solid" target:self action:@selector(styleChanged:)];
    _solidRadio.frame = NSMakeRect(kSolidRadioX, styleRow + 2, kRadioWidth, 18);
    [page addSubview:_solidRadio];
    [self addLabel:@"Style:" beside:_glassRadio];
    // Shown only when something overrides or limits Glass. The space for the
    // notes this system can show is kept either way, so the rows below never
    // move; the macOS version can't change while running, Reduce
    // Transparency can.
    NSArray<NSString*>* styleNotes = JLShellHasLiquidGlass() ? @[kReduceTransparencyNote]
                                                             : @[kNoLiquidGlassNote, kReduceTransparencyNote];
    _styleHelper = [self addHelperBelow:_glassRadio x:kControlX width:kControlHelperWidth texts:styleNotes maxLines:2];
    _fullBleedCheckbox = [self addCheckbox:@"Full-bleed titlebar" action:@selector(fullBleedChanged:)];
    [self addHelperBelow:_fullBleedCheckbox x:kControlX width:kControlHelperWidth
                   texts:@[@"The background runs under the titlebar; the window title is hidden."] maxLines:2];
}

- (void)addSectionHeader:(NSString*)text {
    _y += JLPrefsSectionGap;
    NSTextField* header = JLCreateSectionHeader(text);
    header.frame = NSMakeRect(JLPrefsLeftMargin, _y, 300, 17);
    [self.view addSubview:header];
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
    [self.view addSubview:label];
}

- (NSButton*)addCheckbox:(NSString*)title action:(SEL)action {
    const CGFloat row = [self takeRow];
    NSButton* checkbox = [NSButton checkboxWithTitle:title target:self action:action];
    checkbox.frame = NSMakeRect(kControlX, row + 2, kControlHelperWidth, 18);
    [self.view addSubview:checkbox];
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
    [self.view addSubview:helper];
    _y = MAX(_y, NSMaxY(helper.frame));
    return helper;
}

#pragma mark - Settings

- (void)loadSettings {
    const jlshell::ShellSettings s = jlshell_config::loadSettings();
    _sidebarInstalled = JLShellElementResolves(@(jlshell::kDefaultSidebar));
    _inspectorInstalled = JLShellElementResolves(@(jlshell::kDefaultInspector));

    [_layoutPopup selectItemWithTag:(NSInteger)s.preset];
    _sidebarCheckbox.state = s.sidebar ? NSControlStateValueOn : NSControlStateValueOff;
    _inspectorCheckbox.state = s.inspector ? NSControlStateValueOn : NSControlStateValueOff;
    _fullBleedCheckbox.state = s.fullBleed ? NSControlStateValueOn : NSControlStateValueOff;
    _glassRadio.state = s.look == jlshell::Look::Glass ? NSControlStateValueOn : NSControlStateValueOff;
    _solidRadio.state = s.look == jlshell::Look::Solid ? NSControlStateValueOn : NSControlStateValueOff;
    [self updateStyleHelper];
    _sidebarCheckbox.title = _sidebarInstalled ? kSidebarTitle : [kSidebarTitle stringByAppendingString:kNotInstalled];
    _inspectorCheckbox.title =
        _inspectorInstalled ? kInspectorTitle : [kInspectorTitle stringByAppendingString:kNotInstalled];
    [self updateForPreset:s.preset];

    // The pane counts in every preset. One that isn't installed keeps its
    // stored state, disabled, for when it is.
    const auto& candidates = jlshell::visCandidates();
    for (NSUInteger i = 0; i < _visCheckboxes.count && i < candidates.size(); ++i) {
        const jlshell::VisCandidate& candidate = candidates[i];
        NSButton* checkbox = _visCheckboxes[i];
        const BOOL installed = JLShellElementResolves(@(candidate.element));
        const BOOL enabled = std::find(s.vis.begin(), s.vis.end(), candidate.element) != s.vis.end();
        checkbox.state = enabled ? NSControlStateValueOn : NSControlStateValueOff;
        checkbox.title = installed ? @(candidate.title) : [@(candidate.title) stringByAppendingString:kNotInstalled];
        checkbox.enabled = installed;
    }
}

/// The helper follows the preset; the panel checkboxes count only under the presets.
- (void)updateForPreset:(jlshell::Preset)preset {
    for (const PresetChoice& choice : kPresetChoices) {
        if (choice.preset == preset) _layoutHelper.stringValue = choice.help;
    }
    const BOOL fromLine = preset == jlshell::Preset::LayoutLine;
    _sidebarCheckbox.enabled = !fromLine && _sidebarInstalled;
    _inspectorCheckbox.enabled = !fromLine && _inspectorInstalled;
    _panelsHelper.hidden = !fromLine;
}

/// The note under Style follows the system: Reduce Transparency, or a
/// system without Liquid Glass; none otherwise.
- (void)updateStyleHelper {
    const bool reduceTransparency = NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceTransparency;
    switch (jlshell::lookNote(reduceTransparency, JLShellHasLiquidGlass())) {
        case jlshell::LookNote::ReduceTransparency:
            _styleHelper.stringValue = kReduceTransparencyNote;
            _styleHelper.hidden = NO;
            break;
        case jlshell::LookNote::NoLiquidGlass:
            _styleHelper.stringValue = kNoLiquidGlassNote;
            _styleHelper.hidden = NO;
            break;
        case jlshell::LookNote::None:
            _styleHelper.hidden = YES;
            break;
    }
}

- (jlshell::Preset)selectedPreset {
    switch (_layoutPopup.selectedTag) {
        case (NSInteger)jlshell::Preset::WaveTop: return jlshell::Preset::WaveTop;
        case (NSInteger)jlshell::Preset::LayoutLine: return jlshell::Preset::LayoutLine;
        default: return jlshell::Preset::BarBottom;
    }
}

#pragma mark - Actions

- (void)layoutChanged:(id)sender {
    const jlshell::Preset preset = [self selectedPreset];
    jlshell_config::saveString(jlshell::keys::kLayoutPreset, jlshell::presetToStored(preset));
    [self updateForPreset:preset];
    jlshell_config::postSettingsChanged();
}

- (void)sidebarChanged:(id)sender {
    jlshell_config::saveBool(jlshell::keys::kShowSidebar, _sidebarCheckbox.state == NSControlStateValueOn);
    jlshell_config::postSettingsChanged();
}

- (void)inspectorChanged:(id)sender {
    jlshell_config::saveBool(jlshell::keys::kShowInspector, _inspectorCheckbox.state == NSControlStateValueOn);
    jlshell_config::postSettingsChanged();
}

- (void)visChanged:(id)sender {
    std::vector<std::string> vis;
    const auto& candidates = jlshell::visCandidates();
    for (NSUInteger i = 0; i < _visCheckboxes.count && i < candidates.size(); ++i) {
        if (_visCheckboxes[i].state == NSControlStateValueOn) vis.emplace_back(candidates[i].element);
    }
    jlshell_config::saveString(jlshell::keys::kVisElements, jlshell::visToStored(vis).c_str());
    jlshell_config::postSettingsChanged();
}

- (void)styleChanged:(NSButton*)sender {
    const jlshell::Look look = sender == _solidRadio ? jlshell::Look::Solid : jlshell::Look::Glass;
    _glassRadio.state = look == jlshell::Look::Glass ? NSControlStateValueOn : NSControlStateValueOff;
    _solidRadio.state = look == jlshell::Look::Solid ? NSControlStateValueOn : NSControlStateValueOff;
    jlshell_config::saveString(jlshell::keys::kAppearance, jlshell::lookToStored(look));
    jlshell_config::postSettingsChanged();
}

- (void)fullBleedChanged:(id)sender {
    jlshell_config::saveBool(jlshell::keys::kFullBleed, _fullBleedCheckbox.state == NSControlStateValueOn);
    jlshell_config::postSettingsChanged();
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
